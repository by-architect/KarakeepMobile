import 'dart:convert';

import 'package:dio/dio.dart';

import '../../../../core/error/failure.dart';
import '../../../../core/network/failure_mapper.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/entities/bookmark_list.dart';
import '../../domain/entities/bookmark_scope.dart';
import '../../domain/entities/sort_order.dart';
import '../../domain/repositories/bookmarks_repository.dart';
import '../datasources/remote/bookmarks_remote_data_source.dart';
import '../mappers/bookmark_json.dart';

class BookmarksRepositoryImpl implements BookmarksRepository {
  BookmarksRepositoryImpl(this._remote);

  static const _pageSize = 30;

  /// Largest page the server allows; used when only counting.
  static const _countPageSize = 100;

  /// Stop counting past this many pages (10k items) rather than hammer the
  /// server; the count is then a lower bound.
  static const _maxCountPages = 100;

  /// Loading a whole feed to sort it stops past 5k items.
  static const _maxAllPages = 50;

  final BookmarksRemoteDataSource _remote;

  /// Changes sent but not yet answered. Feeds and counts wait for them: a
  /// refresh racing an archive still on its way would otherwise bring the
  /// item back, since the server hadn't saved it yet.
  final _pendingWrites = <Future<void>>{};

  @override
  Future<BookmarkPage> getBookmarks(
    BookmarkScope scope, {
    required bool includeArchived,
    SortOrder order = SortOrder.newestFirst,
    String? cursor,
  }) =>
      _read(() => _page(scope, includeArchived, order, cursor, _pageSize));

  @override
  Future<List<Bookmark>> getAllBookmarks(
    BookmarkScope scope, {
    required bool includeArchived,
  }) =>
      _read(() async {
        final all = <Bookmark>[];
        String? cursor;
        for (var page = 0; page < _maxAllPages; page++) {
          final result = await _page(
            scope,
            includeArchived,
            SortOrder.newestFirst,
            cursor,
            _countPageSize,
          );
          all.addAll(result.bookmarks);
          cursor = result.nextCursor;
          if (cursor == null) break;
        }
        return all;
      });

  Future<BookmarkPage> _page(
    BookmarkScope scope,
    bool includeArchived,
    SortOrder order,
    String? cursor,
    int limit,
  ) async {
    final archived = includeArchived ? null : false;
    // Only sent when it differs from the server's default (newest first).
    final sortOrder = order == SortOrder.oldestFirst ? 'asc' : null;
    switch (scope) {
      case AllScope() || FavouritesScope() || ArchivedScope():
        return _toPage(
          await _remote.getBookmarks(
            archived: scope is ArchivedScope ? true : archived,
            favourited: scope is FavouritesScope ? true : null,
            sortOrder: sortOrder,
            cursor: cursor,
            limit: limit,
          ),
        );
      case ListScope() || TagScope():
        return _toPage(
          await _remote.getFilteredBookmarks(
            listId: scope is ListScope ? scope.id : null,
            tagId: scope is TagScope ? scope.id : null,
            archived: archived,
            sortOrder: sortOrder,
            cursor: cursor,
            limit: limit,
          ),
        );
      case GroupScope():
        return _groupPage(scope, includeArchived, order, cursor, limit);
    }
  }

  /// List and tag feeds share Karakeep's inclusive (date, id) cursor.
  /// One extra item per source gives us the first unseen item of the union,
  /// even when the pages overlap completely.
  Future<BookmarkPage> _groupPage(
    GroupScope group,
    bool includeArchived,
    SortOrder order,
    String? cursor,
    int limit,
  ) async {
    final size = limit.clamp(1, _countPageSize - 1);
    final sources = <BookmarkScope>[
      for (final MapEntry(:key, :value) in group.lists.entries)
        ListScope(id: key, name: value, icon: ''),
      for (final MapEntry(:key, :value) in group.tags.entries)
        TagScope(id: key, name: value),
    ];
    final byId = <String, Bookmark>{};
    Future<void> loadSource(BookmarkScope source) async {
      try {
        final page = await _guard(
          () => _page(source, includeArchived, order, cursor, size + 1),
        );
        for (final b in page.bookmarks) {
          byId[b.id] = b;
        }
      } on NotFoundFailure {
        // A list deleted on another device shouldn't break the other sources.
      }
    }

    // Bound parallel requests even for a group with many tags.
    for (var i = 0; i < sources.length; i += 4) {
      await Future.wait(sources.skip(i).take(4).map(loadSource));
    }
    final sorted = byId.values.toList()
      ..sort((a, b) {
        final date = a.createdAt.compareTo(b.createdAt);
        if (date == 0) return b.id.compareTo(a.id);
        return order == SortOrder.oldestFirst ? date : -date;
      });
    final next = sorted.elementAtOrNull(size);
    return BookmarkPage(
      bookmarks: sorted.take(size).toList(),
      nextCursor: next == null
          ? null
          : jsonEncode({
              'id': next.id,
              'createdAt': next.createdAt.toUtc().toIso8601String(),
            }),
    );
  }

