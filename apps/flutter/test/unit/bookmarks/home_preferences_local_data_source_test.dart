import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/features/bookmarks/data/datasources/local/home_preferences_local_data_source.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_list.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_scope.dart';
import 'package:linkstow/features/bookmarks/domain/entities/sort_order.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  /// A fresh instance over the same storage = the app being relaunched.
  Future<HomePreferencesLocalDataSource> launch() async =>
      HomePreferencesLocalDataSource(
        await SharedPreferencesWithCache.create(
          cacheOptions: const SharedPreferencesWithCacheOptions(),
        ),
      );

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('defaults: newest first, archived hidden, no scope, no counts',
      () async {
    final prefs = await launch();
    expect(prefs.sort, const FeedSort());
    expect(prefs.showArchived, isFalse);
    expect(prefs.lastScope('acc'), isNull);
    expect(prefs.cachedCounts('acc'), isEmpty);
  });

  test('survives a relaunch', () async {
    final first = await launch();
    await first.setShowArchived(true);
    await first.setSort(
      const FeedSort(field: SortField.title, reversed: true),
    );
    await first.setLastScope(
      'acc',
      const ListScope(id: 'L1', name: 'Reading', icon: '📚'),
    );
    await first.setCachedCounts('acc', {
      'list:L1': const ItemCount(total: 9, unarchived: 4),
      'favourites': const ItemCount(total: 3),
    });

    final second = await launch();
    expect(second.showArchived, isTrue);
    expect(
      second.sort,
      const FeedSort(field: SortField.title, reversed: true),
    );
    final scope = second.lastScope('acc')! as ListScope;
    expect(scope.id, 'L1');
    expect(scope.name, 'Reading');
    expect(scope.icon, '📚');
    expect(second.cachedCounts('acc')['list:L1']!.unarchived, 4);
    expect(second.cachedCounts('acc')['favourites']!.unarchived, isNull);
  });

  test('scope is per account', () async {
    final prefs = await launch();
    await prefs.setLastScope('a', const FavouritesScope());
    expect(prefs.lastScope('a'), const FavouritesScope());
    expect(prefs.lastScope('b'), isNull);
  });

  test(
    'keeps old groups and restores only this account’s collapsed branches',
    () async {
      final storage = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      await storage.setString(
        'home.categories.a',
        '[{"id":"one","name":"First","lists":{"42":"Books"},"tags":{}}]',
      );
      await storage.setString('home.scope.a', '{"key":"category:one"}');
      final prefs = await launch();
      expect((prefs.lastScope('a') as GroupScope).lists, {'42': 'Books'});
      await prefs.setCollapsedLists('a', {'42', 'child'});
      final again = await launch();
      expect(again.collapsedLists('a'), {'42', 'child'});
      expect(again.collapsedLists('b'), isEmpty);
    },
  );

  test(
    'list protection is on by default and remembers only this account and list',
    () async {
      final first = await launch();
      expect(first.preventDuplicates('a', 'L1'), isTrue);
      await first.setPreventDuplicates('a', 'L1', false);
      final second = await launch();
      expect(second.preventDuplicates('a', 'L1'), isFalse);
      expect(second.preventDuplicates('a', 'L2'), isTrue);
      expect(second.preventDuplicates('b', 'L1'), isTrue);
    },
  );

  test(
    'restores the current group by ID and never restores a deleted one',
    () async {
      final first = await launch();
      const group = GroupScope(
        id: 'c',
        name: 'Reading',
        lists: {'1': 'Books'},
        tags: {'1': 'later'},
      );
      await first.setGroups('a', [group]);
      await first.setLastScope('a', group);
      final second = await launch();
      expect(second.groups('b'), isEmpty);
      final restored = second.lastScope('a')! as GroupScope;
      expect(restored.name, 'Reading');
      expect(restored.lists, {'1': 'Books'});
      expect(restored.tags, {'1': 'later'});
      await second.setGroups('a', []);
      expect((await launch()).lastScope('a'), isNull);
    },
  );
}
