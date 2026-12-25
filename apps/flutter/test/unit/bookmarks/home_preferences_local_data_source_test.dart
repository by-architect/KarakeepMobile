import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/features/bookmarks/data/datasources/local/home_preferences_local_data_source.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_list.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_scope.dart';
import 'package:linkstow/features/bookmarks/domain/entities/sort_order.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  /// A fresh instance over the same storage = the app being relaunched.
  Future<HomePreferencesLocalDataSource> launch() async =>
      HomePreferencesLocalDataSource(
        await SharedPreferencesWithCache.create(
          cacheOptions: const SharedPreferencesWithCacheOptions(),
        ),
      );

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('defaults: newest first, archived hidden, no scope, no counts',
      () async {
    final prefs = await launch();
    expect(prefs.sort, const FeedSort());
    expect(prefs.showArchived, isFalse);
    expect(prefs.lastScope('acc'), isNull);
    expect(prefs.cachedCounts('acc'), isEmpty);
  });

  test('survives a relaunch', () async {
    final first = await launch();
    await first.setShowArchived(true);
    await first.setSort(
      const FeedSort(field: SortField.title, reversed: true),
    );
    await first.setLastScope(
      'acc',
      const ListScope(id: 'L1', name: 'Reading', icon: '📚'),
    );
    await first.setCachedCounts('acc', {
      'list:L1': const ItemCount(total: 9, unarchived: 4),
      'favourites': const ItemCount(total: 3),
    });

    final second = await launch();
    expect(second.showArchived, isTrue);
    expect(
      second.sort,
      const FeedSort(field: SortField.title, reversed: true),
    );
    final scope = second.lastScope('acc')! as ListScope;
    expect(scope.id, 'L1');
    expect(scope.name, 'Reading');
    expect(scope.icon, '📚');
    expect(second.cachedCounts('acc')['list:L1']!.unarchived, 4);
    expect(second.cachedCounts('acc')['favourites']!.unarchived, isNull);
  });

  test('scope is per account', () async {
    final prefs = await launch();
    await prefs.setLastScope('a', const FavouritesScope());
    expect(prefs.lastScope('a'), const FavouritesScope());
    expect(prefs.lastScope('b'), isNull);
  });

  test(
    'list protection is on by default and remembers only this account and list',
    () async {
      final first = await launch();
      expect(first.preventDuplicates('a', 'L1'), isTrue);
      await first.setPreventDuplicates('a', 'L1', false);
      final second = await launch();
      expect(second.preventDuplicates('a', 'L1'), isFalse);
      expect(second.preventDuplicates('a', 'L2'), isTrue);
      expect(second.preventDuplicates('b', 'L1'), isTrue);
    },
  );

  test(
    'restores the current category by ID and never restores a deleted one',
    () async {
      final first = await launch();
      const category = CategoryScope(
        id: 'c',
        name: 'Reading',
        lists: {'1': 'Books'},
        tags: {'1': 'later'},
      );
      await first.setCategories('a', [category]);
      await first.setLastScope('a', category);
      final second = await launch();
      expect(second.categories('b'), isEmpty);
      final restored = second.lastScope('a')! as CategoryScope;
      expect(restored.name, 'Reading');
      expect(restored.lists, {'1': 'Books'});
      expect(restored.tags, {'1': 'later'});
      await second.setCategories('a', []);
      expect((await launch()).lastScope('a'), isNull);
    },
  );
}
