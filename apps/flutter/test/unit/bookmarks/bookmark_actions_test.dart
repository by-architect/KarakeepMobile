import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/core/error/failure.dart';
import 'package:linkstow/features/bookmarks/bookmarks_providers.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_scope.dart';
import 'package:linkstow/features/bookmarks/presentation/bookmark_actions.dart';
import 'package:linkstow/features/bookmarks/presentation/viewmodels/home_feed_view_model.dart';

import 'fakes.dart';

void main() {
  const account = 'acc';
  late FakeBookmarksRepository repo;
  late InMemoryHomePreferences prefs;
  late ProviderContainer container;

  HomeFeedViewModel home() => container.read(homeFeedViewModelProvider.notifier);
  List<String> ids() =>
      container.read(homeFeedViewModelProvider).bookmarks.map((b) => b.id).toList();
  BookmarkActions actions() => container.read(bookmarkActionsProvider);

  setUp(() async {
    repo = FakeBookmarksRepository(
      pageSize: 20,
      items: {
        'all': [link('a'), link('b'), link('c', favourited: true)],
        'favourites': [link('c', favourited: true)],
        'list:L1': [link('a'), link('b')],
      },
    );
    prefs = InMemoryHomePreferences();
    container = ProviderContainer(
      overrides: [
        bookmarksRepositoryProvider.overrideWithValue(repo),
        homePreferencesProvider.overrideWithValue(prefs),
        accountKeyProvider.overrideWithValue(account),
      ],
    );
    container.listen(homeFeedViewModelProvider, (_, _) {});
    await pumpEventQueue();
  });

  tearDown(() => container.dispose());

  test('archiving with archived hidden drops it; undo puts it back', () async {
    final b = home().items[1];
    await actions().toggleArchive(home(), b);
    expect(ids(), ['a', 'c']);

    await actions().undoArchive(home(), b, 1);
    expect(ids(), ['a', 'b', 'c']);
    expect(repo.items['all']![1].archived, isFalse);
  });

  test('archiving with archived shown keeps it, marked', () async {
    await home().setShowArchived(true);
    await actions().toggleArchive(home(), home().items[0]);
    expect(ids(), ['a', 'b', 'c']);
    expect(home().items[0].archived, isTrue);
  });

  test('a failed change is rolled back', () async {
    repo.failing.add('b');
    await expectLater(
      actions().toggleArchive(home(), home().items[1]),
      throwsA(isA<NetworkFailure>()),
    );
    expect(ids(), ['a', 'b', 'c']);
    await expectLater(
      actions().delete(home(), home().items[1]),
      throwsA(isA<NetworkFailure>()),
    );
    expect(ids(), ['a', 'b', 'c']);
  });

  test('unfavoriting inside Favorites drops it', () async {
    await home().selectScope(const FavouritesScope());
    await actions().toggleFavourite(home(), home().items.single);
    expect(ids(), isEmpty);
  });

  test('removing from the open list drops it', () async {
    await home().selectScope(
      const ListScope(id: 'L1', name: 'Reading', icon: '📚'),
    );
    await actions().setInList(home(), home().items[0], 'L1', member: false);
    expect(ids(), ['b']);
  });

  test('tag changes come back from the server', () async {
    final updated = await actions().attachTag(home(), home().items[0], 'dart');
    expect(updated.tags.single.name, 'dart');
    expect(home().items[0].tags.single.name, 'dart');
  });

  const reading = ListScope(id: 'L1', name: 'Reading', icon: '📚');
  const url = 'https://example.com/a';
  const tag = BookmarkTag(id: 'T', name: 'reading');

  test(
    'adding from the list checks even archived links before saving',
    () async {
      repo.items[reading.key] = [link('copy', url: url, archived: true)];
      await expectLater(
        actions().createLink(url, scope: reading, manualList: true),
        throwsA(isA<DuplicateLinkFailure>()),
      );
      expect(repo.created, isEmpty);
      expect(repo.listMembership, isEmpty);
      expect(repo.items[reading.key]!.single.archived, isTrue);
      expect(repo.deleted, isEmpty);
    },
  );

  test(
    'the list picker checks later pages but allows other tags and lists',
    () async {
      final a = home().items.first;
      repo.items[reading.key] = [
        for (var i = 0; i < 20; i++) link('item$i'),
        link('copy', url: url),
      ];
      await expectLater(
        actions().setInList(home(), a, 'L1', member: true),
        throwsA(isA<DuplicateLinkFailure>()),
      );
      expect(repo.listMembership, isEmpty);
      await actions().setInList(home(), a, 'L2', member: true);
      await actions().setInList(
        home(),
        a.copyWith(tags: [tag]),
        'L1',
        member: true,
      );
      expect(repo.listMembership['a'], {'L1', 'L2'});
    },
  );

  test('adding an existing URL checks the tags Karakeep would keep', () async {
    repo.items['all'] = [
      link('tagged', url: url, tags: [tag]),
    ];
    final added = await actions().createLink(
      url,
      scope: reading,
      manualList: true,
    );
    expect(added.id, 'tagged');
    expect(repo.created, isEmpty);
    expect(repo.listMembership['tagged'], {'L1'});
    await expectLater(
      actions().createLink(url, scope: reading, manualList: true),
      throwsA(isA<DuplicateLinkFailure>()),
    );
  });

  test('turning protection off permits both ways of adding a link', () async {
    await prefs.setPreventDuplicates(account, 'L1', false);
    await actions().createLink(url, scope: reading, manualList: true);
    await actions().setInList(home(), home().items.first, 'L1', member: true);
    expect(repo.created.single.url, url);
    expect(repo.listMembership['a'], {'L1'});
  });
}
