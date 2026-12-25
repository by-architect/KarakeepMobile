import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/error/failure.dart';
import '../../bookmarks_providers.dart';
import '../../domain/entities/bookmark_list.dart';
import '../../domain/entities/bookmark_scope.dart';
import '../../domain/repositories/bookmarks_repository.dart';
import '../state/lists_nav_state.dart';

typedef RssSubscription = ({BookmarkList? list, String message});

/// The list picker in the drawer: lists as a tree, each with
/// `unarchived / total`.
///
/// Totals come straight from the server. Karakeep has no unarchived count,
/// so those are counted in the background, a few scopes at a time, and cached
/// on the device so the drawer shows last known numbers instantly.
class ListsNavViewModel extends Notifier<ListsNavState> {
  static const _parallelCounts = 3;

  /// Tags the drawer shows before "Show all" — only those get counted until
  /// the rest are shown, since each count costs requests.
  static const topTags = 10;
  static const _staleAfter = Duration(minutes: 2);

  var _generation = 0;
  DateTime? _lastRefresh;

  BookmarksRepository get _repo => ref.read(bookmarksRepositoryProvider);

  @override
  ListsNavState build() {
    final prefs = ref.watch(homePreferencesProvider);
    final account = ref.watch(accountKeyProvider);
    Future.microtask(refresh);
    return ListsNavState(
      counts: prefs.cachedCounts(account),
      categories: prefs.categories(account),
    );
  }

