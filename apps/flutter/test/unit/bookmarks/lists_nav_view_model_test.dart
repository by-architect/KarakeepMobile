import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/core/error/failure.dart';
import 'package:linkstow/features/bookmarks/bookmarks_providers.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_list.dart';
import 'package:linkstow/features/bookmarks/domain/repositories/bookmarks_repository.dart';
import 'package:linkstow/features/bookmarks/presentation/state/lists_nav_state.dart';
import 'package:linkstow/features/bookmarks/presentation/viewmodels/lists_nav_view_model.dart';

import 'fakes.dart';

class _PartialServer extends FakeBookmarksRepository {
  bool missingCounts = true;

  @override
  Future<Map<String, int>> getListTotals() async {
    if (missingCounts) throw const NetworkFailure();
    return super.getListTotals();
  }

  @override
  Future<LibraryTotals> getLibraryTotals() async {
    if (missingCounts) throw const NetworkFailure();
    return super.getLibraryTotals();
  }
}

void main() {
  const account = 'acc';

  group('buildTree', () {
    List<String> names(List<ListEntry> e) =>
        [for (final x in e) '${'  ' * x.depth}${x.list.name}'];

    test('sorts roots and nests children under parents', () {
      final tree = ListsNavViewModel.buildTree(const [
        BookmarkList(id: '3', name: 'zeta', icon: 'z'),
        BookmarkList(id: '2', name: 'Child', icon: 'c', parentId: '1'),
        BookmarkList(id: '1', name: 'Alpha', icon: 'a'),
        BookmarkList(id: '4', name: 'Orphan', icon: 'o', parentId: 'gone'),
      ]);
      expect(names(tree), ['Alpha', '  Child', 'Orphan', 'zeta']);
    });

    test('keeps lists caught in a parent cycle', () {
      final tree = ListsNavViewModel.buildTree(const [
        BookmarkList(id: '1', name: 'A', icon: 'a', parentId: '2'),
        BookmarkList(id: '2', name: 'B', icon: 'b', parentId: '1'),
      ]);
      expect(tree, hasLength(2));
    });

    test(
      'handles 12,000 levels, collapses subtrees and excludes descendants',
      () {
        final tree = ListsNavViewModel.buildTree([
          for (var i = 11999; i >= 0; i--)
            BookmarkList(
              id: '$i',
              name: 'L$i',
              icon: 'x',
              parentId: i == 0 ? null : '${i - 1}',
            ),
          const BookmarkList(id: 'other', name: 'Other', icon: 'x'),
        ]);
        expect(tree[11999].depth, 11999);
        expect(tree[11999].hasChildren, isFalse);
        expect(tree[11999].indent, lessThan(50));
        final state = ListsNavState(lists: tree, collapsed: const {'1', '900'});
        expect(state.visibleLists.map((e) => e.list.id), ['0', '1', 'other']);
        expect(state.possibleParents('1').map((e) => e.list.id), [
          '0',
          'other',
        ]);
        expect(state.ancestorsOf('11999').length, 11999);
        expect(state.copyWith(collapsed: {'900'}).visibleLists.length, 902);
      },
    );

    test('self-parent, missing ancestors and cycles remain manageable', () {
      final state = ListsNavState(
        lists: ListsNavViewModel.buildTree(const [
          BookmarkList(id: 'a', name: 'A', icon: 'a', parentId: 'b'),
          BookmarkList(id: 'b', name: 'B', icon: 'b', parentId: 'a'),
          BookmarkList(id: 'c', name: 'C', icon: 'c', parentId: 'c'),
          BookmarkList(id: 'd', name: 'D', icon: 'd', parentId: 'missing'),
          BookmarkList(id: 'e', name: 'E', icon: 'e', role: ListRole.viewer),
        ]),
      );
      expect(state.visibleLists, hasLength(5));
      expect(
        state.possibleParents('a').map((e) => e.list.id),
        unorderedEquals(['c', 'd']),
      );
      expect(state.ancestorsOf('a').single.id, 'b');
      expect(state.ancestorsOf('c'), isEmpty);
      expect(state.ancestorsOf('d'), isEmpty);
    });
  });

  test('counts unarchived / total for every row and caches them', () async {
    final repo = FakeBookmarksRepository(
      lists: const [
        BookmarkList(id: 'L1', name: 'Reading', icon: '📚'),
        BookmarkList(id: 'L2', name: 'Empty', icon: '🫙'),
      ],
      items: {
        'all': [
          link('a', favourited: true),
          link('b', favourited: true, archived: true),
          link('c', archived: true),
          link('d'),
        ],
        'favourites': [
          link('a', favourited: true),
          link('b', favourited: true, archived: true),
        ],
        'list:L1': [link('a'), link('c', archived: true), link('d')],
      },
    );
    final prefs = InMemoryHomePreferences();
    final container = ProviderContainer(
      overrides: [
        bookmarksRepositoryProvider.overrideWithValue(repo),
        homePreferencesProvider.overrideWithValue(prefs),
        accountKeyProvider.overrideWithValue(account),
      ],
    );
    addTearDown(container.dispose);
    container.listen(listsNavViewModelProvider, (_, _) {});
    await pumpEventQueue();

    final s = container.read(listsNavViewModelProvider);
    String c(String key) =>
        '${s.counts[key]!.unarchived} / ${s.counts[key]!.total}';

    expect(s.status, ListsStatus.ready);
    expect(s.counting, isFalse);
    expect(c('all'), '2 / 4');
    expect(c('favourites'), '1 / 2');
    expect(s.counts['archived']!.total, 2);
    expect(c('list:L1'), '2 / 3');
    expect(c('list:L2'), '0 / 0');
    // Empty lists aren't fetched just to count zero.
    expect(repo.countCalls, isNot(contains('list:L2')));
    expect(prefs.counts[account]!['list:L1']!.unarchived, 2);
  });

  test('missing counts keep nested lists usable and retry on reopen', () async {
    final repo = _PartialServer()
      ..lists = const [
        BookmarkList(id: '1', name: 'A', icon: 'a'),
        BookmarkList(id: '2', name: 'B', icon: 'b', parentId: '1'),
        BookmarkList(id: '3', name: 'C', icon: 'c', parentId: '2'),
      ];
    repo.items['list:3'] = [link('a'), link('b', archived: true)];
    final prefs = InMemoryHomePreferences();
    prefs.counts[account] = const {
      'list:3': ItemCount(total: 5, unarchived: 4),
    };
    prefs.collapsed[account] = {'2'};
    final container = ProviderContainer(
      overrides: [
        bookmarksRepositoryProvider.overrideWithValue(repo),
        homePreferencesProvider.overrideWithValue(prefs),
        accountKeyProvider.overrideWithValue(account),
      ],
    );
    addTearDown(container.dispose);
    container.listen(listsNavViewModelProvider, (_, _) {});
    await pumpEventQueue();
    final vm = container.read(listsNavViewModelProvider.notifier);
    ListsNavState state() => container.read(listsNavViewModelProvider);
    expect(state().status, ListsStatus.ready);
    expect(state().counting, isFalse);
    expect(state().visibleLists, hasLength(2));
    expect(state().counts['list:1'], isNull);
    expect(state().counts['list:3']?.total, 5);
    await vm.toggleList('2');
    expect(state().visibleLists.last.depth, 2);
    repo.missingCounts = false;
    vm.refreshIfStale();
    await pumpEventQueue();
    expect(state().counts['list:3']?.total, 2);
    expect(state().counts['list:3']?.unarchived, 1);
  });

  group('list and group changes', () {
    late FakeBookmarksRepository repo;
    late ProviderContainer container;

    ListsNavViewModel vm() => container.read(listsNavViewModelProvider.notifier);
    ListsNavState state() => container.read(listsNavViewModelProvider);

    setUp(() async {
      repo = FakeBookmarksRepository(
        lists: const [
          BookmarkList(id: 'L1', name: 'Reading', icon: '📚'),
          BookmarkList(id: 'L2', name: 'Later', icon: '⏰', parentId: 'L1'),
          BookmarkList(id: 'L3', name: 'Zines', icon: '📰'),
        ],
      );
      repo.tags = const [
        TagSummary(id: 'T1', name: 'flutter', count: 3),
        TagSummary(id: 'T2', name: 'rust', count: 1),
      ];
      container = ProviderContainer(
        overrides: [
          bookmarksRepositoryProvider.overrideWithValue(repo),
          homePreferencesProvider.overrideWithValue(InMemoryHomePreferences()),
          accountKeyProvider.overrideWithValue(account),
        ],
      );
      container.listen(listsNavViewModelProvider, (_, _) {});
      await pumpEventQueue();
    });

    tearDown(() => container.dispose());

    test(
      'an added sublist opens hidden ancestors and moves with its branch',
      () async {
        await vm().toggleList('L1');
        await vm().refresh();
        expect(state().visibleLists.map((e) => e.list.id), ['L1', 'L3']);
        final child = await vm().createList(
          name: 'Sublist',
          icon: 's',
          kind: ListKind.smart,
          query: '#flutter',
          parentId: 'L2',
        );
        await vm().saveGroup(name: 'Mine', listIds: {child.id}, tagIds: {});
        expect(state().visibleLists.elementAt(2).depth, 2);
        final leaf = await vm().createList(
          name: 'Leaf',
          icon: 'l',
          kind: ListKind.manual,
          parentId: child.id,
        );
        await vm().editList(
          BookmarkList(
            id: child.id,
            name: 'Saved',
            icon: '📥',
            kind: ListKind.smart,
            query: '#rust',
            parentId: 'L3',
          ),
        );
        await pumpEventQueue();
        expect(state().groups.single.lists, {child.id: 'Saved'});
        expect(state().ancestorsOf(leaf.id).map((l) => l.id), [child.id, 'L3']);
        expect(state().lists.last.depth, 2);
        expect(state().lists.last.list.id, leaf.id);
        await vm().deleteList(repo.lists.firstWhere((l) => l.id == 'L3'));
        await pumpEventQueue();
        expect(state().ancestorsOf(leaf.id).single.query, '#rust');
        expect(state().ancestorsOf(leaf.id).single.parentId, isNull);
      },
    );

    test(
      'invalid moves and rejected writes leave the original tree intact',
      () async {
        final root = repo.lists.first;
        for (final invalid in ['L1', 'L2', 'gone']) {
          await expectLater(
            vm().editList(root.withParent(invalid)),
            throwsA(isA<Failure>()),
          );
        }
        repo.failure = const NetworkFailure();
        await expectLater(
          vm().editList(root.withParent('L3')),
          throwsA(isA<NetworkFailure>()),
        );
        expect(state().lists.first.list, root);
        expect(repo.lists.first, root);
        await vm().refresh();
        expect(state().error, isNotNull);
        expect(state().lists, hasLength(3));
        repo.failure = null;
        await vm().refresh();
        expect(state().error, isNull);
      },
    );

    test(
      'editing a group updates its sources without modifying the library',
      () async {
        final first = await vm().saveGroup(
          name: ' News ',
          listIds: {'L1', 'L2'},
          tagIds: {'T1'},
        );
        expect(first.name, 'News');
        expect(first.lists.keys, ['L1', 'L2']);
        expect(first.tags.keys, ['T1']);
        final changed = await vm().saveGroup(
          id: first.id,
          name: 'Reading',
          listIds: {'L1'},
          tagIds: {'T2'},
        );
        expect(state().groups.single.name, 'Reading');
        expect(changed.key, first.key);
        await vm().deleteTag(state().tags.last);
        expect(state().groups.single.tags, isEmpty);
        expect(state().groups.single.lists.keys, ['L1']);
        await vm().deleteGroup(changed);
        expect(state().groups, isEmpty);
        expect(repo.deletedLists, isEmpty);
        expect(repo.deletedTags, ['T2']);
      },
    );

    test('a list: gone at once, lists inside it move to the top', () async {
      await vm().deleteList(state().lists.first.list);
      expect(repo.deletedLists, ['L1']);
      expect(
        [for (final e in state().lists) '${e.depth} ${e.list.name}'],
        ['0 Later', '0 Zines'],
      );
      await pumpEventQueue(); // the refresh agrees
      expect(state().lists.map((e) => e.list.name), ['Later', 'Zines']);
    });

    test('a tag', () async {
      await vm().deleteTag(state().tags.first);
      expect(repo.deletedTags, ['T1']);
      expect(state().tags.map((t) => t.name), ['rust']);
    });

    test('a new list shows up in the tree', () async {
      final created = vm().createList(
        name: 'Inbox',
        icon: '📥',
        kind: ListKind.manual,
      );
      await created;
      expect(state().lists.map((e) => e.list.name), contains('Inbox'));
    });
  });

  test('tags get unarchived / total too, cached like lists', () async {
    final repo = FakeBookmarksRepository(
      items: {
        'tag:T1': [link('a'), link('b', archived: true)],
      },
    )..tags = const [TagSummary(id: 'T1', name: 'flutter', count: 2)];
    final prefs = InMemoryHomePreferences();
    final container = ProviderContainer(
      overrides: [
        bookmarksRepositoryProvider.overrideWithValue(repo),
        homePreferencesProvider.overrideWithValue(prefs),
        accountKeyProvider.overrideWithValue(account),
      ],
    );
    addTearDown(container.dispose);
    container.listen(listsNavViewModelProvider, (_, _) {});
    await pumpEventQueue();

    final count = container.read(listsNavViewModelProvider).counts['tag:T1']!;
    expect('${count.unarchived} / ${count.total}', '1 / 2');
    expect(prefs.counts[account]!['tag:T1']!.unarchived, 1);
  });

  test('shows cached counts before the server answers', () {
    final prefs = InMemoryHomePreferences()
      ..counts[account] = {'list:L1': const ItemCount(total: 9, unarchived: 4)};
    final container = ProviderContainer(
      overrides: [
        bookmarksRepositoryProvider
            .overrideWithValue(FakeBookmarksRepository()),
        homePreferencesProvider.overrideWithValue(prefs),
        accountKeyProvider.overrideWithValue(account),
      ],
    );
    addTearDown(container.dispose);
    final s = container.read(listsNavViewModelProvider);
    expect(s.counts['list:L1']!.unarchived, 4);
  });
}
