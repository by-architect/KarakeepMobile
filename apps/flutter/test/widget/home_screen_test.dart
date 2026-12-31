import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/app.dart';
import 'package:linkstow/core/error/failure.dart';
import 'package:linkstow/features/auth/auth_providers.dart';
import 'package:linkstow/features/auth/domain/entities/server_connection.dart';
import 'package:linkstow/features/auth/domain/entities/session.dart';
import 'package:linkstow/features/bookmarks/bookmarks_providers.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_list.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_scope.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark.dart';
import 'package:linkstow/features/bookmarks/domain/entities/sort_order.dart';
import 'package:linkstow/features/bookmarks/domain/social_post.dart';
import 'package:linkstow/features/bookmarks/presentation/widgets/add_bookmark.dart';
import 'package:linkstow/features/bookmarks/presentation/widgets/incoming_bookmarks.dart';
import 'package:linkstow/features/settings/domain/settings_repository.dart';
import 'package:material_ui/material_ui.dart';

import '../unit/auth/fake_auth_repository.dart';
import '../unit/bookmarks/fakes.dart';
import '../unit/settings/fakes.dart';

void main() {
  late FakeBookmarksRepository bookmarks;
  late InMemoryHomePreferences prefs;
  late InMemorySettings settings;
  late FakeCacheCleaner cleaner;

  Future<void> pumpSignedIn(
    WidgetTester tester, {
    Size size = const Size(1179, 2556),
    double pixelRatio = 3,
    Future<bool> Function(SocialPost)? checkPost,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = pixelRatio;
    addTearDown(tester.view.reset);
    final auth = FakeAuthRepository()
      ..stored = const Session(
        server: ServerConnection(baseUrl: 'https://keep.example.com'),
        apiKey: 'ak2_x',
        user: AuthUser(id: 'u1', name: 'Ada'),
      );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          bookmarksRepositoryProvider.overrideWithValue(bookmarks),
          if (checkPost != null)
            postRemovalCheckProvider.overrideWithValue(checkPost),
          homePreferencesProvider.overrideWithValue(prefs),
          ...settingsOverrides(settings: settings, cleaner: cleaner),
          imagePickProvider.overrideWithValue(
            () async => (path: '/tmp/cat.jpg', name: 'cat.jpg'),
          ),
        ],
        child: const App(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Lists'));
    await tester.pumpAndSettle();
  }

  Finder menuItem(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<CheckedPopupMenuItem<Object?>>(),
  );

  setUp(() {
    bookmarks = FakeBookmarksRepository(
      pageSize: 20,
      lists: const [
        BookmarkList(id: 'L1', name: 'Reading', icon: '📚'),
        BookmarkList(id: 'L2', name: 'Recipes', icon: '🍝', parentId: 'L1'),
      ],
      items: {
        'all': [
          link('a', favourited: true),
          link('b', archived: true),
          link('c'),
        ],
        'favourites': [link('a', favourited: true)],
        'list:L1': [link('r1'), link('r2', archived: true)],
        'list:L2': [link('p1')],
      },
    );
    bookmarks.tags = const [
      TagSummary(id: 'T1', name: 'flutter', count: 7),
      TagSummary(id: 'T2', name: 'rust', count: 2),
    ];
    bookmarks.items['tag:T1'] = [link('t1'), link('t2', archived: true)];
    prefs = InMemoryHomePreferences();
    settings = InMemorySettings();
    cleaner = FakeCacheCleaner();
  });

  Future<void> selectTwo(WidgetTester tester) async {
    await tester.longPress(find.text('Article a'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.text('Article c'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.byKey(const ValueKey('swipe-a')), findsNothing);
  }

  testWidgets('bulk archive has one Undo and keeps already archived items', (
    tester,
  ) async {
    prefs.showArchived = true;
    await pumpSignedIn(tester);
    await tester.longPress(find.text('Article a'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Select all loaded'));
    await tester.pumpAndSettle();
    expect(find.text('3 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Archive'));
    await tester.pumpAndSettle();
    expect(bookmarks.items['all']!.every((b) => b.archived), isTrue);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(bookmarks.items['all']!.map((b) => b.archived), [
      false,
      true,
      false,
    ]);
  });

  testWidgets('search updates matching home cards and Undo works after Back', (
    tester,
  ) async {
    bookmarks.searchResults['articles -is:archived'] = [
      link('c'),
      link('a', favourited: true),
    ];
    await pumpSignedIn(tester);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'articles');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await selectTwo(tester);
    await tester.tap(find.byTooltip('Archive'));
    await tester.pumpAndSettle();
    expect(find.text('No matches'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('No bookmarks yet'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Article a')).dy,
      lessThan(tester.getTopLeft(find.text('Article c')).dy),
    );
    expect(bookmarks.items['all']!.map((b) => b.archived), [
      false,
      true,
      false,
    ]);
  });

  testWidgets('bulk favorite and Undo preserve previously starred bookmarks', (
    tester,
  ) async {
    await pumpSignedIn(tester);
    await selectTwo(tester);
    await tester.tap(find.byTooltip('Favorite'));
    await tester.pumpAndSettle();
    expect(bookmarks.items['all']!.last.favourited, isTrue);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(bookmarks.items['all']!.map((b) => b.favourited), [
      true,
      false,
      false,
    ]);
  });

  testWidgets('bulk delete confirms once and undo restores the same order', (
    tester,
  ) async {
    await pumpSignedIn(tester);
    await selectTwo(tester);
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 2 bookmarks?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('No bookmarks yet'), findsOneWidget);
    expect(bookmarks.deleted, isEmpty);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Article a')).dy,
      lessThan(tester.getTopLeft(find.text('Article c')).dy),
    );
    expect(bookmarks.deleted, isEmpty);
    await selectTwo(tester);
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(bookmarks.deleted, ['a', 'c']);
  });

  testWidgets('bulk changes leave failed rows selected for retry', (
    tester,
  ) async {
    bookmarks.failing.add('c');
    await pumpSignedIn(tester);
    await selectTwo(tester);
    await tester.tap(find.byTooltip('Archive'));
    await tester.pumpAndSettle();
    expect(find.text('Article a'), findsNothing);
    expect(find.text('Article c'), findsOneWidget);
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.textContaining('1 failed'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Search'), findsOneWidget);
  });

  testWidgets('add a selection to a manual list and tag both bookmarks', (
    tester,
  ) async {
    await pumpSignedIn(tester);
    await selectTwo(tester);
    await tester.tap(find.byTooltip('Add to list'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('📚  Reading'));
    await tester.pumpAndSettle();
    expect(bookmarks.listMembership, {
      'a': {'L1'},
      'c': {'L1'},
    });
    await selectTwo(tester);
    await tester.tap(find.byTooltip('Add tag'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '#weekend');
    await tester.tap(find.widgetWithText(TextButton, 'Add'));
    await tester.pumpAndSettle();
    expect(find.text('#weekend'), findsNWidgets(2));
  });

  testWidgets('edit bookmark validates the URL and updates the card', (
    tester,
  ) async {
    await pumpSignedIn(tester);
    await tester.longPress(find.text('Article a'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit bookmark'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'New headline',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Web address'),
      'wrong',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a complete web address.'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Web address'),
      'https://example.org/new',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Note'),
      'Read later',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('New headline'), findsOneWidget);
    expect(bookmarks.items['all']!.first.note, 'Read later');
    expect(bookmarks.items['all']!.first.favourited, isTrue);
    expect(bookmarks.items['all']!.first.url, 'https://example.org/new');
  });

  test('shared captions extract links and ignore repeated ones', () {
    expect(
      sharedLinks(
        'See (https://example.org/a), https://example.org/a and https://b.example/x?y=2.',
      ),
      ['https://example.org/a', 'https://b.example/x?y=2'],
    );
    expect(sharedLinks('a note without links'), isEmpty);
    expect(sharedLinks('content://files/x'), isEmpty);
  });

  testWidgets(
    'a share waits for confirmation and can save a note instead of its link',
    (tester) async {
      await pumpSignedIn(tester);
      const text = 'A note with https://example.org/page';
      void review() => showDialog<String>(
        context: tester.element(find.text('Article a')),
        builder: (_) => const ShareReview(text: text, files: []),
      );
      review();
      await tester.pumpAndSettle();
      expect(bookmarks.created, isEmpty);
      await tester.tap(find.text('Save entire text as a note'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect((bookmarks.created.single.content as TextContent).text, text);
      review();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(bookmarks.created.last.url, 'https://example.org/page');
    },
  );

  testWidgets('drawer lists scopes with unarchived / total', (tester) async {
    await pumpSignedIn(tester);
    await openDrawer(tester);

    expect(find.text('All bookmarks'), findsWidgets);
    expect(find.text('2 / 3'), findsOneWidget); // all
    expect(find.text('1 / 1'), findsWidgets); // favourites, Recipes
    expect(find.text('Reading'), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget); // Reading
  });

  testWidgets('picking a list shows its unarchived items', (tester) async {
    await pumpSignedIn(tester);
    await openDrawer(tester);
    await tester.tap(find.text('Reading'));
    await tester.pumpAndSettle();

    expect(find.text('Article r1'), findsOneWidget);
    expect(find.text('Article r2'), findsNothing);
    expect(prefs.scopes.values.single, isA<ListScope>());
  });

  testWidgets(
    'add, collapse, edit and move a nested list without changing its ID',
    (tester) async {
      await pumpSignedIn(tester, size: const Size(720, 1604), pixelRatio: 2);
      await openDrawer(tester);
      await tester.tap(find.byTooltip('Collapse Reading'));
      await tester.pumpAndSettle();
      expect(find.text('Recipes'), findsNothing);
      await tester.tap(find.byTooltip('Manage Reading'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add sublist'));
      await tester.pumpAndSettle();
      expect(find.text('New sublist'), findsOneWidget);
      expect(find.text('📚 Reading'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Plans');
      await tester.tap(find.text('Create list'));
      await tester.pumpAndSettle();
      final child = bookmarks.lists.last;
      expect(child.parentId, 'L1');
      expect(find.text('Recipes'), findsOneWidget);
      await tester.tap(find.text('Plans'));
      await tester.pumpAndSettle();
      expect(find.text('This list is empty'), findsOneWidget);
      await openDrawer(tester);
      await tester.tap(find.byTooltip('Manage Plans'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit list'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Travel');
      await tester.tap(find.text('📚 Reading'));
      await tester.pumpAndSettle();
      expect(find.text('📋 Plans'), findsNothing);
      await tester.tap(find.text('Top level').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      final edited = bookmarks.lists.firstWhere((l) => l.id == child.id);
      expect(edited.name, 'Travel');
      expect(edited.parentId, isNull);
      expect((prefs.scopes.values.single as ListScope).name, 'Travel');
      await tester.tap(find.byTooltip('Collapse Reading'));
      await tester.pumpAndSettle();
      expect(find.text('Recipes'), findsNothing);
      expect(find.text('Travel'), findsWidgets);
    },
  );

  testWidgets('very deep lists keep names, counts, and actions reachable', (
    tester,
  ) async {
    bookmarks.lists = [
      for (var i = 0; i < 60; i++)
        BookmarkList(
          id: 'D$i',
          name: 'Folder $i',
          icon: '📁',
          parentId: i == 0 ? null : 'D${i - 1}',
          kind: i == 59 ? ListKind.smart : ListKind.manual,
          query: i == 59 ? '#flutter' : null,
        ),
    ];
    bookmarks.items['list:D59'] = [link('deep'), link('read', archived: true)];
    await pumpSignedIn(tester, size: const Size(640, 1390), pixelRatio: 2);
    await openDrawer(tester);
    final scrollable = find
        .descendant(of: find.byType(Drawer), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
      find.text('Folder 59'),
      280,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('Level 60'), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Manage Folder 59'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit list'));
    await tester.pumpAndSettle();
    expect(find.text('#flutter'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'e.g. #reading -is:archived'),
      '#rust',
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(bookmarks.lists.last.query, '#rust');
    await tester.tap(find.text('Folder 59'));
    await tester.pumpAndSettle();
    expect(find.text('Article deep'), findsOneWidget);
    expect(find.text('Article read'), findsNothing);
  });

  testWidgets('list filter toggles duplicate protection for just this list', (
    tester,
  ) async {
    const account = 'https://keep.example.com|u1';
    prefs.scopes[account] = const ListScope(
      id: 'L1',
      name: 'Reading',
      icon: '📚',
    );
    bookmarks.items['list:L1'] = [
      link('one'),
      link('copy', url: 'https://example.com/one'),
      link('tagged', url: 'https://example.com/one', tags: const [
        BookmarkTag(id: 'T1', name: 'flutter'),
      ]),
    ];
    await pumpSignedIn(tester, size: const Size(720, 1604), pixelRatio: 2);
    expect(find.text('Article one'), findsOneWidget);
    expect(find.text('Article copy'), findsNothing);
    expect(find.text('Article tagged'), findsOneWidget);
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(menuItem('Prevent duplicate links'));
    await tester.pumpAndSettle();
    expect(find.text('Article copy'), findsOneWidget);
    expect(prefs.preventDuplicates(account, 'L1'), isFalse);
    expect(prefs.preventDuplicates(account, 'L2'), isTrue);
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(menuItem('Prevent duplicate links'));
    await tester.pumpAndSettle();
    expect(find.text('Article copy'), findsNothing);
    expect(find.text('Article tagged'), findsOneWidget);
    expect(prefs.preventDuplicates(account, 'L1'), isTrue);
  });

  testWidgets(
    'a group combines lists and tags once, supports edits and deletes safely',
    (tester) async {
      bookmarks.items['tag:T1'] = [link('r1'), link('t1')];
      await pumpSignedIn(tester, size: const Size(720, 1604), pixelRatio: 2);
      await openDrawer(tester);
      await tester.tap(find.text('Add group'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Weekend');
      await tester.tap(find.text('Create group'));
      await tester.pumpAndSettle();
      expect(find.text('Choose at least one list or tag.'), findsOneWidget);
      await tester.tap(find.text('📚  Reading'));
      await tester.tap(find.text('#flutter'));
      await tester.tap(find.text('Create group'));
      await tester.pumpAndSettle();
      expect(find.text('Weekend'), findsOneWidget);
      expect(find.text('Article r1'), findsOneWidget);
      expect(find.text('Article t1'), findsOneWidget);
      expect(find.text('Article r2'), findsNothing);
      expect(find.text('Article p1'), findsNothing);

      await openDrawer(tester);
      await tester.tap(find.byTooltip('Edit Weekend'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Dev');
      await tester.tap(find.text('📚  Reading'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Dev'), findsOneWidget);
      expect(prefs.savedGroups.values.single.single.lists, isEmpty);

      await openDrawer(tester);
      await tester.tap(find.byTooltip('Edit Dev'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Dev'), findsNothing);
      expect(prefs.scopes.values.single, const AllScope());
      expect(bookmarks.deletedLists, isEmpty);
      expect(bookmarks.deletedTags, isEmpty);
      expect(bookmarks.deleted, isEmpty);
    },
  );

  testWidgets('show archived is a remembered filter', (tester) async {
    await pumpSignedIn(tester);
    expect(find.text('Article b'), findsNothing);

    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(menuItem('Show archived'));
    await tester.pumpAndSettle();

    expect(find.text('Article b'), findsOneWidget);
    expect(prefs.showArchived, isTrue);
  });

  testWidgets('oldest first turns the feed around and is remembered',
      (tester) async {
    await pumpSignedIn(tester);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Article a'), lessThan(top('Article c')));

    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(menuItem('Reverse order'));
    await tester.pumpAndSettle();

    expect(top('Article c'), lessThan(top('Article a')));
    expect(prefs.sort, const FeedSort(reversed: true));
  });

  testWidgets('press and hold a list to delete it; the feed leaves it',
      (tester) async {
    prefs.scopes['https://keep.example.com|u1'] =
        const ListScope(id: 'L1', name: 'Reading', icon: '📚');
    await pumpSignedIn(tester);
    await openDrawer(tester);
    Finder inDrawer(String text) =>
        find.descendant(of: find.byType(Drawer), matching: find.text(text));

    await tester.longPress(inDrawer('Reading'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete list'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 📚 Reading?'), findsOneWidget);
    // Recipes sits inside Reading.
    expect(find.textContaining('lists inside it move to the top'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(bookmarks.deletedLists, ['L1']);
    expect(inDrawer('Reading'), findsNothing);
    expect(inDrawer('Recipes'), findsOneWidget);
    expect(prefs.scopes.values.single, const AllScope());
  });

  testWidgets('press and hold a tag to delete it; cancel keeps it',
      (tester) async {
    await pumpSignedIn(tester);
    await openDrawer(tester);

    await tester.longPress(find.text('rust'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete tag'));
    await tester.pumpAndSettle();
    expect(find.text('Delete #rust?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(bookmarks.deletedTags, isEmpty);

    await tester.longPress(find.text('rust'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete tag'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(bookmarks.deletedTags, ['T2']);
    expect(find.text('rust'), findsNothing);
  });

  group('Add button', () {
    Future<void> add(WidgetTester tester, String option) async {
      // An empty clipboard: the link dialog looks there first.
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': ''} : null,
      );
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
    }

    Future<void> fillFeed(
      WidgetTester tester, {
      String name = 'Tech & Science',
      String url = 'news.example.com/rss',
    }) async {
      await tester.enterText(find.byType(TextField).first, name);
      await tester.enterText(find.byType(TextField).last, url);
      await tester.pumpAndSettle();
    }

    Future<void> subscribe(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Subscribe'));
      await tester.tap(find.text('Subscribe'));
      await tester.pumpAndSettle();
    }

    testWidgets('Add RSS feed offers a working smart list by default', (
      tester,
    ) async {
      await pumpSignedIn(tester);
      await add(tester, 'Add RSS feed');
      await fillFeed(tester);
      await subscribe(tester);
      expect(bookmarks.subscriptions.single, (
        name: 'Tech & Science',
        url: 'https://news.example.com/rss',
        importTags: false,
      ));
      expect(bookmarks.rssFetches, ['rss-1']);
      expect(bookmarks.lists.last.kind, ListKind.smart);
      expect(bookmarks.lastListQuery, 'feed:"Tech & Science"');
      expect(bookmarks.created, isEmpty);
      await tester.tap(find.text('Open list'));
      await tester.pumpAndSettle();
      expect(find.text('Tech & Science'), findsOneWidget);
      expect(prefs.scopes.values.single.key, 'list:${bookmarks.lists.last.id}');
    });

    testWidgets('RSS can import tags without a list in an empty group', (
      tester,
    ) async {
      prefs.scopes['https://keep.example.com|u1'] = const GroupScope(
        id: 'C1',
        name: 'Weekend',
        lists: {},
        tags: {},
      );
      await pumpSignedIn(tester);
      await add(tester, 'Add RSS feed');
      await fillFeed(tester, url: 'https://example.org/feed.atom');
      await tester.tap(find.text('Create a smart list'));
      await tester.tap(find.text('Import categories as tags'));
      await tester.pumpAndSettle();
      await subscribe(tester);
      expect(bookmarks.subscriptions.single.importTags, isTrue);
      expect(bookmarks.lists, hasLength(2));
      expect(bookmarks.listMembership, isEmpty);
      expect(bookmarks.created, isEmpty);
      expect(find.text('Open list'), findsNothing);
      expect(find.textContaining('Feed added.'), findsOneWidget);
    });

    testWidgets('RSS rejects invalid values and cancellation saves nothing', (
      tester,
    ) async {
      await pumpSignedIn(tester, size: const Size(960, 1704));
      await add(tester, 'Add RSS feed');
      await subscribe(tester);
      expect(find.text('Give the feed a name.'), findsOneWidget);
      await fillFeed(tester, url: 'file:///feed.xml');
      await subscribe(tester);
      expect(find.textContaining('valid RSS or Atom'), findsOneWidget);
      await fillFeed(tester, name: 'Tech "Daily"');
      await subscribe(tester);
      expect(find.textContaining('Remove double quotes'), findsOneWidget);
      await fillFeed(tester, name: 'Reading');
      await subscribe(tester);
      expect(find.textContaining('A list already uses'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Close'));
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(bookmarks.subscriptions, isEmpty);
      expect(bookmarks.rssFetches, isEmpty);
      expect(bookmarks.lists, hasLength(2));
    });

    testWidgets('RSS keeps input on error and retries without duplicates', (
      tester,
    ) async {
      await pumpSignedIn(tester);
      await add(tester, 'Add RSS feed');
      await fillFeed(tester);
      bookmarks.failure = const NetworkFailure('Try later');
      await subscribe(tester);
      expect(find.text('Try later'), findsOneWidget);
      expect(find.text('Tech & Science'), findsOneWidget);
      expect(bookmarks.lists, hasLength(2));
      expect(bookmarks.rssFetches, isEmpty);
      bookmarks.failure = null;
      await subscribe(tester);
      expect(bookmarks.subscriptions, hasLength(1));
      expect(bookmarks.lists, hasLength(3));
    });

    testWidgets('RSS reports partial success without offering to resubscribe', (
      tester,
    ) async {
      await pumpSignedIn(tester);
      bookmarks.fetchFailure = const NetworkFailure();
      bookmarks.createListFailure = const ForbiddenFailure();
      await add(tester, 'Add RSS feed');
      await fillFeed(tester);
      await subscribe(tester);
      expect(find.textContaining('Feed added.'), findsOneWidget);
      expect(find.textContaining('next scheduled check'), findsOneWidget);
      expect(find.textContaining('Couldn’t create the smart list'), findsOneWidget);
      expect(find.text('Subscribe'), findsNothing);
      expect(find.text('Open list'), findsNothing);
      expect(bookmarks.subscriptions, hasLength(1));
      expect(bookmarks.rssFetches, ['rss-1']);
    });

    testWidgets('adds a link, filling in https://', (tester) async {
      await pumpSignedIn(tester);
      await add(tester, 'Add link');
      await tester.enterText(find.byType(TextField), 'example.org/read');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final saved = bookmarks.created.single.content as LinkContent;
      expect(saved.url, 'https://example.org/read');
      expect(find.text('https://example.org/read'), findsOneWidget); // feed
      expect(find.text('Saved'), findsOneWidget);
    });

    testWidgets('trying to save a duplicate gives feedback without a write', (
      tester,
    ) async {
      prefs.scopes['https://keep.example.com|u1'] = const ListScope(
        id: 'L1',
        name: 'Reading',
        icon: '📚',
      );
      await pumpSignedIn(tester);
      await add(tester, 'Add link');
      await tester.enterText(find.byType(TextField), 'example.com/r1');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.text('This list already has this link with the same tags.'),
        findsOneWidget,
      );
      expect(bookmarks.created, isEmpty);
      expect(bookmarks.listMembership, isEmpty);
    });

    testWidgets('a group lets you choose one destination for a new bookmark',
        (tester) async {
      prefs.scopes['https://keep.example.com|u1'] = const GroupScope(
        id: 'C1',
        name: 'Weekend',
        lists: {'L1': 'Reading'},
        tags: {'T1': 'flutter'},
      );
      await pumpSignedIn(tester);
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      expect(find.text('#flutter'), findsOneWidget);
      expect(find.text('#rust'), findsNothing);
      expect(find.textContaining('Recipes'), findsNothing);
      await tester.tap(find.text('📚  Reading'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add text'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'One destination');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final note = bookmarks.created.single;
      expect(bookmarks.listMembership[note.id], {'L1'});
      expect(note.tags, isEmpty);
      expect(find.text('One destination'), findsOneWidget);
    });

    testWidgets('a note added inside a list goes into that list',
        (tester) async {
      prefs.scopes['https://keep.example.com|u1'] =
          const ListScope(id: 'L1', name: 'Reading', icon: '📚');
      await pumpSignedIn(tester);
      await add(tester, 'Add text');
      await tester.enterText(find.byType(TextField), 'Buy milk');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final note = bookmarks.created.single;
      expect((note.content as TextContent).text, 'Buy milk');
      expect(bookmarks.listMembership[note.id], {'L1'});
    });

    testWidgets('adds an image from the gallery', (tester) async {
      await pumpSignedIn(tester);
      await add(tester, 'Add image');
      await tester.pumpAndSettle();
      final image = bookmarks.created.single.content as AssetContent;
      expect(image.fileName, 'cat.jpg');
      expect(find.text('Saved'), findsOneWidget);
    });

    testWidgets('a link that isn’t one is refused', (tester) async {
      await pumpSignedIn(tester);
      await add(tester, 'Add link');
      await tester.enterText(find.byType(TextField), 'hello');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('That doesn’t look like a web address.'), findsOneWidget);
      expect(bookmarks.created, isEmpty);
    });
  });

  testWidgets('sort by title, from the Sort menu', (tester) async {
    bookmarks.items['all'] = [
      link('x', title: 'Zebra'),
      link('y', title: 'apple'),
    ];
    await pumpSignedIn(tester);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Zebra'), lessThan(top('apple')));

    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(menuItem('Title'));
    await tester.pumpAndSettle();
    expect(top('apple'), lessThan(top('Zebra')));
    expect(prefs.sort, const FeedSort(field: SortField.title));
  });

  testWidgets('reopening the app restores list and filter', (tester) async {
    prefs
      ..showArchived = true
      ..scopes['https://keep.example.com|u1'] =
          const ListScope(id: 'L1', name: 'Reading', icon: '📚');
    await pumpSignedIn(tester);

    expect(find.text('Reading'), findsOneWidget); // app bar title
    expect(find.text('Article r2'), findsOneWidget); // archived, shown
  });

  testWidgets('tags sit under lists and filter the feed', (tester) async {
    await pumpSignedIn(tester);
    await openDrawer(tester);

    expect(find.text('TAGS'), findsOneWidget);
    expect(find.text('1 / 7'), findsOneWidget); // unarchived / total
    await tester.tap(find.text('flutter'));
    await tester.pumpAndSettle();

    expect(find.text('#flutter'), findsOneWidget); // app bar title
    expect(find.text('Article t1'), findsOneWidget);
    expect(find.text('Article t2'), findsNothing); // archived hidden
  });

  testWidgets('a restored group searches across its lists and tags', (
    tester,
  ) async {
    const account = 'https://keep.example.com|u1';
    const group = GroupScope(
      id: 'C1',
      name: 'Weekend',
      lists: {'L1': 'Reading'},
      tags: {'T1': 'flutter'},
    );
    await prefs.setGroups(account, [group]);
    await prefs.setLastScope(account, group);
    bookmarks.searchResults['article (list:Reading or #flutter) -is:archived'] = [
      link('r1'),
      link('t1'),
    ];
    await pumpSignedIn(tester, size: const Size(720, 1604), pixelRatio: 2);
    expect(find.text('Weekend'), findsOneWidget);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(find.text('In Weekend'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'article');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Article r1'), findsOneWidget);
    expect(find.text('Article t1'), findsOneWidget);
    expect(find.text('Article p1'), findsNothing);
  });

  testWidgets('search starts inside the open list', (tester) async {
    prefs.scopes['https://keep.example.com|u1'] =
        const ListScope(id: 'L1', name: 'Reading', icon: '📚');
    bookmarks.searchResults['dart list:Reading -is:archived'] = [
      link('s1', title: 'Found it'),
      link('copy', title: 'Hidden repeat', url: 'https://example.com/s1'),
    ];
    bookmarks.searchResults['dart -is:archived'] = [
      link('s2', title: 'Found everywhere'),
      link('copy', title: 'Visible repeat', url: 'https://example.com/s2'),
    ];
    await pumpSignedIn(tester);

    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(find.text('In 📚 Reading'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'dart');
    await tester.pump(const Duration(milliseconds: 400)); // debounce
    await tester.pumpAndSettle();
    expect(find.text('Found it'), findsOneWidget);
    expect(find.text('Hidden repeat'), findsNothing);

    // Remove the scope chip: search everywhere.
    await tester.tap(find.byTooltip('Search everywhere'));
    await tester.pumpAndSettle();
    expect(find.text('Found everywhere'), findsOneWidget);
    expect(find.text('Visible repeat'), findsOneWidget);
  });

  group('auto-remove deleted posts', () {
    const account = 'https://keep.example.com|u1';
    const tag = BookmarkTag(id: 'T1', name: 'flutter');
    const address = 'https://www.reddit.com/comments/abc/';
    const checkDelay = Duration(seconds: 1);
    const undoDelay = Duration(seconds: 8);

    setUp(() {
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      bookmarks.items['all'] = [
        link('post', url: address, tags: [tag]),
      ];
      settings.autoRemove[account] = {AutoRemoveScope.tags};
    });

    testWidgets('all three switches are independent and off by default', (
      tester,
    ) async {
      settings.autoRemove.clear();
      var calls = 0;
      await pumpSignedIn(
        tester,
        checkPost: (_) async {
          calls++;
          return true;
        },
      );
      await tester.pump(undoDelay);
      expect(calls, 0);
      await openDrawer(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final label = find.text('AUTO-REMOVE DELETED POSTS');
      await tester.scrollUntilVisible(label, 240);
      await Scrollable.ensureVisible(tester.element(label), alignment: .2);
      await tester.pumpAndSettle();
      for (final title in ['Lists', 'Tags', 'Archived']) {
        final tile = find.widgetWithText(SwitchListTile, title);
        expect(tester.widget<SwitchListTile>(tile).value, isFalse);
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(tile).value, isTrue);
      }
      expect(settings.autoRemove[account], AutoRemoveScope.values.toSet());
      await tester.tap(find.widgetWithText(SwitchListTile, 'Tags'));
      await tester.pumpAndSettle();
      expect(settings.autoRemove[account], {
        AutoRemoveScope.lists,
        AutoRemoveScope.archived,
      });
      await tester.pump(undoDelay);
      expect(calls, 0);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pump(undoDelay);
      expect(calls, 0);
    });

    testWidgets('a confirmed removal deletes everywhere after Undo expires', (
      tester,
    ) async {
      bookmarks.items['tag:T1'] = [...bookmarks.items['all']!];
      await pumpSignedIn(tester, checkPost: (_) async => true);
      await tester.pump(checkDelay);
      expect(find.text('Undo'), findsOneWidget);
      expect(bookmarks.deleted, isEmpty);
      await tester.pump(undoDelay);
      await tester.pumpAndSettle();
      expect(bookmarks.deleted, ['post']);
      expect(bookmarks.items['tag:T1'], isEmpty);
      expect(find.text('No bookmarks yet'), findsOneWidget);
    });

    testWidgets('Undo keeps the bookmark and does not retry it', (
      tester,
    ) async {
      var checks = 0;
      await pumpSignedIn(
        tester,
        checkPost: (_) async {
          checks++;
          return true;
        },
      );
      await tester.pump(checkDelay);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('Article post'), findsOneWidget);
      expect(bookmarks.deleted, isEmpty);
      expect(checks, 1);
    });

    testWidgets('leaving the feed cancels a pending removal', (tester) async {
      await pumpSignedIn(tester, checkPost: (_) async => true);
      await tester.pump(checkDelay);
      expect(find.text('Undo'), findsOneWidget);
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      await tester.pump(undoDelay);
      expect(bookmarks.deleted, isEmpty);
    });

    testWidgets('the drawer cannot cover a running Undo timer', (tester) async {
      await pumpSignedIn(tester, checkPost: (_) async => true);
      await tester.pump(checkDelay);
      expect(find.text('Undo'), findsOneWidget);
      await openDrawer(tester);
      await tester.pump(undoDelay);
      expect(bookmarks.deleted, isEmpty);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('AUTO-REMOVE DELETED POSTS'),
        240,
      );
      final tags = find.widgetWithText(SwitchListTile, 'Tags');
      await Scrollable.ensureVisible(tester.element(tags), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(tags);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pump(undoDelay);
      expect(settings.autoRemove[account], isEmpty);
      expect(bookmarks.deleted, isEmpty);
    });

    testWidgets('backgrounding the app cancels the Undo timer', (tester) async {
      await pumpSignedIn(tester, checkPost: (_) async => true);
      await tester.pump(checkDelay);
      expect(find.text('Undo'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(undoDelay);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
      expect(bookmarks.deleted, isEmpty);
    });

    testWidgets('unknown list membership prevents even the public lookup', (
      tester,
    ) async {
      bookmarks = _UnavailableMembership(items: bookmarks.items);
      var checks = 0;
      await pumpSignedIn(
        tester,
        checkPost: (_) async {
          checks++;
          return true;
        },
      );
      await tester.pump(checkDelay);
      await tester.pump(undoDelay);
      expect(checks, 0);
      expect(bookmarks.deleted, isEmpty);
      expect(find.text('Article post'), findsOneWidget);
    });

    testWidgets('protected and live posts do not block a later removed post', (
      tester,
    ) async {
      bookmarks.items['all'] = [
        link('favorite', url: address, tags: [tag], favourited: true),
        link('listed', url: address, tags: [tag]),
        link('live', url: 'https://www.facebook.com/reel/123', tags: [tag]),
        link('post', url: address, tags: [tag]),
      ];
      bookmarks.listMembership['listed'] = {'L1'};
      final checked = <SocialSite>[];
      await pumpSignedIn(
        tester,
        checkPost: (post) async {
          checked.add(post.site);
          return post.site == SocialSite.reddit;
        },
      );
      await tester.pump(const Duration(seconds: 4));
      expect(checked, [SocialSite.facebook, SocialSite.reddit]);
      expect(find.text('Undo'), findsOneWidget);
      await tester.pump(undoDelay);
      await tester.pumpAndSettle();
      expect(bookmarks.deleted, ['post']);
    });

    testWidgets('a new favorite on the server cancels deletion', (
      tester,
    ) async {
      await pumpSignedIn(tester, checkPost: (_) async => true);
      await tester.pump(checkDelay);
      expect(find.text('Undo'), findsOneWidget);
      await bookmarks.setFavourited('post', true);
      await tester.pump(undoDelay);
      expect(bookmarks.deleted, isEmpty);
    });

    testWidgets('a failed delete restores the card and explains why', (
      tester,
    ) async {
      bookmarks.failing.add('post');
      await pumpSignedIn(tester, checkPost: (_) async => true);
      await tester.pump(checkDelay);
      await tester.pump(undoDelay);
      await tester.pumpAndSettle();
      expect(bookmarks.deleted, isEmpty);
      expect(find.text('Article post'), findsOneWidget);
      expect(find.textContaining('Couldn’t auto-remove'), findsOneWidget);
    });
  });

  testWidgets('settings apply saved rotation and keep auto-archive opt-in', (
    tester,
  ) async {
    final rotations = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        rotations.add(call.arguments);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    settings.orientation = OrientationMode.portrait;
    await pumpSignedIn(tester);
    expect(rotations.single, ['DeviceOrientation.portraitUp']);
    await openDrawer(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final orientation = find.text('Device orientation');
    await tester.scrollUntilVisible(orientation, 240);
    await Scrollable.ensureVisible(tester.element(orientation), alignment: .5);
    await tester.pumpAndSettle();
    expect(settings.autoArchiveReels, isFalse);
    await tester.tap(find.text('Auto-archive seen reels'));
    await tester.pumpAndSettle();
    expect(settings.autoArchiveReels, isTrue);
    expect(rotations, hasLength(1));
    await tester.tap(find.text('Landscape'));
    await tester.pumpAndSettle();
    expect(settings.orientation, OrientationMode.landscape);
    expect(rotations.last, [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);
    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    expect(settings.orientation, OrientationMode.system);
    expect(rotations.last, isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('downloads can ask, reuse a chosen folder, or forget it', (
    tester,
  ) async {
    const channel = MethodChannel('com.byarchitect.linkstow/downloads');
    final messenger = tester.binding.defaultBinaryMessenger;
    Map<String, String>? picked;
    var pickerCount = 0;
    final released = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickFolder') {
        pickerCount++;
        return picked;
      }
      expect(call.method, 'releaseFolder');
      released.add(call.arguments['folder'] as String);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await pumpSignedIn(tester);
    await openDrawer(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final ask = find.text('Ask every time');
    await tester.scrollUntilVisible(ask, 240);
    await Scrollable.ensureVisible(tester.element(ask), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(ask); // Turning off without a folder opens the picker.
    await tester.pumpAndSettle();
    expect(pickerCount, 1);
    expect(settings.downloads.askEveryTime, isTrue); // cancelled

    picked = {'id': 'tree1', 'name': 'Movies/Clips'};
    await tester.tap(find.text('Download folder'));
    await tester.pumpAndSettle();
    expect(find.text('Movies/Clips'), findsOneWidget);
    expect(settings.downloads.destination, 'tree1');
    await tester.tap(ask);
    await tester.pumpAndSettle();
    expect(settings.downloads.destination, isNull);
    expect(settings.downloads.folder?.id, 'tree1');
    await tester.tap(ask);
    await tester.pumpAndSettle();
    expect(settings.downloads.destination, 'tree1');
    expect(pickerCount, 2);

    picked = {'id': 'tree2', 'name': 'Photos'};
    await tester.tap(find.text('Download folder'));
    await tester.pumpAndSettle();
    expect(settings.downloads.destination, 'tree2');
    expect(released, ['tree1']);
    await tester.tap(find.byTooltip('Forget folder'));
    await tester.pumpAndSettle();
    expect(released, ['tree1', 'tree2']);
    expect(settings.downloads.folder, isNull);
    expect(settings.downloads.askEveryTime, isTrue);
  });

  testWidgets(
    'choose a default app for just one website and clear the choice',
    (tester) async {
      await pumpSignedIn(tester);
      await openDrawer(tester);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('App defaults by website'),
        160,
      );
      await tester.tap(find.text('App defaults by website'));
      await tester.pumpAndSettle();
      final instagram = find.widgetWithText(ListTile, 'Instagram');
      await tester.ensureVisible(instagram);
      await tester.pumpAndSettle();
      final menu = find.descendant(
        of: instagram,
        matching: find.byType(DropdownButton<LinkOpenMode?>),
      );
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Default app').last);
      await tester.pumpAndSettle();
      expect(settings.siteDefaults, {
        SocialSite.instagram: LinkOpenMode.externalBrowser,
      });
      expect(settings.linkOpenMode, LinkOpenMode.inAppBrowser);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use general setting').last);
      await tester.pumpAndSettle();
      expect(settings.siteDefaults, isEmpty);
    },
  );

  testWidgets('settings drive the feed filter and are saved', (tester) async {
    await pumpSignedIn(tester);
    await openDrawer(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Ada'), findsOneWidget);

    await tester.tap(find.text('Show archived'));
    await tester.pumpAndSettle();
    expect(prefs.showArchived, isTrue);

    await tester.tap(find.text('Default app'));
    await tester.pumpAndSettle();
    expect(settings.linkOpenMode, LinkOpenMode.externalBrowser);

    await tester.scrollUntilVisible(find.text('Clear cache'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear cache'));
    await tester.pumpAndSettle();
    expect(cleaner.cleared, 1);
    expect(find.text('Cache cleared'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('1.0.0 (1)'), 200);
    expect(find.text('1.0.0 (1)'), findsOneWidget);

    // Back on home, archived items now show.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Article b'), findsOneWidget);
  });
}

class _UnavailableMembership extends FakeBookmarksRepository {
  _UnavailableMembership({required super.items});

  @override
  Future<Set<String>> listIdsOf(String bookmarkId) async =>
      throw const NetworkFailure();
}