  Future<CategoryScope> saveCategory({
    String? id,
    required String name,
    required Set<String> listIds,
    required Set<String> tagIds,
  }) async {
    final title = name.trim();
    if (title.isEmpty) throw const UnknownFailure('Give the category a name.');
    if (state.categories.any(
      (c) => c.id != id && c.name.toLowerCase() == title.toLowerCase(),
    )) {
      throw const UnknownFailure('A category with this name already exists.');
    }
    final category = CategoryScope(
      id: id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: title,
      lists: {
        for (final entry in state.lists)
          if (listIds.contains(entry.list.id)) entry.list.id: entry.list.name,
      },
      tags: {
        for (final tag in state.tags)
          if (tagIds.contains(tag.id)) tag.id: tag.name,
      },
    );
    if (category.isEmpty) {
      throw const UnknownFailure('Choose at least one list or tag.');
    }
    await _setCategories(
      [
        for (final c in state.categories)
          if (c.id != id) c,
        category,
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
    );
    return category;
  }

  Future<void> deleteCategory(CategoryScope category) =>
      _setCategories(state.categories.where((c) => c != category).toList());

  Future<void> _setCategories(List<CategoryScope> categories) async {
    try {
      await ref
          .read(homePreferencesProvider)
          .setCategories(ref.read(accountKeyProvider), categories);
      if (ref.mounted) state = state.copyWith(categories: categories);
    } on Exception {
      throw const UnknownFailure('Couldn’t save categories on this device.');
    }
  }

  /// A list or tag can belong to several categories. Keep empty categories
  /// editable when their last source goes away.
  Future<void> _removeSource({String? listId, String? tagId}) async {
    if (!state.categories.any(
      (c) => c.lists.containsKey(listId) || c.tags.containsKey(tagId),
    )) {
      return;
    }
    await _setCategories([
      for (final c in state.categories)
        CategoryScope(
          id: c.id,
          name: c.name,
          lists: {...c.lists}..remove(listId),
          tags: {...c.tags}..remove(tagId),
        ),
    ]);
  }

  Future<void> loadTags() async {
    final generation = _generation;
    state = state.copyWith(tagsError: () => null);
    try {
      final tags = await _repo.getTags();
      if (!ref.mounted) return;
      final previous = state.counts;
      state = state.copyWith(
        tags: tags,
        tagsLoaded: true,
        counts: {
          ...previous,
          for (final t in tags)
            _tagKey(t): ItemCount(
              total: t.count,
              unarchived: previous[_tagKey(t)]?.unarchived,
            ),
        },
      );
      await _countTags(generation);
    } on Failure catch (f) {
      if (!ref.mounted) return;
      state = state.copyWith(tagsLoaded: true, tagsError: () => f.message);
    }
  }

  /// Creates a list, shows it at once and reloads the drawer. Throws
  /// `Failure` for the form.
  Future<BookmarkList> createList({
    required String name,
    required String icon,
    required ListKind kind,
    String? query,
    String? parentId,
  }) async {
    final list = await _repo.createList(
      name: name,
      icon: icon,
      kind: kind,
      query: query,
      parentId: parentId,
    );
    if (ref.mounted) {
      state = state.copyWith(
        lists: buildTree([for (final e in state.lists) e.list, list]),
      );
    }
    unawaited(refresh());
    return list;
  }

  /// Each step is a separate server operation. Once subscribed, a failed
  /// fetch or list must never make the form resubmit the subscription.
  Future<RssSubscription> subscribeToFeed({
    required String name,
    required String url,
    required bool createSmartList,
    required bool importTags,
  }) async {
    final title = name.trim();
    if (createSmartList) {
      // Karakeep's quoted search values cannot escape a double quote.
      if (title.contains('"')) {
        throw const UnknownFailure('Remove double quotes to create a smart list.');
      }
      if (state.lists.any((entry) => entry.list.name == title)) {
        throw const UnknownFailure(
          'A list already uses this name. Rename the feed or turn off the smart list.',
        );
      }
    }
    final repo = _repo;
    final id = await repo.createRssFeed(
      name: title,
      url: url,
      importTags: importTags,
    );
    final messages = ['Feed added.'];
    try {
      await repo.fetchRssFeed(id);
    } on Failure {
      messages.add('The first import will wait for the next scheduled check.');
    }
    BookmarkList? list;
    if (createSmartList && ref.mounted) {
      try {
        list = await createList(
          name: title,
          icon: '📡',
          kind: ListKind.smart,
          query: 'feed:"$title"',
        );
      } on Failure {
        messages.add('Couldn’t create the smart list.');
      }
    }
    markStale();
    if (messages.length == 1) {
      messages.add('New posts will appear after Karakeep imports them.');
    }
    return (list: list, message: messages.join(' '));
  }

  /// Creates a tag (with no bookmarks yet) and reloads tags.
  Future<TagSummary> createTag(String name) async {
    final tag = await _repo.createTag(name);
    unawaited(loadTags());
    return tag;
  }

  /// Deletes a list on the server. Its bookmarks stay; lists inside it move
  /// up to the top level (the tree does that by itself once the parent is
  /// gone). Throws `Failure`.
  Future<void> deleteList(BookmarkList list) async {
    await _repo.deleteList(list.id);
    if (!ref.mounted) return;
    state = state.copyWith(
      lists: buildTree([
        for (final e in state.lists)
          if (e.list.id != list.id) e.list,
      ]),
    );
    unawaited(refresh());
    await _removeSource(listId: list.id);
  }

  /// Deletes a tag everywhere; the bookmarks that had it stay. Throws
  /// `Failure`.
  Future<void> deleteTag(TagSummary tag) async {
    await _repo.deleteTag(tag.id);
    if (!ref.mounted) return;
    state = state.copyWith(
      tags: [
        for (final t in state.tags)
          if (t.id != tag.id) t,
      ],
    );
    unawaited(loadTags());
    await _removeSource(tagId: tag.id);
  }

  /// Something changed on the server (archive, delete, list membership…):
  /// refresh counts next time the drawer opens.
  void markStale() => _lastRefresh = null;

  void toggleAllTags() {
    state = state.copyWith(showAllTags: !state.showAllTags);
    if (state.showAllTags) _countTags(_generation, onlyMissing: true);
  }

  static String _tagKey(TagSummary t) => TagScope.prefix + t.id;

  /// Unarchived counts for the tags on show ([onlyMissing]: just those
  /// that have none yet).
  Future<void> _countTags(int generation, {bool onlyMissing = false}) =>
      _countUnarchived(
        generation,
        [
          for (final t in state.showAllTags
              ? state.tags
              : state.tags.take(topTags))
            if (!onlyMissing || state.counts[_tagKey(t)]?.unarchived == null)
              TagScope(id: t.id, name: t.name),
        ],
        listsSpinner: false,
      );

  /// Called when the drawer opens; skips if the data is recent.
  void refreshIfStale() {
    final last = _lastRefresh;
    if (last == null || DateTime.now().difference(last) > _staleAfter) {
      refresh();
    }
  }

  Future<void> refresh() async {
    final generation = ++_generation;
    _lastRefresh = DateTime.now();
    try {
      final results = await Future.wait<Object>([
        _repo.getLists(),
        _repo.getListTotals(),
        _repo.getLibraryTotals(),
      ]);
      final lists = results[0] as List<BookmarkList>;
      final totals = results[1] as Map<String, int>;
      final library = results[2] as LibraryTotals;
      if (!_current(generation)) return;

      final previous = state.counts;
      ItemCount withOld(String key, int total) =>
          ItemCount(total: total, unarchived: previous[key]?.unarchived);

      final counts = <String, ItemCount>{
        // Tags keep their numbers; loadTags below refreshes them.
        for (final MapEntry(:key, :value) in previous.entries)
          if (key.startsWith(TagScope.prefix)) key: value,
        AllScope.keyValue: ItemCount(
          total: library.bookmarks,
          unarchived: library.bookmarks - library.archived,
        ),
        FavouritesScope.keyValue:
            withOld(FavouritesScope.keyValue, library.favourites),
        ArchivedScope.keyValue:
            ItemCount(total: library.archived, unarchived: 0),
        for (final list in lists)
          ListScope.prefix + list.id:
              withOld(ListScope.prefix + list.id, totals[list.id] ?? 0),
      };

      state = state.copyWith(
        status: ListsStatus.ready,
        lists: buildTree(lists),
        counts: counts,
        counting: true,
        error: () => null,
      );
      unawaited(loadTags());
      await _countUnarchived(generation, [
        const FavouritesScope(),
        for (final list in lists)
          ListScope(id: list.id, name: list.name, icon: list.icon),
      ]);
    } on Failure catch (f) {
      _fail(generation, f);
    }
  }

  /// [listsSpinner]: these are the lists' counts, which the LISTS header
  /// shows a spinner for until done.
  Future<void> _countUnarchived(
    int generation,
    List<BookmarkScope> scopes, {
    bool listsSpinner = true,
  }) async {
    final queue = [...scopes];
    Future<void> worker() async {
      while (queue.isNotEmpty && _current(generation)) {
        final scope = queue.removeAt(0);
        final total = state.counts[scope.key]?.total ?? 0;
        try {
          final unarchived =
              total == 0 ? 0 : await _repo.countUnarchived(scope);
          if (!_current(generation)) return;
          state = state.copyWith(
            counts: {
              ...state.counts,
              scope.key: ItemCount(total: total, unarchived: unarchived),
            },
          );
        } on Failure {
          // Keep the last known number; the next refresh tries again.
        }
      }
    }

    await Future.wait(List.generate(_parallelCounts, (_) => worker()));
    if (!_current(generation)) return;
    if (listsSpinner) state = state.copyWith(counting: false);
    await ref
        .read(homePreferencesProvider)
        .setCachedCounts(ref.read(accountKeyProvider), state.counts);
  }

  bool _current(int generation) => ref.mounted && generation == _generation;

  void _fail(int generation, Failure failure) {
    if (!_current(generation)) return;
    state = state.copyWith(
      status: state.lists.isEmpty ? ListsStatus.error : state.status,
      counting: false,
      error: () => failure.message,
    );
  }

  /// Roots sorted by name, each followed by its children. Lists whose parent
  /// isn't visible (e.g. shared from someone else) become roots.
  static List<ListEntry> buildTree(List<BookmarkList> lists) {
    final ids = {for (final l in lists) l.id};
    final children = <String?, List<BookmarkList>>{};
    for (final l in lists) {
      final parent = ids.contains(l.parentId) ? l.parentId : null;
      children.putIfAbsent(parent, () => []).add(l);
    }
    for (final group in children.values) {
      group.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }

    final out = <ListEntry>[];
    final visited = <String>{};
    void visit(String? parentId, int depth) {
      for (final l in children[parentId] ?? const <BookmarkList>[]) {
        if (!visited.add(l.id)) continue; // guards against parent cycles
        out.add(ListEntry(list: l, depth: depth));
        visit(l.id, depth + 1);
      }
    }

    visit(null, 0);
    // Lists caught in a parent cycle never hang off a root; show them anyway.
    for (final l in lists) {
      if (visited.add(l.id)) {
        out.add(ListEntry(list: l, depth: 0));
        visit(l.id, 1);
      }
    }
    return out;
  }
}

final listsNavViewModelProvider =
    NotifierProvider.autoDispose<ListsNavViewModel, ListsNavState>(
  ListsNavViewModel.new,
);
