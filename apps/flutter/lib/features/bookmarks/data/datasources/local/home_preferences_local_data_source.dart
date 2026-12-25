import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../domain/entities/bookmark_list.dart';
import '../../../domain/entities/bookmark_scope.dart';
import '../../../domain/entities/sort_order.dart';
import '../../../domain/repositories/home_preferences_repository.dart';

/// [HomePreferencesRepository] on shared preferences. Nothing secret here;
/// the API key stays in secure storage.
class HomePreferencesLocalDataSource implements HomePreferencesRepository {
  const HomePreferencesLocalDataSource(this._prefs);

  static const _showArchivedKey = 'home.showArchived';
  /// `<field>` or `<field>:reversed`.
  static const _sortKey = 'home.sort';

  /// 1.2's date-only setting, read once if [_sortKey] isn't there yet.
  static const _oldSortOrderKey = 'home.sortOrder';
  static String _scopeKey(String account) => 'home.scope.$account';
  static String _countsKey(String account) => 'home.counts.$account';
  static String _categoriesKey(String account) => 'home.categories.$account';
  static String _preventKey(String account, String id) =>
      'home.preventDuplicates.$account.$id';

  final SharedPreferencesWithCache _prefs;

  @override
  bool get showArchived => _prefs.getBool(_showArchivedKey) ?? false;

  @override
  Future<void> setShowArchived(bool value) =>
      _prefs.setBool(_showArchivedKey, value);

  @override
  bool preventDuplicates(String accountKey, String listId) =>
      _prefs.getBool(_preventKey(accountKey, listId)) ?? true;

  @override
  Future<void> setPreventDuplicates(
    String accountKey,
    String listId,
    bool value,
  ) => _prefs.setBool(_preventKey(accountKey, listId), value);

  @override
  List<CategoryScope> categories(String accountKey) {
    final raw = _prefs.getString(_categoriesKey(accountKey));
    if (raw == null) return const [];
    try {
      final entries = jsonDecode(raw);
      if (entries is! List) return const [];
      Map<String, String> members(Map<String, Object?> values) => {
        for (final MapEntry(:key, :value) in values.entries)
          if (key.isNotEmpty && value is String) key: value,
      };
      return [
        for (final entry in entries)
          if (entry
              case {
                'id': final String id,
                'name': final String name,
                'lists': final Map<String, Object?> lists,
                'tags': final Map<String, Object?> tags,
              }
              when id.isNotEmpty && name.trim().isNotEmpty)
            CategoryScope(
              id: id,
              name: name,
              lists: members(lists),
              tags: members(tags),
            ),
      ];
    } on FormatException {
      return const [];
    }
  }

  @override
  Future<void> setCategories(String accountKey, List<CategoryScope> value) =>
      _prefs.setString(
        _categoriesKey(accountKey),
        jsonEncode([
          for (final category in value)
            {
              'id': category.id,
              'name': category.name,
              'lists': category.lists,
              'tags': category.tags,
            },
        ]),
      );

  @override
  FeedSort get sort {
    final raw = _prefs.getString(_sortKey);
    if (raw == null) {
      return FeedSort(
        reversed: _prefs.getString(_oldSortOrderKey) == 'oldest',
      );
    }
    final [name, ...rest] = raw.split(':');
    return FeedSort(
      field: SortField.values.asNameMap()[name] ?? SortField.dateAdded,
      reversed: rest.contains('reversed'),
    );
  }

  @override
  Future<void> setSort(FeedSort value) => _prefs.setString(
        _sortKey,
        '${value.field.name}${value.reversed ? ':reversed' : ''}',
      );

  @override
  BookmarkScope? lastScope(String accountKey) {
    final raw = _prefs.getString(_scopeKey(accountKey));
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json case {'key': final String key}) {
        if (key.startsWith(CategoryScope.prefix)) {
          return categories(accountKey).where((c) => c.key == key).firstOrNull;
        }
        return BookmarkScope.fromKey(
          key,
          name: json['name'] as String?,
          icon: json['icon'] as String?,
        );
      }
    } on FormatException {
      // Fall through: treat as unset.
    }
    return null;
  }

  @override
  Future<void> setLastScope(String accountKey, BookmarkScope scope) {
    return _prefs.setString(
      _scopeKey(accountKey),
      jsonEncode({
        'key': scope.key,
        if (scope case ListScope(:final name, :final icon)) ...{
          'name': name,
          'icon': icon,
        },
        if (scope case TagScope(:final name)) 'name': name,
      }),
    );
  }

  @override
  Map<String, ItemCount> cachedCounts(String accountKey) {
    final raw = _prefs.getString(_countsKey(accountKey));
    if (raw == null) return const {};
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (value case [final num total, final num? unarchived])
            key: ItemCount(total: total.toInt(), unarchived: unarchived?.toInt()),
      };
    } on Object {
      return const {};
    }
  }

  @override
  Future<void> setCachedCounts(
    String accountKey,
    Map<String, ItemCount> counts,
  ) {
    return _prefs.setString(
      _countsKey(accountKey),
      jsonEncode({
        for (final MapEntry(:key, :value) in counts.entries)
          key: [value.total, value.unarchived],
      }),
    );
  }
}
