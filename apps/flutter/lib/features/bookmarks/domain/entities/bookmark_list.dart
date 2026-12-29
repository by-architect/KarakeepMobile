enum ListKind { manual, smart }

enum ListRole { owner, editor, viewer }

/// A Karakeep list. Smart lists are saved searches.
class BookmarkList {
  const BookmarkList({
    required this.id,
    required this.name,
    required this.icon,
    this.parentId,
    this.kind = ListKind.manual,
    this.query,
    this.description,
    this.role = ListRole.owner,
  });

  final String id;
  final String name;

  /// An emoji.
  final String icon;
  final String? parentId;
  final ListKind kind;
  final String? query;
  final String? description;
  final ListRole role;

  bool get canManage => role == ListRole.owner;
  bool get canAddBookmarks =>
      kind == ListKind.manual && role != ListRole.viewer;

  BookmarkList withParent(String? parentId) => BookmarkList(
    id: id,
    name: name,
    icon: icon,
    parentId: parentId,
    kind: kind,
    query: query,
    description: description,
    role: role,
  );
}

/// `unarchived / total`, as shown in the list picker. [unarchived] is null
/// while it's still being counted.
class ItemCount {
  const ItemCount({required this.total, this.unarchived});

  final int total;
  final int? unarchived;
}

/// A tag with how many bookmarks carry it (archived included).
class TagSummary {
  const TagSummary({required this.id, required this.name, required this.count});

  final String id;
  final String name;
  final int count;
}
