import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/failure.dart';
import '../bookmarks_providers.dart';
import '../domain/duplicate_links.dart';
import '../domain/entities/bookmark.dart';
import '../domain/entities/bookmark_scope.dart';
import '../domain/repositories/bookmarks_repository.dart';
import 'feed_host.dart';
import 'viewmodels/lists_nav_view_model.dart';

/// Changes to a bookmark, shared by swipe actions, the viewer and sheets.
///
/// Updates are optimistic: the feed changes at once, the server call
/// follows, and a failure puts the item back and rethrows the [Failure] for
/// the caller to show.
class BookmarkActions {
  BookmarkActions(this._ref);

  final Ref _ref;

  BookmarksRepository get _repo => _ref.read(bookmarksRepositoryProvider);

  /// Drawer counts are now out of date.
  void _changed() => _ref.read(listsNavViewModelProvider.notifier).markStale();

  Future<Bookmark> toggleFavourite(BookmarkFeedHost host, Bookmark b) =>
      _update(
        host,
        b,
        b.copyWith(favourited: !b.favourited),
        () => _repo.setFavourited(b.id, !b.favourited),
      );

  Future<Bookmark> toggleArchive(BookmarkFeedHost host, Bookmark b) => _update(
    host,
    b,
    b.copyWith(archived: !b.archived),
    () => _repo.setArchived(b.id, !b.archived),
  );

  Future<void> undoArchive(
    BookmarkFeedHost host,
    Bookmark original,
    int index,
  ) => _undoFlag(
    host,
    original,
    index,
    original.copyWith(archived: !original.archived),
    () => _repo.setArchived(original.id, original.archived),
  );

  Future<void> undoFavourite(
    BookmarkFeedHost host,
    Bookmark original,
    int index,
  ) => _undoFlag(
    host,
    original,
    index,
    original.copyWith(favourited: !original.favourited),
    () => _repo.setFavourited(original.id, original.favourited),
  );

  /// Restore items in their old position even if the flag change removed them.
  Future<void> _undoFlag(
    BookmarkFeedHost host,
    Bookmark original,
    int index,
    Bookmark changed,
    Future<void> Function() save,
  ) async {
    host.restore(original, index);
    try {
      await save();
      _changed();
    } on Failure {
      host.applyChange(changed);
      rethrow;
    }
  }

  /// Staged but not yet deleted on the server (Undo still offered).
  final _deleting = <String>{};

  /// Feeds leave these out of fresh pages: the server still has them, and a
  /// refresh during the Undo window would otherwise bring them back.
  bool isBeingDeleted(String id) => _deleting.contains(id);

  /// Deleting can't be undone on the server, so it happens in two steps:
  /// [stageDelete] hides the item now (returns where it was), and
  /// [commitDelete] tells the server once the chance to undo has passed.
  int stageDelete(BookmarkFeedHost host, Bookmark b) {
    _deleting.add(b.id);
    final index = host.indexOf(b.id);
    host.remove(b.id);
    return index;
  }

  void undoDelete(BookmarkFeedHost host, Bookmark b, int index) {
    _deleting.remove(b.id);
    host.restore(b, index);
  }

  Future<void> commitDelete(BookmarkFeedHost host, Bookmark b, int index) async {
    try {
      await _repo.deleteBookmark(b.id);
      _changed();
    } on Failure {
      host.restore(b, index); // no-op if that screen has closed since
      rethrow;
    } finally {
      _deleting.remove(b.id);
    }
  }

  /// Stage and commit at once (no undo window).
  Future<void> delete(BookmarkFeedHost host, Bookmark b) =>
      commitDelete(host, b, stageDelete(host, b));

  bool _protectsList(String id) => _ref
      .read(homePreferencesProvider)
      .preventDuplicates(_ref.read(accountKeyProvider), id);

  /// Avoid re-saving an existing link: Karakeep would unarchive it and
  /// change its date before we had a chance to check the destination.
  Future<Bookmark> createLink(
    String url, {
    required BookmarkScope scope,
    required bool manualList,
  }) async {
    if (scope is! ListScope || !_protectsList(scope.id)) {
      return create(
        (repo) => repo.createLink(url),
        scope: scope,
        manualList: manualList,
      );
    }
    final repo = _repo;
    final existing = await repo.findLink(url);
    final key = linkKey(url, existing?.tags ?? const []);
    final saved = await _checkAndSave(repo, scope.id, key, () async {
      if (!manualList) return repo.createLink(url);
      final bookmark = existing ?? await repo.createLink(url);
      await repo.addToList(scope.id, bookmark.id);
      return bookmark;
    });
    _changed();
    return saved;
  }

