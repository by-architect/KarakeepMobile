import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/core/error/failure.dart';
import 'package:linkstow/core/network/api_client.dart';
import 'package:linkstow/core/network/dio_factory.dart';
import 'package:linkstow/features/bookmarks/data/datasources/remote/bookmarks_remote_data_source.dart';
import 'package:linkstow/features/bookmarks/data/repositories/bookmarks_repository_impl.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_list.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_scope.dart';
import 'package:linkstow/features/bookmarks/domain/entities/sort_order.dart';

import '../auth/fake_server.dart';

Map<String, Object?> bookmarkJson(String id, {bool archived = false}) => {
      'id': id,
      'createdAt': '2026-09-01T10:00:00.000Z',
      'title': null,
      'archived': archived,
      'favourited': false,
      'tags': [
        {'id': 't1', 'name': 'dart', 'attachedBy': 'ai'},
      ],
      'content': {
        'type': 'link',
        'url': 'https://www.example.com/$id',
        'title': 'Title $id',
        'description': 'Desc',
        'imageUrl': 'https://cdn.example.com/$id.png',
        'screenshotAssetId': 'shot-$id',
        'favicon': 'https://www.example.com/favicon.ico',
      },
      'assets': [],
    };

Map<String, Object?> trpc(Object? json, [Map<String, Object?>? meta]) => {
      'result': {
        'data': {'json': json, 'meta': ?meta},
      },
    };

