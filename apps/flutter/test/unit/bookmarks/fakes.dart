import 'dart:async';

import 'package:linkstow/core/error/failure.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_list.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_scope.dart';
import 'package:linkstow/features/bookmarks/domain/entities/sort_order.dart';
import 'package:linkstow/features/bookmarks/domain/repositories/bookmarks_repository.dart';
import 'package:linkstow/features/bookmarks/domain/repositories/home_preferences_repository.dart';

Bookmark link(
  String id, {
  bool archived = false,
  bool favourited = false,
  String? title,
  String? url,
  List<BookmarkTag> tags = const [],
}) => Bookmark(
  id: id,
  createdAt: DateTime.utc(2026, 9, 1),
  archived: archived,
  favourited: favourited,
  tags: tags,
  content: LinkContent(
    url: url ?? 'https://example.com/$id',
    title: title ?? 'Article $id',
    description: 'About $id',
  ),
);

/// In-memory library: [items] per scope key; pages of [pageSize].
class FakeBookmarksRepository implements BookmarksRepository {
  FakeBookmarksRepository({
    Map<String, List<Bookmark>>? items,
    this.lists = const [],
    this.pageSize = 2,
  }) : items = items ?? {};

  final Map<String, List<Bookmark>> items;
  List<BookmarkList> lists;
  List<TagSummary> tags = const [];

  /// Results for [search], keyed by the exact query string.
  final searchResults = <String, List<Bookmark>>{};
  final searchQueries = <String>[];
  final int pageSize;
  Failure? failure;

  /// Scope keys whose load fails with [NotFoundFailure] (deleted list).
  final missing = <String>{};

  /// While set, pages after the first wait for it — a slow server.
  Completer<void>? holdNextPages;

  final calls = <({
    String scope,
    bool includeArchived,
    SortOrder order,
    String? cursor,
  })>[];
  final countCalls = <String>[];

