import '../entities/bookmark_list.dart';
import '../entities/bookmark_scope.dart';
import '../entities/sort_order.dart';

/// What the home screen remembers on this device between launches.
/// Reads are synchronous so the first frame already reflects them.
abstract interface class HomePreferencesRepository {
  bool get showArchived;
  Future<void> setShowArchived(bool value);

  /// Feed order; the same for every list and tag.
  FeedSort get sort;
  Future<void> setSort(FeedSort value);

  /// On by default. Affects this list on this device only.
  bool preventDuplicates(String accountKey, String listId);
  Future<void> setPreventDuplicates(
    String accountKey,
    String listId,
    bool value,
  );

  List<GroupScope> groups(String accountKey);
  Future<void> setGroups(String accountKey, List<GroupScope> value);

  Set<String> collapsedLists(String accountKey);
  Future<void> setCollapsedLists(String accountKey, Set<String> value);

  /// Last selected scope for the account, or null.
  BookmarkScope? lastScope(String accountKey);
  Future<void> setLastScope(String accountKey, BookmarkScope scope);

  /// Last known counts per scope key, shown instantly while fresh counts load.
  Map<String, ItemCount> cachedCounts(String accountKey);
  Future<void> setCachedCounts(String accountKey, Map<String, ItemCount> counts);
}
