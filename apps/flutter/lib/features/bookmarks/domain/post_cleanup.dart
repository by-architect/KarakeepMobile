import '../../settings/domain/settings_repository.dart';
import 'entities/bookmark.dart';
import 'entities/bookmark_scope.dart';
import 'repositories/bookmarks_repository.dart';
import 'social_post.dart';

/// Every applicable category must be enabled. All and groups are views,
/// never permission to delete an otherwise uncategorized bookmark.
class PostCleanup {
  const PostCleanup(this._repo, this.enabled);

  final BookmarksRepository _repo;
  final Set<AutoRemoveScope> enabled;

  SocialPost? candidate(Bookmark bookmark, BookmarkScope scope) {
    if (enabled.isEmpty ||
        !bookmark.hasCompleteFlags ||
        bookmark.favourited ||
        bookmark.content is! LinkContent ||
        scope is FavouritesScope) {
      return null;
    }
    if ((bookmark.archived || scope is ArchivedScope) &&
        !enabled.contains(AutoRemoveScope.archived)) {
      return null;
    }
    if ((bookmark.tags.isNotEmpty || scope is TagScope) &&
        !enabled.contains(AutoRemoveScope.tags)) {
      return null;
    }
    if (scope is ListScope && !enabled.contains(AutoRemoveScope.lists)) {
      return null;
    }
    if (!bookmark.archived &&
        bookmark.tags.isEmpty &&
        !enabled.contains(AutoRemoveScope.lists)) {
      return null;
    }
    return socialPost(bookmark.url!);
  }

  /// Membership isn't in the feed response. Ask Karakeep before contacting
  /// the site, and again after the undo window in case another device saved it.
  Future<bool> allows(Bookmark bookmark, BookmarkScope scope) async {
    if (candidate(bookmark, scope) == null) return false;
    final lists = await _repo.listIdsOf(bookmark.id);
    return _allowsMembership(bookmark, lists);
  }

  bool _allowsMembership(Bookmark bookmark, Set<String> lists) {
    if (lists.isNotEmpty && !enabled.contains(AutoRemoveScope.lists)) {
      return false;
    }
    return lists.isNotEmpty || bookmark.tags.isNotEmpty || bookmark.archived;
  }

  Future<bool> stillAllows(Bookmark original, BookmarkScope scope) async {
    // Read the favorite flag as close as possible to the final delete.
    final lists = await _repo.listIdsOf(original.id);
    final fresh = await _repo.getBookmark(original.id);
    return fresh.id == original.id &&
        fresh.url == original.url &&
        fresh.createdAt == original.createdAt &&
        candidate(fresh, scope) != null &&
        _allowsMembership(fresh, lists);
  }
}