  List<Bookmark> _members(BookmarkScope scope) {
    if (scope is! GroupScope) return items[scope.key] ?? const [];
    final byId = {
      for (final key in [
        for (final id in scope.lists.keys) 'list:$id',
        for (final id in scope.tags.keys) 'tag:$id',
      ])
        for (final b in items[key] ?? const <Bookmark>[]) b.id: b,
    };
    return byId.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  List<Bookmark> _visible(BookmarkScope scope, bool includeArchived) {
    final all = _members(scope);
    if (scope is ArchivedScope || includeArchived) return all;
    return all.where((b) => !b.archived).toList();
  }

  @override
  Future<BookmarkPage> getBookmarks(
    BookmarkScope scope, {
    required bool includeArchived,
    SortOrder order = SortOrder.newestFirst,
    String? cursor,
  }) async {
    calls.add((
      scope: scope.key,
      includeArchived: includeArchived,
      order: order,
      cursor: cursor,
    ));
    if (cursor != null) await holdNextPages?.future;
    if (failure != null) throw failure!;
    if (missing.contains(scope.key)) throw const NotFoundFailure();
    // [items] are stored newest first, like the server's default.
    final all = _members(scope);
    final ordered = order == SortOrder.oldestFirst
        ? all.reversed.toList()
        : all;
    // Like Karakeep's cursor, the next page starts at a given item — so
    // archiving items already shown doesn't shift later pages.
    var from = 0;
    if (cursor != null) {
      from = ordered.indexWhere((b) => b.id == cursor);
      if (from < 0) from = ordered.length;
    }
    final shown = scope is ArchivedScope || includeArchived;
    final rest = [
      for (final b in ordered.skip(from))
        if (shown || !b.archived) b,
    ];
    return BookmarkPage(
      bookmarks: rest.take(pageSize).toList(),
      nextCursor: rest.length > pageSize ? rest[pageSize].id : null,
    );
  }

  @override
  Future<List<Bookmark>> getAllBookmarks(
    BookmarkScope scope, {
    required bool includeArchived,
  }) async {
    allCalls.add(scope.key);
    if (failure != null) throw failure!;
    return [
      for (final b in _members(scope))
        if (scope is ArchivedScope || includeArchived || !b.archived) b,
    ];
  }

  final allCalls = <String>[];

  @override
  Future<BookmarkPage> search(String query, {String? cursor}) async {
    searchQueries.add(query);
    if (failure != null) throw failure!;
    return BookmarkPage(bookmarks: searchResults[query] ?? const []);
  }

  @override
  Future<List<TagSummary>> getTags() async => tags;

  final subscriptions = <({String name, String url, bool importTags})>[];
  final rssFetches = <String>[];
  Failure? fetchFailure;
  Failure? createListFailure;
  String? lastListQuery;

  @override
  Future<String> createRssFeed({
    required String name,
    required String url,
    required bool importTags,
  }) async {
    if (failure != null) throw failure!;
    subscriptions.add((name: name, url: url, importTags: importTags));
    return 'rss-${subscriptions.length}';
  }

  @override
  Future<void> fetchRssFeed(String id) async {
    rssFetches.add(id);
    if (fetchFailure != null) throw fetchFailure!;
  }

  @override
  Future<BookmarkList> createList({
    required String name,
    required String icon,
    required ListKind kind,
    String? query,
    String? parentId,
    String? description,
  }) async {
    if (createListFailure != null) throw createListFailure!;
    lastListQuery = query;
    final list = BookmarkList(
      id: 'new-${lists.length}',
      name: name,
      icon: icon,
      kind: kind,
      parentId: parentId,
      query: query,
      description: description,
    );
    lists = [...lists, list];
    return list;
  }

  @override
  Future<BookmarkList> editList(BookmarkList list) async {
    if (failure != null) throw failure!;
    final index = lists.indexWhere((item) => item.id == list.id);
    if (index < 0) throw const NotFoundFailure();
    lists = [...lists]..[index] = list;
    return list;
  }

  @override
  Future<TagSummary> createTag(String name) async {
    final tag = TagSummary(id: 'tag-$name', name: name, count: 0);
    tags = [...tags, tag];
    return tag;
  }

  final deletedLists = <String>[];
  final deletedTags = <String>[];

  @override
  Future<void> deleteList(String id) async {
    if (failure != null) throw failure!;
    deletedLists.add(id);
    lists = [
      for (final l in lists)
        if (l.id != id) l.parentId == id ? l.withParent(null) : l,
    ];
  }

  @override
  Future<void> deleteTag(String id) async {
    if (failure != null) throw failure!;
    deletedTags.add(id);
    tags = [
      for (final t in tags)
        if (t.id != id) t,
    ];
    for (final entry in items.entries) {
      items[entry.key] = [
        for (final b in entry.value)
          b.copyWith(tags: [...b.tags.where((t) => t.id != id)]),
      ];
    }
  }

  @override
  Future<List<BookmarkList>> getLists() async {
    if (failure != null) throw failure!;
    return lists;
  }

  @override
  Future<Map<String, int>> getListTotals() async => {
        for (final l in lists)
          l.id: (items[ListScope.prefix + l.id] ?? const []).length,
      };

  @override
  Future<LibraryTotals> getLibraryTotals() async {
    final all = items[AllScope.keyValue] ?? const [];
    return LibraryTotals(
      bookmarks: all.length,
      favourites: all.where((b) => b.favourited).length,
      archived: all.where((b) => b.archived).length,
    );
  }

  // ── Mutations: applied to every scope's items, like the server would. ──

  /// Ids whose mutations fail, to test rollbacks.
  final failing = <String>{};
  final deleted = <String>[];
  final listMembership = <String, Set<String>>{};

  void _check(String id) {
    if (failing.contains(id)) throw const NetworkFailure();
  }

  void _updateEverywhere(String id, Bookmark Function(Bookmark) change) {
    for (final entry in items.entries) {
      items[entry.key] = [
        for (final b in entry.value) b.id == id ? change(b) : b,
      ];
    }
  }

  Bookmark _find(String id) =>
      items.values.expand((l) => l).firstWhere((b) => b.id == id);

  @override
  Future<Bookmark> getBookmark(String id) async => _find(id);

  final articles = <String, String>{};
  final readerRequests = <String>[];

  @override
  Future<String?> getReaderHtml(String id) async {
    readerRequests.add(id);
    _check(id);
    return articles[id];
  }

  @override
  Future<Bookmark> editBookmark(
    String id, {
    String? title,
    String? note,
    String? url,
    String? text,
  }) async {
    _check(id);
    _updateEverywhere(
      id,
      (b) => Bookmark(
        id: id,
        createdAt: b.createdAt,
        archived: b.archived,
        favourited: b.favourited,
        tags: b.tags,
        title: title == '' ? null : title ?? b.title,
        note: note ?? b.note,
        content: url != null
            ? LinkContent(url: url)
            : text != null
            ? TextContent(text: text)
            : b.content,
      ),
    );
    return _find(id);
  }

  final created = <Bookmark>[];

  Bookmark _create(Bookmark Function(String id) make) {
    final b = make('new${created.length + 1}');
    created.add(b);
    items['all'] = [b, ...?items['all']];
    return b;
  }

  @override
  Future<Bookmark?> findLink(String url) async => items['all']
      ?.where((b) => b.content is LinkContent && b.url == url)
      .firstOrNull;

  @override
  Future<Bookmark> createLink(String url) async {
    if (failure != null) throw failure!;
    return _create(
      (id) => Bookmark(
        id: id,
        createdAt: DateTime.utc(2026, 10, 1),
        content: LinkContent(url: url),
      ),
    );
  }

  @override
  Future<Bookmark> createNote(String text) async {
    if (failure != null) throw failure!;
    return _create(
      (id) => Bookmark(
        id: id,
        createdAt: DateTime.utc(2026, 10, 1),
        content: TextContent(text: text),
      ),
    );
  }

  @override
  Future<Bookmark> createAsset(
    String path,
    String fileName,
    AssetKind kind,
  ) async {
    if (failure != null) throw failure!;
    return _create(
      (id) => Bookmark(
        id: id,
        createdAt: DateTime.utc(2026, 10, 1),
        content: AssetContent(
          assetId: 'asset-$id',
          assetType: kind,
          fileName: fileName,
        ),
      ),
    );
  }

  @override
  Future<void> setFavourited(String id, bool value) async {
    _check(id);
    _updateEverywhere(id, (b) => b.copyWith(favourited: value));
  }

  @override
  Future<void> setArchived(String id, bool value) async {
    _check(id);
    _updateEverywhere(id, (b) => b.copyWith(archived: value));
  }

  @override
  Future<void> deleteBookmark(String id) async {
    _check(id);
    deleted.add(id);
    for (final entry in items.entries) {
      items[entry.key] = entry.value.where((b) => b.id != id).toList();
    }
  }

  @override
  Future<Set<String>> listIdsOf(String bookmarkId) async =>
      {...?listMembership[bookmarkId]};

  @override
  Future<void> addToList(String listId, String bookmarkId) async {
    _check(bookmarkId);
    listMembership.putIfAbsent(bookmarkId, () => {}).add(listId);
    final key = 'list:$listId';
    final members = items[key] ?? const <Bookmark>[];
    if (!members.any((b) => b.id == bookmarkId)) {
      items[key] = [_find(bookmarkId), ...members];
    }
  }

  @override
  Future<void> removeFromList(String listId, String bookmarkId) async {
    _check(bookmarkId);
    listMembership[bookmarkId]?.remove(listId);
    final key = 'list:$listId';
    items[key] = [...?items[key]?.where((b) => b.id != bookmarkId)];
  }

  @override
  Future<void> attachTag(String bookmarkId, String tagName) async {
    _check(bookmarkId);
    _updateEverywhere(
      bookmarkId,
      (b) => b.copyWith(
        tags: [...b.tags, BookmarkTag(id: 'tag-$tagName', name: tagName)],
      ),
    );
  }

  @override
  Future<void> detachTag(String bookmarkId, String tagId) async {
    _check(bookmarkId);
    _updateEverywhere(
      bookmarkId,
      (b) => b.copyWith(tags: b.tags.where((t) => t.id != tagId).toList()),
    );
  }

  @override
  Future<String> openableAssetUrl(String assetId) async =>
      'https://keep.example.com/api/public/assets/$assetId?token=t';

  @override
  Future<int> countUnarchived(BookmarkScope scope) async {
    countCalls.add(scope.key);
    return _visible(scope, false).length;
  }
}

class InMemoryHomePreferences implements HomePreferencesRepository {
  InMemoryHomePreferences({
    this.showArchived = false,
    this.sort = const FeedSort(),
  });

