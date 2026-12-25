import 'dart:convert';

import 'entities/bookmark.dart';

/// Keep the address verbatim, including the query and fragment. Tag IDs
/// are stable across renames. Encoding the sorted set avoids delimiter clashes.
typedef LinkKey = ({String url, String tags});

LinkKey linkKey(String url, Iterable<BookmarkTag> tags) {
  final ids = tags.map((tag) => tag.id).toSet().toList()..sort();
  return (url: url, tags: jsonEncode(ids));
}

LinkKey? bookmarkLinkKey(Bookmark bookmark) => switch (bookmark.content) {
  LinkContent(:final url) => linkKey(url, bookmark.tags),
  _ => null, // Notes and uploads may have a source URL.
};

/// The first copy in the current sort order wins.
List<Bookmark> uniqueLinks(
  Iterable<Bookmark> bookmarks, {
  Iterable<Bookmark> previous = const [],
}) {
  final seen = previous.map(bookmarkLinkKey).nonNulls.toSet();
  return bookmarks.where((bookmark) {
    final key = bookmarkLinkKey(bookmark);
    return key == null || seen.add(key);
  }).toList();
}