  final _adding = <(String, LinkKey)>{};

  /// Check the whole list, including archived items and pages the user
  /// hasn't scrolled to. Never delete or merge copies on the server.
  Future<T> _checkAndSave<T>(
    BookmarksRepository repo,
    String listId,
    LinkKey key,
    Future<T> Function() save,
  ) async {
    final pending = (listId, key);
    if (!_adding.add(pending)) throw const DuplicateLinkFailure();
    try {
      final list = ListScope(id: listId, name: '', icon: '');
      final seen = <String>{};
      String? cursor;
      do {
        final page = await repo.getBookmarks(
          list,
          includeArchived: true,
          cursor: cursor,
        );
        if (page.bookmarks.any(
          (b) => b.url == key.url && bookmarkLinkKey(b) == key,
        )) {
          throw const DuplicateLinkFailure();
        }
        cursor = page.nextCursor;
        if (cursor != null && !seen.add(cursor)) {
          throw const UnknownFailure('Couldn’t check the rest of the list.');
        }
      } while (cursor != null);
      return await save();
    } finally {
      _adding.remove(pending);
    }
  }

  /// Saves a new bookmark with [make] and puts it where it was added from:
  /// into the open list ([manualList] — smart lists fill themselves), under
  /// the open tag, or among favorites.
  Future<Bookmark> create(
    Future<Bookmark> Function(BookmarksRepository repo) make, {
    BookmarkScope? scope,
    bool manualList = false,
  }) async {
    var b = await make(_repo);
    switch (scope) {
      case ListScope(:final id) when manualList:
        await _addBookmark(id, b);
      case TagScope(:final name):
        await _repo.attachTag(b.id, name);
      case FavouritesScope():
        await _repo.setFavourited(b.id, true);
        b = b.copyWith(favourited: true);
      default:
        break;
    }
    _changed();
    return b;
  }

  Future<Set<String>> listIdsOf(Bookmark b) => _repo.listIdsOf(b.id);

  Future<void> _addBookmark(String listId, Bookmark b) async {
    final repo = _repo;
    final key = bookmarkLinkKey(b);
    Future<void> add() => repo.addToList(listId, b.id);
    if (key != null && _protectsList(listId)) {
      await _checkAndSave(repo, listId, key, add);
    } else {
      await add();
    }
  }

  Future<void> setInList(
    BookmarkFeedHost host,
    Bookmark b,
    String listId, {
    required bool member,
  }) async {
    if (member) {
      await _addBookmark(listId, b);
    } else {
      await _repo.removeFromList(listId, b.id);
      host.removedFromList(listId, b.id);
    }
    _changed();
  }

  /// Returns the bookmark with its tags as the server now has them.
  Future<Bookmark> attachTag(
    BookmarkFeedHost host,
    Bookmark b,
    String name,
  ) async {
    await _repo.attachTag(b.id, name);
    return _refresh(host, b.id);
  }

  Future<Bookmark> detachTag(
    BookmarkFeedHost host,
    Bookmark b,
    BookmarkTag tag,
  ) async {
    await _repo.detachTag(b.id, tag.id);
    final fresh = await _refresh(host, b.id);
    if (host.isActive) host.removedTag(tag.id, fresh);
    return fresh;
  }

  Future<Bookmark> _refresh(BookmarkFeedHost host, String id) async {
    final fresh = await _repo.getBookmark(id);
    host.applyChange(fresh);
    _changed();
    return fresh;
  }

  Future<Bookmark> _update(
    BookmarkFeedHost host,
    Bookmark before,
    Bookmark after,
    Future<void> Function() call,
  ) async {
    final index = host.indexOf(before.id);
    host.applyChange(after);
    try {
      await call();
      _changed();
      return after;
    } on Failure {
      host.restore(before, index);
      rethrow;
    }
  }
}

final bookmarkActionsProvider = Provider<BookmarkActions>(BookmarkActions.new);
