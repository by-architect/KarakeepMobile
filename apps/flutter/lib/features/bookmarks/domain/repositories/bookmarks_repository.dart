import '../entities/bookmark.dart';
import '../entities/bookmark_list.dart';
import '../entities/bookmark_scope.dart';
import '../entities/sort_order.dart';

class BookmarkPage {
  const BookmarkPage({required this.bookmarks, this.nextCursor});

  final List<Bookmark> bookmarks;

  /// Opaque; null on the last page.
  final String? nextCursor;
}

/// Account-wide totals.
class LibraryTotals {
  const LibraryTotals({
    required this.bookmarks,
    required this.favourites,
    required this.archived,
  });

  final int bookmarks;
  final int favourites;
  final int archived;
}

/// Every method throws a `Failure` (core/error) on error.
abstract interface class BookmarksRepository {
  /// One page of [scope] in [order]. With [includeArchived] false, archived
  /// items are left out (ignored for [ArchivedScope]).
  Future<BookmarkPage> getBookmarks(
    BookmarkScope scope, {
    required bool includeArchived,
    SortOrder order = SortOrder.newestFirst,
    String? cursor,
  });

  /// Every item of [scope], newest first, for sorting on the phone by
  /// something the server can't sort by. Stops at a few thousand.
  Future<List<Bookmark>> getAllBookmarks(
    BookmarkScope scope, {
    required bool includeArchived,
  });

  /// Karakeep query-language search (docs/research §6), best match first.
  Future<BookmarkPage> search(String query, {String? cursor});

  Future<List<BookmarkList>> getLists();

  /// Tags by usage, most used first.
  Future<List<TagSummary>> getTags();

  /// A smart list needs a [query] (search syntax); a manual one ignores it.
  Future<BookmarkList> createList({
    required String name,
    required String icon,
    required ListKind kind,
    String? query,
    String? parentId,
    String? description,
  });

  /// Update the list in place. A null parent moves it to the top level.
  Future<BookmarkList> editList(BookmarkList list);

  Future<TagSummary> createTag(String name);

  /// Subscribe on the server and return the feed ID. [importTags] uses the
  /// categories supplied by each article's publisher.
  Future<String> createRssFeed({
    required String name,
    required String url,
    required bool importTags,
  });

  /// Queue an import. The server finishes it in the background.
  Future<void> fetchRssFeed(String id);

  /// Its bookmarks stay; lists inside it move up to the top level.
  Future<void> deleteList(String id);

  /// Takes the tag off every bookmark that has it; the bookmarks stay.
  Future<void> deleteTag(String id);

  /// Total items per list id (archived included).
  Future<Map<String, int>> getListTotals();

  Future<LibraryTotals> getLibraryTotals();

  /// Fresh copy with tags, e.g. after tags changed.
  Future<Bookmark> getBookmark(String id);

  /// Karakeep's cleaned-up article HTML for reader view, or null when the
  /// page wasn't crawled or had no readable content.
  Future<String?> getReaderHtml(String id);

  /// Save a web page. Saving one that's already there returns that one.
  Future<Bookmark> createLink(String url);

  /// The exact link Karakeep would re-save, with its current tags.
  Future<Bookmark?> findLink(String url);

  /// Save a note.
  Future<Bookmark> createNote(String text);

  /// Upload an image or PDF from the phone.
  Future<Bookmark> createAsset(String path, String fileName, AssetKind kind);

  /// Only supplied fields are changed. An empty title clears the override.
  Future<Bookmark> editBookmark(
    String id, {
    String? title,
    String? note,
    String? url,
    String? text,
  });

  Future<void> setFavourited(String id, bool value);
  Future<void> setArchived(String id, bool value);
  Future<void> deleteBookmark(String id);

  /// Ids of the lists [bookmarkId] is in.
  Future<Set<String>> listIdsOf(String bookmarkId);
  Future<void> addToList(String listId, String bookmarkId);
  Future<void> removeFromList(String listId, String bookmarkId);

  /// Attaches a tag by name, creating it if needed.
  Future<void> attachTag(String bookmarkId, String tagName);
  Future<void> detachTag(String bookmarkId, String tagId);

  /// A short-lived URL for a server file that needs no headers, so a browser
  /// or PDF app can open it.
  Future<String> openableAssetUrl(String assetId);

  /// Unarchived items in [scope]. Karakeep has no endpoint for this, so it
  /// pages through the items — cost grows with the scope's size.
  Future<int> countUnarchived(BookmarkScope scope);
}