  BookmarkPage _toPage(
    ({List<Object?> bookmarks, String? nextCursor}) result,
  ) {
    return BookmarkPage(
      bookmarks: [
        for (final b in result.bookmarks.cast<Map<String, Object?>>())
          BookmarkJson.bookmark(b),
      ],
      nextCursor: result.nextCursor,
    );
  }

  @override
  Future<BookmarkPage> search(String query, {String? cursor}) => _read(
        () async => _toPage(
          await _remote.search(query: query, cursor: cursor, limit: _pageSize),
        ),
      );

  @override
  Future<List<TagSummary>> getTags() => _read(() async {
        final tags = await _remote.getTags();
        return [
          for (final t in tags.cast<Map<String, Object?>>())
            TagSummary(
              id: t['id']! as String,
              name: t['name']! as String,
              count: (t['numBookmarks'] as num?)?.toInt() ?? 0,
            ),
        ];
      });

  @override
  Future<BookmarkList> createList({
    required String name,
    required String icon,
    required ListKind kind,
    String? query,
    String? parentId,
    String? description,
  }) => _write(() async {
    final json = await _remote.createList({
      'name': name.trim(),
      'icon': icon,
      'type': kind == ListKind.smart ? 'smart' : 'manual',
      if (kind == ListKind.smart) 'query': query?.trim(),
      'parentId': ?parentId,
      'description': ?description,
    });
    return BookmarkJson.list(json);
  });

  @override
  Future<BookmarkList> editList(BookmarkList list) => _write(() async {
    final json = await _remote.editList(list.id, {
      'name': list.name.trim(),
      'icon': list.icon,
      'description': list.description,
      if (list.kind == ListKind.smart) 'query': list.query?.trim(),
      // Omitting parentId would leave the list under its previous parent.
      'parentId': list.parentId,
    });
    return BookmarkJson.list(json);
  });

  @override
  Future<String> createRssFeed({
    required String name,
    required String url,
    required bool importTags,
  }) => _write(() async {
    // Karakeep allows duplicate subscriptions. A second feed with the same
    // name would also silently join the first feed's smart list.
    final feeds = await _remote.getRssFeeds();
    final address = Uri.parse(url.trim()).removeFragment();
    for (final feed in feeds.cast<Map<String, Object?>>()) {
      if (Uri.tryParse(feed['url']! as String)?.removeFragment() == address) {
        throw const UnknownFailure('You already subscribe to this feed.');
      }
      if (feed['name'] == name.trim()) {
        throw const UnknownFailure('Another feed already uses this name.');
      }
    }
    return _remote.createRssFeed(
      name: name.trim(),
      url: url.trim(),
      importTags: importTags,
    );
  });

  @override
  Future<void> fetchRssFeed(String id) => _write(() => _remote.fetchRssFeed(id));

  @override
  Future<TagSummary> createTag(String name) => _write(() async {
        final json = await _remote.createTag(name.trim());
        return TagSummary(
          id: json['id']! as String,
          name: json['name']! as String,
          count: 0,
        );
      });

  @override
  Future<void> deleteList(String id) => _write(() => _remote.deleteList(id));

  @override
  Future<void> deleteTag(String id) => _write(() => _remote.deleteTag(id));

  @override
  Future<List<BookmarkList>> getLists() => _read(() async {
        final lists = await _remote.getLists();
        return [
          for (final l in lists.cast<Map<String, Object?>>())
            BookmarkJson.list(l),
        ];
      });

  @override
  Future<Map<String, int>> getListTotals() => _read(() async {
        final stats = await _remote.getListStats();
        return {
          for (final MapEntry(:key, :value) in stats.entries)
            if (value is num) key: value.toInt(),
        };
      });

  @override
  Future<LibraryTotals> getLibraryTotals() => _read(() async {
        final stats = await _remote.getUserStats();
        int read(String key) => (stats[key] as num?)?.toInt() ?? 0;
        return LibraryTotals(
          bookmarks: read('numBookmarks'),
          favourites: read('numFavorites'),
          archived: read('numArchived'),
        );
      });

  @override
  Future<Bookmark> getBookmark(String id) =>
      _read(() async => BookmarkJson.bookmark(await _remote.getBookmark(id)));