void main() {
  late FakeServerAdapter adapter;

  BookmarksRepositoryImpl repo(FakeRoutes routes) {
    adapter = FakeServerAdapter(routes);
    final dio = DioFactory(adapter: adapter).create(
      baseUrl: 'https://keep.example.com',
      apiKey: 'ak2_x',
    );
    return BookmarksRepositoryImpl(
      BookmarksRemoteDataSource(
        ApiClient(
          dio: dio,
          baseUrl: 'https://keep.example.com',
          serverHeaders: const {},
        ),
      ),
    );
  }

  test('adding a link, and an image: upload first, then save', () async {
    final r = repo({
      'POST /api/v1/bookmarks': (o) => (
            status: 201,
            body: {
              ...bookmarkJson('n1'),
              'content': {
                'type': (o.data as Map)['type'],
                'url': 'https://example.org',
                'assetType': 'image',
                'assetId': 'as1',
              },
            },
          ),
      'POST /api/v1/assets': (_) => (
            status: 200,
            body: {'assetId': 'as1', 'contentType': 'image/jpeg'},
          ),
    });
    await r.createLink(' https://example.org ');
    final file = File('${Directory.systemTemp.path}/linkstow-test.jpg')
      ..writeAsBytesSync([0xff, 0xd8, 0xff]);
    addTearDown(file.deleteSync);
    await r.createAsset(file.path, 'cat.jpg', AssetKind.image);

    expect(adapter.requests.map((o) => '${o.method} ${o.uri.path}'), [
      'POST /api/v1/bookmarks',
      'POST /api/v1/assets',
      'POST /api/v1/bookmarks',
    ]);
    expect(adapter.requests[0].data, {
      'type': 'link',
      'url': 'https://example.org',
      'source': 'mobile',
    });
    expect(adapter.requests[2].data, containsPair('assetId', 'as1'));
    expect(adapter.requests[2].data, containsPair('assetType', 'image'));
  });

  test('edits just the changed fields and reads the saved bookmark', () async {
    final r = repo({
      'PATCH /api/v1/bookmarks/b': (o) =>
          (status: 200, body: {...bookmarkJson('b'), 'note': 'Updated'}),
    });
    final b = await r.editBookmark('b', title: '', note: 'Updated');
    expect(adapter.requests.single.data, {'title': null, 'note': 'Updated'});
    expect(b.note, 'Updated');
    expect(b.url, 'https://www.example.com/b');
  });

  test('patches a list in place and explicitly clears the parent', () async {
    final r = repo({
      'PATCH /api/v1/lists/L2': (o) => (
        status: 200,
        body: {
          'id': 'L2',
          'type': 'smart',
          'userRole': 'owner',
          ...o.data as Map<String, Object?>,
        },
      ),
    });
    const list = BookmarkList(
      id: 'L2',
      name: ' Saved ',
      icon: '⭐',
      kind: ListKind.smart,
      description: 'Read these',
      query: ' #dart ',
      parentId: 'L1',
    );
    final saved = await r.editList(list);
    expect(saved.query, '#dart');
    expect(saved.parentId, 'L1');
    expect(saved.description, 'Read these');
    expect(saved.canManage, isTrue);
    expect(saved.canAddBookmarks, isFalse);
    await r.editList(saved.withParent(null));
    expect(adapter.requests.last.data, {
      'name': 'Saved',
      'icon': '⭐',
      'description': 'Read these',
      'parentId': null,
      'query': '#dart',
    });
  });

  test('manual lists never send queries or change sharing', () async {
    final r = repo({
      'PATCH /api/v1/lists/L2': (o) => (
        status: 200,
        body: {
          'id': 'L2',
          'userRole': 'editor',
          ...o.data as Map<String, Object?>,
        },
      ),
    });
    final updated = await r.editList(
      const BookmarkList(id: 'L2', name: 'Nested', icon: '📂', parentId: 'L1'),
    );
    final request = adapter.requests.single.data as Map;
    expect(
      request.keys,
      unorderedEquals(['name', 'icon', 'description', 'parentId']),
    );
    expect(updated.canManage, isFalse);
    expect(updated.canAddBookmarks, isTrue);
  });

  test('deleting a list and a tag', () async {
    final r = repo({
      'DELETE /api/v1/lists/L1': (_) => (status: 204, body: ''),
      'DELETE /api/v1/tags/T1': (_) => (status: 204, body: ''),
    });
    await r.deleteList('L1');
    await r.deleteTag('T1');
    expect(
      adapter.requests.map((o) => '${o.method} ${o.uri.path}'),
      ['DELETE /api/v1/lists/L1', 'DELETE /api/v1/tags/T1'],
    );
  });

  group('RSS subscriptions', () {
    test('creates an enabled subscription and queues a server fetch', () async {
      final r = repo({
        'GET /api/v1/feeds': (_) => (status: 200, body: {'feeds': []}),
        'POST /api/v1/feeds': (_) => (status: 201, body: {'id': 'f1'}),
        'POST /api/v1/feeds/f1/fetch': (_) => (status: 204, body: ''),
      });
      final id = await r.createRssFeed(
        name: '  Tech news  ',
        url: ' https://news.example.net/feed.xml?q=1&lang=en ',
        importTags: true,
      );
      await r.fetchRssFeed(id);
      expect(adapter.requests.map((r) => '${r.method} ${r.uri.path}'), [
        'GET /api/v1/feeds',
        'POST /api/v1/feeds',
        'POST /api/v1/feeds/f1/fetch',
      ]);
      expect(adapter.requests[1].data, {
        'name': 'Tech news',
        'url': 'https://news.example.net/feed.xml?q=1&lang=en',
        'enabled': true,
        'importTags': true,
      });
      for (final request in adapter.requests) {
        expect(request.uri.host, 'keep.example.com');
        expect(request.headers['Authorization'], 'Bearer ak2_x');
      }
    });

    test('avoids duplicate subscriptions and overlapping feed names', () async {
      final r = repo({
        'GET /api/v1/feeds': (_) => (
          status: 200,
          body: {
            'feeds': [
              {'name': 'News', 'url': 'https://news.example.com/rss'},
            ],
          },
        ),
      });
      for (final (name, url) in [
        ('Daily', 'https://NEWS.example.com/rss#top'),
        ('News', 'https://other.example.com/feed'),
      ]) {
        await expectLater(
          r.createRssFeed(name: name, url: url, importTags: false),
          throwsA(isA<Failure>()),
        );
      }
      expect(adapter.requests.map((r) => r.method), ['GET', 'GET']);
    });

    test('reports missing feed permissions without creating a bookmark', () async {
      final r = repo({
        'GET /api/v1/feeds': (_) => (status: 200, body: {'feeds': []}),
        'POST /api/v1/feeds': (_) => (status: 403, body: 'Forbidden'),
      });
      await expectLater(
        r.createRssFeed(
          name: 'News',
          url: 'https://news.example.com/rss',
          importTags: false,
        ),
        throwsA(isA<ForbiddenFailure>()),
      );
      expect(adapter.requests.last.data, containsPair('importTags', false));
      expect(adapter.requests, hasLength(2));
    });
  });

  group('getBookmarks', () {
    test(
      'group pages merge by date and ID and share the next cursor',
      () async {
        final r = repo({
          'GET /api/trpc/bookmarks.getBookmarks': (o) {
            final input =
                jsonDecode(o.uri.queryParameters['input']!)['json'] as Map;
            expect(input['archived'], isFalse);
            expect(input['limit'], 31);
            final list = input['listId'] == 'L1';
            if (!list) expect(input['tagId'], 'T1');
            final next = input['cursor'] as Map?;
            final rows = [
              for (var n = 33; n > 0; n--)
                if ((n.isEven == list || n == 29) &&
                    (next == null || n <= int.parse(next['id'])))
                  {
                    ...bookmarkJson('$n'),
                    'createdAt': DateTime.utc(
                      2026,
                      1,
                      1,
                      0,
                      n,
                    ).toIso8601String(),
                  },
            ];
            return (status: 200, body: trpc({'bookmarks': rows}));
          },
        });
        const group = GroupScope(
          id: 'c',
          name: 'Reading',
          lists: {'L1': 'Books'},
          tags: {'T1': 'dart'},
        );
        final first = await r.getBookmarks(group, includeArchived: false);
        expect(first.bookmarks, hasLength(30));
        expect(jsonDecode(first.nextCursor!)['id'], '3');
        final last = await r.getBookmarks(
          group,
          includeArchived: false,
          cursor: first.nextCursor,
        );
        expect(last.nextCursor, isNull);
        expect([...first.bookmarks, ...last.bookmarks].map((b) => b.id), [
          for (var n = 33; n > 0; n--) '$n',
        ]);
        expect(adapter.requests, hasLength(4));
      },
    );

    test(
      'a missing source is skipped, ties use descending ID even oldest first',
      () async {
        final r = repo({
          'GET /api/trpc/bookmarks.getBookmarks': (o) {
            final input =
                jsonDecode(o.uri.queryParameters['input']!)['json'] as Map;
            expect(input['sortOrder'], 'asc');
            expect(input.containsKey('archived'), isFalse);
            if (input['listId'] != null) return (status: 404, body: 'Gone');
            return (
              status: 200,
              body: trpc({
                'bookmarks': [
                  bookmarkJson('a'),
                  bookmarkJson('b'),
                  {
                    ...bookmarkJson('before'),
                    'createdAt': '2025-02-01T00:00:00Z',
                  },
                ],
              }),
            );
          },
        });
        const group = GroupScope(
          id: 'c',
          name: 'Reading',
          lists: {'L1': 'Books'},
          tags: {'T1': 'dart'},
        );
        final page = await r.getBookmarks(
          group,
          includeArchived: true,
          order: SortOrder.oldestFirst,
        );
        expect(page.bookmarks.map((b) => b.id), ['before', 'b', 'a']);
      },
    );

    test('a normalized URL match cannot block a different fragment', () async {
      final r = repo({
        'GET /api/v1/bookmarks/check-url': (_) =>
            (status: 200, body: {'bookmarkId': 'a'}),
        'GET /api/v1/bookmarks/a': (_) =>
            (status: 200, body: bookmarkJson('a')),
      });
      expect(await r.findLink('https://www.example.com/a#next'), isNull);
      expect(
        (await r.findLink('https://www.example.com/a'))?.tags.single.id,
        't1',
      );
    });

    test('all, archived hidden → REST archived=false', () async {
      final r = repo({
        'GET /api/v1/bookmarks': (_) => (
              status: 200,
              body: {
                'bookmarks': [bookmarkJson('a')],
                'nextCursor': 'a_2026',
              },
            ),
      });
      final page =
          await r.getBookmarks(const AllScope(), includeArchived: false);

      final q = adapter.requests.single.uri.queryParameters;
      expect(q['archived'], 'false');
      expect(q.containsKey('favourited'), isFalse);
      expect(page.nextCursor, 'a_2026');

      final b = page.bookmarks.single;
      expect(b.displayTitle, 'Title a');
      expect(b.tags.single.name, 'dart');
      expect((b.content as LinkContent).domain, 'example.com');
      // Karakeep's priority: screenshot asset beats an external image URL.
      expect(b.previewImage, isA<ServerImage>());
    });

    test('oldest first → sortOrder=asc; newest first sends nothing',
        () async {
      final r = repo({
        'GET /api/v1/bookmarks': (_) =>
            (status: 200, body: {'bookmarks': [], 'nextCursor': null}),
        'GET /api/trpc/bookmarks.getBookmarks': (_) =>
            (status: 200, body: trpc({'bookmarks': [], 'nextCursor': null})),
      });
      await r.getBookmarks(
        const AllScope(),
        includeArchived: false,
        order: SortOrder.oldestFirst,
      );
      await r.getBookmarks(
        const TagScope(id: 'T1', name: 'dart'),
        includeArchived: false,
        order: SortOrder.oldestFirst,
      );
      await r.getBookmarks(const AllScope(), includeArchived: false);

      expect(adapter.requests[0].uri.queryParameters['sortOrder'], 'asc');
      final input = jsonDecode(
        adapter.requests[1].uri.queryParameters['input']!,
      ) as Map;
      expect(input['json'], containsPair('sortOrder', 'asc'));
      expect(
        adapter.requests[2].uri.queryParameters.containsKey('sortOrder'),
        isFalse,
      );
    });

    test('a page waits for changes still on their way', () async {
      final slowPatch = Completer<void>();
      final r = repo({
        'PATCH /api/v1/bookmarks/a': (_) => (status: 200, body: {}),
        'GET /api/v1/bookmarks': (_) =>
            (status: 200, body: {'bookmarks': [], 'nextCursor': null}),
      });
      adapter.hold = (o) => o.method == 'PATCH' ? slowPatch.future : null;

      final archive = r.setArchived('a', true);
      final page = r.getBookmarks(const AllScope(), includeArchived: false);
      await pumpEventQueue();
      // Asking now would get the item back: the server hasn't archived it.
      expect(adapter.requests.map((o) => o.method), ['PATCH']);

      slowPatch.complete();
      await archive;
      await page;
      expect(adapter.requests.map((o) => o.method), ['PATCH', 'GET']);
    });

    test('a failed change doesn\'t hold reads back', () async {
      final r = repo({
        'GET /api/v1/bookmarks': (_) =>
            (status: 200, body: {'bookmarks': [], 'nextCursor': null}),
      }); // no PATCH route: 404
      await expectLater(r.setArchived('a', true), throwsA(isA<Failure>()));
      await r.getBookmarks(const AllScope(), includeArchived: false);
      expect(adapter.requests.map((o) => o.method), ['PATCH', 'GET']);
    });

    test('favourites with archived shown → no archived param', () async {
      final r = repo({
        'GET /api/v1/bookmarks': (_) =>
            (status: 200, body: {'bookmarks': [], 'nextCursor': null}),
      });
      await r.getBookmarks(const FavouritesScope(), includeArchived: true);
      final q = adapter.requests.single.uri.queryParameters;
      expect(q['favourited'], 'true');
      expect(q.containsKey('archived'), isFalse);
    });

    test('list → tRPC with listId, archived and a Date-tagged cursor',
        () async {
      final r = repo({
        'GET /api/trpc/bookmarks.getBookmarks': (_) => (
              status: 200,
              body: trpc(
                {
                  'bookmarks': [bookmarkJson('b')],
                  'nextCursor': {
                    'id': 'b',
                    'createdAt': '2026-09-01T10:00:00.000Z',
                  },
                },
                {
                  'values': {
                    'nextCursor.createdAt': ['Date'],
                  },
                },
              ),
            ),
      });
      const scope = ListScope(id: 'L1', name: 'Reading', icon: '📚');

      final first = await r.getBookmarks(scope, includeArchived: false);
      await r.getBookmarks(
        scope,
        includeArchived: false,
        cursor: first.nextCursor,
      );

      final input1 = jsonDecode(
        adapter.requests[0].uri.queryParameters['input']!,
      ) as Map;
      expect(input1['json'], containsPair('listId', 'L1'));
      expect(input1['json'], containsPair('archived', false));
      expect(input1.containsKey('meta'), isFalse);

      final input2 = jsonDecode(
        adapter.requests[1].uri.queryParameters['input']!,
      ) as Map;
      expect(input2['json']['cursor'], {
        'id': 'b',
        'createdAt': '2026-09-01T10:00:00.000Z',
      });
      expect(input2['meta'], {
        'values': {
          'cursor.createdAt': ['Date'],
        },
      });
    });

    test('a deleted list surfaces as NotFoundFailure', () async {
      final r = repo({});
      await expectLater(
        r.getBookmarks(
          const ListScope(id: 'gone', name: 'x', icon: 'x'),
          includeArchived: true,
        ),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  test('list totals decode the superjson Map', () async {
    final r = repo({
      'GET /api/trpc/lists.stats': (_) => (
            status: 200,
            body: trpc(
              {
                'stats': [
                  ['L1', 5],
                  ['L2', 0],
                ],
              },
              {
                'values': {
                  'stats': ['map'],
                },
              },
            ),
          ),
    });
    expect(await r.getListTotals(), {'L1': 5, 'L2': 0});
  });

  test('countUnarchived pages through with archived=false', () async {
    var page = 0;
    final r = repo({
      'GET /api/v1/bookmarks': (o) {
        page++;
        expect(o.uri.queryParameters['archived'], 'false');
        expect(o.uri.queryParameters['limit'], '100');
        return (
          status: 200,
          body: {
            'bookmarks': [
              for (var i = 0; i < (page == 1 ? 100 : 7); i++)
                bookmarkJson('p$page-$i'),
            ],
            'nextCursor': page == 1 ? 'c1' : null,
          },
        );
      },
    });
    expect(await r.countUnarchived(const FavouritesScope()), 107);
    expect(page, 2);
  });

  test('search sends q and an offset cursor', () async {
    final r = repo({
      'GET /api/v1/bookmarks/search': (_) => (
            status: 200,
            body: {
              'bookmarks': [bookmarkJson('s')],
              'nextCursor': 30,
            },
          ),
    });
    final page = await r.search('rust #dev -is:archived', cursor: '30');
    final q = adapter.requests.single.uri.queryParameters;
    expect(q['q'], 'rust #dev -is:archived');
    expect(q['cursor'], '30');
    expect(page.nextCursor, '30');
    expect(page.bookmarks.single.id, 's');
  });

  test('tags come sorted by usage with their totals', () async {
    final r = repo({
      'GET /api/v1/tags': (o) {
        expect(o.uri.queryParameters['sort'], 'usage');
        return (
          status: 200,
          body: {
            'tags': [
              {
                'id': 'T1',
                'name': 'flutter',
                'numBookmarks': 7,
                'numBookmarksByAttachedType': {'ai': 5, 'human': 2},
              },
            ],
            'nextCursor': null,
          },
        );
      },
    });
    final tag = (await r.getTags()).single;
    expect((tag.id, tag.name, tag.count), ('T1', 'flutter', 7));
  });

  test('a tag feed uses tRPC with tagId', () async {
    final r = repo({
      'GET /api/trpc/bookmarks.getBookmarks': (_) => (
            status: 200,
            body: trpc({'bookmarks': [], 'nextCursor': null}),
          ),
    });
    await r.getBookmarks(
      const TagScope(id: 'T1', name: 'flutter'),
      includeArchived: false,
    );
    final input = jsonDecode(
      adapter.requests.single.uri.queryParameters['input']!,
    ) as Map;
    expect(input['json'], containsPair('tagId', 'T1'));
    expect(input['json'], isNot(contains('listId')));
    expect(input['json'], containsPair('archived', false));
  });
}
