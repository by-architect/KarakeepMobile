import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/core/error/failure.dart';
import 'package:linkstow/features/bookmarks/bookmarks_providers.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_scope.dart';
import 'package:linkstow/features/bookmarks/domain/entities/sort_order.dart';
import 'package:linkstow/features/bookmarks/presentation/bookmark_actions.dart';
import 'package:linkstow/features/bookmarks/presentation/feed_host.dart';
import 'package:linkstow/features/bookmarks/presentation/state/home_feed_state.dart';
import 'package:linkstow/features/bookmarks/presentation/viewmodels/home_feed_view_model.dart';

import 'fakes.dart';

void main() {
  const account = 'https://keep.example.com|u1';
  const reading = ListScope(id: 'L1', name: 'Reading', icon: '📚');

  late FakeBookmarksRepository repo;
  late InMemoryHomePreferences prefs;
  late ProviderContainer container;

  HomeFeedViewModel vm() => container.read(homeFeedViewModelProvider.notifier);
  HomeFeedState state() => container.read(homeFeedViewModelProvider);

  Future<void> start() async {
    container = ProviderContainer(
      overrides: [
        bookmarksRepositoryProvider.overrideWithValue(repo),
        homePreferencesProvider.overrideWithValue(prefs),
        accountKeyProvider.overrideWithValue(account),
      ],
    );
    container.listen(homeFeedViewModelProvider, (_, _) {});
    await pumpEventQueue();
  }

  setUp(() {
    repo = FakeBookmarksRepository(
      items: {
        'all': [link('a'), link('b', archived: true), link('c')],
        reading.key: [link('r1'), link('r2', archived: true)],
      },
    );
    prefs = InMemoryHomePreferences();
  });

  tearDown(() => container.dispose());

  test('starts on All with archived hidden', () async {
    await start();
    expect(state().scope, const AllScope());
    expect(state().status, FeedStatus.ready);
    expect(state().bookmarks.map((b) => b.id), ['a', 'c']);
    expect(repo.calls.single.includeArchived, isFalse);
  });

  test('restores the remembered scope and filter', () async {
    prefs
      ..showArchived = true
      ..scopes[account] = reading;
    await start();
    expect(state().scope, reading);
    expect(state().showArchived, isTrue);
    expect(state().bookmarks.map((b) => b.id), ['r1', 'r2']);
  });

  test('selecting a list shows it and is remembered', () async {
    await start();
    await vm().selectScope(reading);
    expect(state().bookmarks.map((b) => b.id), ['r1']);
    expect(prefs.scopes[account], reading);
  });

  test('toggling show archived reloads and is remembered', () async {
    await start();
    await vm().setShowArchived(true);
    expect(prefs.showArchived, isTrue);
    expect(state().bookmarks.map((b) => b.id), ['a', 'b']);
    expect(state().hasMore, isTrue);
  });

  test('oldest first reloads in that order and is remembered', () async {
    await start();
    await vm().setSort(const FeedSort(reversed: true));
    expect(prefs.sort, const FeedSort(reversed: true));
    expect(repo.calls.last.order, SortOrder.oldestFirst);
    expect(state().bookmarks.map((b) => b.id), ['c', 'a']);

    // Changing scope keeps the order.
    await vm().selectScope(reading);
    expect(repo.calls.last.order, SortOrder.oldestFirst);
    expect(state().sort, const FeedSort(reversed: true));
  });

  test('title sorts the whole feed here, A to Z or reversed', () async {
    repo.items['all'] = [
      link('1', title: 'banana'),
      link('2', title: 'Apple'),
      link('3', title: 'cherry'),
    ];
    await start();
    await vm().setSort(const FeedSort(field: SortField.title));
    expect(repo.allCalls, ['all']);
    expect(state().bookmarks.map((b) => b.id), ['2', '1', '3']);
    expect(state().hasMore, isFalse);

    await vm().setSort(const FeedSort(field: SortField.title, reversed: true));
    expect(state().bookmarks.map((b) => b.id), ['3', '1', '2']);
  });

  test('starts in the remembered order', () async {
    prefs.sort = const FeedSort(reversed: true);
    await start();
    expect(state().sort, const FeedSort(reversed: true));
    expect(repo.calls.single.order, SortOrder.oldestFirst);
  });

  test('a refresh during a delete’s Undo leaves that item out', () async {
    await start();
    final actions = container.read(bookmarkActionsProvider);
    final BookmarkFeedHost host = vm();
    final a = state().bookmarks.first;
    final index = actions.stageDelete(host, a);

    await vm().refresh(); // the server still has it
    expect(state().bookmarks.map((b) => b.id), ['c']);

    actions.undoDelete(host, a, index);
    await vm().refresh();
    expect(state().bookmarks.map((b) => b.id), ['a', 'c']);
  });

  test('a deleted tag comes off the loaded cards', () async {
    repo.items['all'] = [
      link('a').copyWith(tags: const [BookmarkTag(id: 'T1', name: 'x')]),
    ];
    await start();
    vm().forgetTag('T1');
    expect(state().bookmarks.single.tags, isEmpty);
  });

  test('loads more pages', () async {
    await start();
    await vm().setShowArchived(true);
    await vm().loadMore();
    expect(state().bookmarks.map((b) => b.id), ['a', 'b', 'c']);
    expect(state().hasMore, isFalse);
  });

  test('a page of repeats does not strand the next unique link', () async {
    final copies = [
      for (var i = 0; i < 4; i++) link('$i', url: 'https://same.org'),
      link('last'),
    ];
    repo.items[reading.key] = copies;
    repo.items['all'] = copies;
    await start();
    expect(state().bookmarks, hasLength(2)); // All keeps both.
    await vm().selectScope(reading);
    expect(state().bookmarks.single.id, '0');
    await vm().loadMore();
    expect(state().bookmarks.map((b) => b.id), ['0', 'last']);
    expect(state().hasMore, isFalse);
    await vm().setSort(const FeedSort(field: SortField.title, reversed: true));
    expect(state().bookmarks.map((b) => b.id), ['last', '3']);
    await vm().setPreventDuplicates(false);
    expect(state().bookmarks, hasLength(5));
    await vm().selectScope(
      const ListScope(id: 'other', name: 'Elsewhere', icon: ''),
    );
    expect(state().preventDuplicates, isTrue);
    await vm().selectScope(reading);
    expect(state().preventDuplicates, isFalse);
    expect(state().bookmarks, hasLength(5));
  });

  test('a remembered list that was deleted falls back to All', () async {
    prefs.scopes[account] = reading;
    repo.missing.add(reading.key);
    await start();
    await pumpEventQueue();
    expect(state().scope, const AllScope());
    expect(state().status, FeedStatus.ready);
    expect(prefs.scopes[account], const AllScope());
  });

  test('shows an error and retries', () async {
    repo.failure = const NetworkFailure();
    await start();
    expect(state().status, FeedStatus.error);
    repo.failure = null;
    await vm().retry();
    expect(state().status, FeedStatus.ready);
  });

  test('refresh failure keeps the items on screen', () async {
    await start();
    repo.failure = const NetworkFailure();
    await vm().refresh();
    expect(state().status, FeedStatus.ready);
    expect(state().bookmarks, isNotEmpty);
    expect(state().loadMoreError, isNotNull);
  });
}
