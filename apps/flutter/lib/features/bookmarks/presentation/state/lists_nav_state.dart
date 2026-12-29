import '../../domain/entities/bookmark_list.dart';
import '../../domain/entities/bookmark_scope.dart';

/// A list placed in the tree: children follow their parent, indented.
class ListEntry {
  const ListEntry({
    required this.list,
    required this.depth,
    this.hasChildren = false,
  });

  final BookmarkList list;
  final int depth;
  final bool hasChildren;

  // Leave room for names, actions and counts even on a narrow phone.
  double get indent => depth.clamp(0, 3) * 12.0;
  String get level => depth > 3 ? '↳ ${depth + 1}  ' : '';
}

enum ListsStatus { loading, ready, error }

class ListsNavState {
  const ListsNavState({
    this.status = ListsStatus.loading,
    this.groups = const [],
    this.lists = const [],
    this.collapsed = const {},
    this.tags = const [],
    this.tagsLoaded = false,
    this.tagsError,
    this.showAllTags = false,
    this.counts = const {},
    this.counting = false,
    this.error,
  });

  final ListsStatus status;
  final List<GroupScope> groups;
  final List<ListEntry> lists;
  final Set<String> collapsed;

  /// Collapse only affects the drawer. Pickers can still reach every list.
  Iterable<ListEntry> get visibleLists sync* {
    int? hiddenBelow;
    for (final entry in lists) {
      if (hiddenBelow != null && entry.depth > hiddenBelow) continue;
      yield entry;
      hiddenBelow = collapsed.contains(entry.list.id) ? entry.depth : null;
    }
  }

  /// Follow the real parent links even if an incomplete or cyclic tree was
  /// flattened for display. Nothing in the moving branch can be its parent.
  List<ListEntry> possibleParents(String? movingId) {
    final excluded = <String>{};
    if (movingId != null) {
      final children = <String?, List<String>>{};
      for (final entry in lists) {
        (children[entry.list.parentId] ??= []).add(entry.list.id);
      }
      final stack = [movingId];
      while (stack.isNotEmpty) {
        final id = stack.removeLast();
        if (excluded.add(id)) stack.addAll(children[id] ?? const []);
      }
    }
    return [
      for (final entry in lists)
        if (entry.list.canManage && !excluded.contains(entry.list.id)) entry,
    ];
  }

  /// From the immediate parent to the root. Stop at a missing or repeated ID.
  Iterable<BookmarkList> ancestorsOf(String id) sync* {
    final byId = {for (final e in lists) e.list.id: e.list};
    final seen = {id};
    var parent = byId[byId[id]?.parentId];
    while (parent != null && seen.add(parent.id)) {
      yield parent;
      parent = byId[parent.parentId];
    }
  }

  /// Most used first.
  final List<TagSummary> tags;
  final bool tagsLoaded;

  /// Tags load on their own; a failure here doesn't hide the lists.
  final String? tagsError;

  /// The drawer shows the top tags until the user expands them.
  final bool showAllTags;

  /// By scope key (`all`, `favourites`, `archived`, `list:<id>`).
  final Map<String, ItemCount> counts;

  /// Unarchived counts are still being computed.
  final bool counting;
  final String? error;

  ListsNavState copyWith({
    ListsStatus? status,
    List<GroupScope>? groups,
    List<ListEntry>? lists,
    Set<String>? collapsed,
    List<TagSummary>? tags,
    bool? tagsLoaded,
    String? Function()? tagsError,
    bool? showAllTags,
    Map<String, ItemCount>? counts,
    bool? counting,
    String? Function()? error,
  }) {
    return ListsNavState(
      status: status ?? this.status,
      groups: groups ?? this.groups,
      lists: lists ?? this.lists,
      collapsed: collapsed ?? this.collapsed,
      tags: tags ?? this.tags,
      tagsLoaded: tagsLoaded ?? this.tagsLoaded,
      tagsError: tagsError != null ? tagsError() : this.tagsError,
      showAllTags: showAllTags ?? this.showAllTags,
      counts: counts ?? this.counts,
      counting: counting ?? this.counting,
      error: error != null ? error() : this.error,
    );
  }
}