  @override
  Future<String?> getReaderHtml(String id) => _guard(() async {
    final json = await _remote.getBookmark(id, includeContent: true);
    final content = json['content'];
    final html = content is Map ? content['htmlContent'] as String? : null;
    return (html == null || html.trim().isEmpty) ? null : html;
  });

  @override
  Future<Bookmark?> findLink(String url) => _read(() async {
    final id = await _remote.checkUrl(url);
    if (id == null) return null;
    // check-url also matches other fragments and trailing slashes. The
    // create endpoint reuses a bookmark only for the exact address.
    final b = BookmarkJson.bookmark(await _remote.getBookmark(id));
    return b.content is LinkContent && b.url == url ? b : null;
  });

  @override
  Future<Bookmark> createLink(String url) => _write(
    () async => BookmarkJson.bookmark(
      await _remote.createBookmark({
        'type': 'link',
        'url': url.trim(),
        'source': 'mobile',
      }),
    ),
  );

  @override
  Future<Bookmark> createNote(String text) => _write(
    () async => BookmarkJson.bookmark(
      await _remote.createBookmark({
        'type': 'text',
        'text': text,
        'source': 'mobile',
      }),
    ),
  );

  @override
  Future<Bookmark> createAsset(String path, String fileName, AssetKind kind) =>
      _write(() async {
        final assetId = await _remote.uploadAsset(path, fileName);
        return BookmarkJson.bookmark(
          await _remote.createBookmark({
            'type': 'asset',
            'assetType': kind.name,
            'assetId': assetId,
            'fileName': fileName,
            'source': 'mobile',
          }),
        );
      });

  @override
  Future<Bookmark> editBookmark(
    String id, {
    String? title,
    String? note,
    String? url,
    String? text,
  }) => _write(
    () async => BookmarkJson.bookmark(
      await _remote.editBookmark(id, {
        if (title != null) 'title': title.isEmpty ? null : title,
        'note': ?note,
        'url': ?url,
        'text': ?text,
      }),
    ),
  );

  @override
  Future<void> setFavourited(String id, bool value) =>
      _write(() => _remote.patchBookmark(id, {'favourited': value}));

  @override
  Future<void> setArchived(String id, bool value) =>
      _write(() => _remote.patchBookmark(id, {'archived': value}));

  @override
  Future<void> deleteBookmark(String id) =>
      _write(() => _remote.deleteBookmark(id));

  @override
  Future<Set<String>> listIdsOf(String bookmarkId) => _read(() async {
        final lists = await _remote.getBookmarkLists(bookmarkId);
        return {
          for (final l in lists.cast<Map<String, Object?>>()) l['id']! as String,
        };
      });

  @override
  Future<void> addToList(String listId, String bookmarkId) =>
      _write(() => _remote.addToList(listId, bookmarkId));

  @override
  Future<void> removeFromList(String listId, String bookmarkId) =>
      _write(() => _remote.removeFromList(listId, bookmarkId));

  @override
  Future<void> attachTag(String bookmarkId, String tagName) => _write(
        () => _remote.attachTags(bookmarkId, [
          {'tagName': tagName.trim(), 'attachedBy': 'human'},
        ]),
      );

  @override
  Future<void> detachTag(String bookmarkId, String tagId) => _write(
        () => _remote.detachTags(bookmarkId, [
          {'tagId': tagId},
        ]),
      );

  @override
  Future<String> openableAssetUrl(String assetId) =>
      _guard(() => _remote.signedAssetUrl(assetId));

  @override
  Future<int> countUnarchived(BookmarkScope scope) => _read(() async {
        var count = 0;
        String? cursor;
        for (var page = 0; page < _maxCountPages; page++) {
          final result = await _page(
            scope,
            false,
            SortOrder.newestFirst,
            cursor,
            _countPageSize,
          );
          count += result.bookmarks.length;
          cursor = result.nextCursor;
          if (cursor == null) break;
        }
        return count;
      });

  /// A change: tracked until the server answers, so reads can wait for it.
  Future<T> _write<T>(Future<T> Function() body) {
    final result = _guard(body);
    final settled = result.then<void>((_) {}, onError: (Object _) {});
    _pendingWrites.add(settled);
    settled.whenComplete(() => _pendingWrites.remove(settled));
    return result;
  }

  /// A read that should see every change this app already sent.
  Future<T> _read<T>(Future<T> Function() body) => _guard(() async {
        while (_pendingWrites.isNotEmpty) {
          await Future.wait(_pendingWrites.toList());
        }
        return body();
      });

  Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on Failure {
      rethrow;
    } on DioException catch (e) {
      throw mapDioException(e);
    } on FormatException {
      throw const UnknownFailure('Unexpected response from the server.');
    } on TypeError {
      throw const UnknownFailure('Unexpected response from the server.');
    }
  }
}
