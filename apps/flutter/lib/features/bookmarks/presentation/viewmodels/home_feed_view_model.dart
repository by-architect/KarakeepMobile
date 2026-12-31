import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/error/failure.dart';
import '../../bookmarks_providers.dart';
import '../../domain/duplicate_links.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/entities/bookmark_scope.dart';
import '../../domain/entities/sort_order.dart';
import '../../domain/feed_rules.dart';
import '../../domain/repositories/bookmarks_repository.dart';
import '../../domain/repositories/home_preferences_repository.dart';
import '../bookmark_actions.dart';
import '../feed_host.dart';
import '../state/home_feed_state.dart';
import '../state/lists_nav_state.dart';

/// The bookmark feed on the home screen: which scope, in which order,
/// whether archived items show, and paging. All of it is remembered on the
/// device.
class HomeFeedViewModel extends Notifier<HomeFeedState>
    with BookmarkFeedHost {
  /// Bumped whenever the query changes, so late pages of an old query drop.
  var _generation = 0;

  BookmarksRepository get _repo => ref.read(bookmarksRepositoryProvider);
  HomePreferencesRepository get _prefs => ref.read(homePreferencesProvider);
  String get _account => ref.read(accountKeyProvider);

  @override
  HomeFeedState build() {
    final prefs = ref.watch(homePreferencesProvider);
    final account = ref.watch(accountKeyProvider);
    final scope = prefs.lastScope(account) ?? const AllScope();
    Future.microtask(_loadFirstPage);
    return HomeFeedState(
      scope: scope,
      preventDuplicates:
          scope is ListScope && prefs.preventDuplicates(account, scope.id),
      showArchived: prefs.showArchived,
      sort: prefs.sort,
    );
  }

  // ── BookmarkFeedHost ──────────────────────────────────────────────────

  BookmarkScope get scope => state.scope;

  @override
  List<Bookmark> get items => state.bookmarks;

  @override
  set items(List<Bookmark> value) => state = state.copyWith(
    bookmarks: state.preventDuplicates ? uniqueLinks(value) : value,
  );

  @override
  bool get isActive => ref.mounted;

  @override
  bool get canLoadMore => state.hasMore;

  @override
  bool keeps(Bookmark bookmark) => belongsInFeed(
        bookmark,
        state.scope,
        includeArchived: state.showArchived,
      );

  @override
  void removedTag(String tagId, Bookmark bookmark) {
    if (state.scope case GroupScope(:final lists, :final tags)
        when lists.isNotEmpty &&
            tags.containsKey(tagId) &&
            !bookmark.tags.any((t) => tags.containsKey(t.id))) {
      // If the last matching tag was removed, a selected list might
      // still contain this bookmark.
      refresh();
    }
  }

  @override
  void removedFromList(String listId, String bookmarkId) {
    if (state.scope case ListScope(:final id) when id == listId) {
      remove(bookmarkId);
    } else if (state.scope case GroupScope(:final lists)
        when lists.containsKey(listId)) {
      refresh(); // The item might still match another source.
    }
  }

  // ── Scope, order & filter ─────────────────────────────────────────────

  /// Keep the open title and scoped searches current after a list edit.
  void syncLists(List<ListEntry> previous, List<ListEntry> lists) {
    final current = state.scope;
    if (current is! ListScope && current is! GroupScope) return;
    final byId = {for (final e in lists) e.list.id: e.list};
    if (current is ListScope) {
      final list = byId[current.id];
      if (list == null) return;
      if (list.name != current.name || list.icon != current.icon) {
        final scope = ListScope(id: list.id, name: list.name, icon: list.icon);
        state = state.copyWith(scope: scope);
        _prefs.setLastScope(_account, scope);
      }
    } else if (current is GroupScope) {
      final updated = current.withListNames({
        for (final list in byId.values) list.id: list.name,
      });
      if (!identical(updated, current)) state = state.copyWith(scope: updated);
    }
    if (previous.any((e) {
      final list = byId[e.list.id];
      return list != null &&
          list.query != e.list.query &&
          switch (current) {
            ListScope() => current.id == list.id,
            GroupScope() => current.lists.containsKey(list.id),
            _ => false,
          };
    })) {
      refresh();
    }
  }

  Future<void> selectScope(BookmarkScope scope) async {
    if (scope == state.scope && scope is! GroupScope) return;
    state = _fresh(scope: scope);
    await Future.wait([_prefs.setLastScope(_account, scope), _loadFirstPage()]);
  }

  Future<void> setShowArchived(bool value) async {
    if (value == state.showArchived) return;
    state = _fresh(showArchived: value);
    await Future.wait([_prefs.setShowArchived(value), _loadFirstPage()]);
  }

  Future<void> setPreventDuplicates(bool value) async {
    final scope = state.scope;
    if (scope is! ListScope || value == state.preventDuplicates) return;
    state = _fresh().copyWith(preventDuplicates: value);
    await Future.wait([
      _prefs.setPreventDuplicates(_account, scope.id, value),
      _loadFirstPage(),
    ]);
  }

  Future<void> setSort(FeedSort value) async {
    if (value == state.sort) return;
    state = _fresh(sort: value);
    await Future.wait([_prefs.setSort(value), _loadFirstPage()]);
  }

  /// A tag was deleted: take it off the cards already on screen.
  void forgetTag(String tagId) {
    if (!state.bookmarks.any((b) => b.tags.any((t) => t.id == tagId))) return;
    items = [
      for (final b in state.bookmarks)
        b.tags.any((t) => t.id == tagId)
            ? b.copyWith(tags: [...b.tags.where((t) => t.id != tagId)])
            : b,
    ];
  }

  /// Empty feed for a new query, keeping whatever isn't changed.
  HomeFeedState _fresh({
    BookmarkScope? scope,
    bool? showArchived,
    FeedSort? sort,
  }) => HomeFeedState(
    scope: scope ?? state.scope,
    preventDuplicates: scope == null
        ? state.preventDuplicates
        : scope is ListScope && _prefs.preventDuplicates(_account, scope.id),
    showArchived: showArchived ?? state.showArchived,
    sort: sort ?? state.sort,
  );

  /// Pull-to-refresh: keeps current items on screen until the new page lands.
  Future<void> refresh() => _loadFirstPage(keepItems: true);

  Future<void> retry() {
    state = state.copyWith(status: FeedStatus.loading, error: () => null);
    return _loadFirstPage();
  }

  Future<BookmarkPage> _page(int generation, {String? cursor}) {
    final scope = state.scope;
    final sort = state.sort;
    final archived = state.showArchived;
    return visiblePage(
      isBeingDeleted: ref.read(bookmarkActionsProvider).isBeingDeleted,
      current: () => ref.mounted && generation == _generation,
      preventDuplicates: state.preventDuplicates,
      previous: cursor == null ? const [] : items,
      cursor: cursor,
      fetch: (next) async {
        if (sort.byServer) {
          return _repo.getBookmarks(
            scope,
            includeArchived: archived,
            order: sort.serverOrder,
            cursor: next,
          );
        }
        final all = await _repo.getAllBookmarks(
          scope,
          includeArchived: archived,
        );
        return BookmarkPage(bookmarks: sortLocally(all, sort));
      },
    );
  }

  Future<void> _loadFirstPage({bool keepItems = false}) async {
    final generation = ++_generation;
    final scope = state.scope;
    if (!keepItems) {
      state = state.copyWith(
        status: FeedStatus.loading,
        bookmarks: const [],
        nextCursor: () => null,
        error: () => null,
        loadMoreError: () => null,
      );
    }
    try {
      final page = await _page(generation);
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        status: FeedStatus.ready,
        bookmarks: page.bookmarks,
        nextCursor: () => page.nextCursor,
        error: () => null,
        loadMoreError: () => null,
        loadingMore: false,
      );
    } on NotFoundFailure {
      // The remembered list was deleted (maybe on another device).
      if (!ref.mounted || generation != _generation) return;
      if (scope is ListScope) {
        await selectScope(const AllScope());
      }
    } on Failure catch (f) {
      if (!ref.mounted || generation != _generation) return;
      if (keepItems && state.bookmarks.isNotEmpty) {
        state = state.copyWith(loadMoreError: () => f.message);
      } else {
        state = state.copyWith(status: FeedStatus.error, error: () => f.message);
      }
    }
  }

  @override
  Future<void> loadMore() async {
    final cursor = state.nextCursor;
    if (cursor == null || state.loadingMore) return;
    if (state.status != FeedStatus.ready) return;

    final generation = _generation;
    state = state.copyWith(loadingMore: true, loadMoreError: () => null);
    try {
      final page = await _page(generation, cursor: cursor);
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        bookmarks: [...state.bookmarks, ...page.bookmarks],
        nextCursor: () => page.nextCursor,
        loadingMore: false,
      );
    } on Failure catch (f) {
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        loadingMore: false,
        loadMoreError: () => f.message,
      );
    }
  }
}

final homeFeedViewModelProvider =
    NotifierProvider.autoDispose<HomeFeedViewModel, HomeFeedState>(
  HomeFeedViewModel.new,
);