  @override
  bool showArchived;
  @override
  FeedSort sort;
  final scopes = <String, BookmarkScope>{};
  final counts = <String, Map<String, ItemCount>>{};
  final duplicateSettings = <(String, String), bool>{};
  final savedGroups = <String, List<GroupScope>>{};
  final collapsed = <String, Set<String>>{};

  @override
  Set<String> collapsedLists(String accountKey) =>
      collapsed[accountKey] ?? const {};

  @override
  Future<void> setCollapsedLists(String accountKey, Set<String> value) async =>
      collapsed[accountKey] = value;

  @override
  bool preventDuplicates(String accountKey, String listId) =>
      duplicateSettings[(accountKey, listId)] ?? true;

  @override
  Future<void> setPreventDuplicates(
    String accountKey,
    String listId,
    bool value,
  ) async => duplicateSettings[(accountKey, listId)] = value;

  @override
  List<GroupScope> groups(String accountKey) =>
      savedGroups[accountKey] ?? const [];

  @override
  Future<void> setGroups(
    String accountKey,
    List<GroupScope> value,
  ) async => savedGroups[accountKey] = value;

  @override
  Future<void> setShowArchived(bool value) async => showArchived = value;

  @override
  Future<void> setSort(FeedSort value) async => sort = value;

  @override
  BookmarkScope? lastScope(String accountKey) => scopes[accountKey];

  @override
  Future<void> setLastScope(String accountKey, BookmarkScope scope) async =>
      scopes[accountKey] = scope;

  @override
  Map<String, ItemCount> cachedCounts(String accountKey) =>
      counts[accountKey] ?? const {};

  @override
  Future<void> setCachedCounts(
    String accountKey,
    Map<String, ItemCount> value,
  ) async =>
      counts[accountKey] = value;
}
