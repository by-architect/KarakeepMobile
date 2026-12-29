import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/features/bookmarks/data/mappers/bookmark_json.dart';
import 'package:linkstow/features/bookmarks/data/repositories/post_removal_checker.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_scope.dart';
import 'package:linkstow/features/bookmarks/domain/post_cleanup.dart';
import 'package:linkstow/features/bookmarks/domain/social_post.dart';
import 'package:linkstow/features/settings/domain/settings_repository.dart';

import '../auth/fake_server.dart';
import 'fakes.dart';

void main() {
  const tag = BookmarkTag(id: 't', name: 'tech');
  const all = AllScope();
  const reddit = 'https://old.reddit.com/r/test/comments/abc/example/';
  const facebook = 'https://m.facebook.com/reel/123?tracking=ignored';

  group('auto-removal permissions', () {
    late FakeBookmarksRepository repo;

    setUp(() => repo = FakeBookmarksRepository());

    test('every combination of membership and enabled switches', () async {
      for (var mask = 0; mask < 8; mask++) {
        final enabled = {
          if (mask & 1 != 0) AutoRemoveScope.lists,
          if (mask & 2 != 0) AutoRemoveScope.tags,
          if (mask & 4 != 0) AutoRemoveScope.archived,
        };
        final cleanup = PostCleanup(repo, enabled);
        for (var membership = 0; membership < 8; membership++) {
          final b = link(
            'b',
            url: facebook,
            archived: membership & 4 != 0,
            tags: membership & 2 == 0 ? [] : [tag],
          );
          repo.listMembership['b'] = membership & 1 == 0 ? {} : {'a', 'b'};
          expect(
            await cleanup.allows(b, all),
            membership != 0 && (mask & membership) == membership,
            reason: 'enabled $mask, membership $membership',
          );
          expect(
            await cleanup.allows(b.copyWith(favourited: true), all),
            isFalse,
          );
        }
      }
    });

    test('notes, uploads, ordinary links and incomplete flags stay', () async {
      final cleanup = PostCleanup(repo, AutoRemoveScope.values.toSet());
      for (final content in [
        const TextContent(text: 'note', sourceUrl: facebook),
        const AssetContent(
          assetType: AssetKind.image,
          assetId: 'a',
          sourceUrl: facebook,
        ),
        const LinkContent(url: 'https://example.org/article'),
      ]) {
        final b = Bookmark(
          id: 'b',
          createdAt: DateTime.utc(2026),
          content: content,
          tags: [tag],
        );
        expect(await cleanup.allows(b, all), isFalse);
      }
      for (final key in ['favourited', 'archived', 'tags']) {
        final json = <String, Object?>{
          'id': 'b',
          'createdAt': '2026-01-01',
          'archived': true,
          'favourited': false,
          'tags': [
            {'id': 't', 'name': 'tech'},
          ],
          'content': {'type': 'link', 'url': facebook},
        }..remove(key);
        expect(await cleanup.allows(BookmarkJson.bookmark(json), all), isFalse);
      }
    });

    test('disabled categories protect bookmarks in other feeds', () async {
      final cleanup = PostCleanup(repo, {AutoRemoveScope.tags});
      final b = link('b', url: reddit, tags: [tag]);
      const list = ListScope(id: 'l', name: 'List', icon: '');
      expect(await cleanup.allows(b, list), isFalse);
      expect(await cleanup.allows(b, const ArchivedScope()), isFalse);
      expect(await cleanup.allows(b, const FavouritesScope()), isFalse);
      repo.listMembership[b.id] = {'some other list'};
      expect(
        await cleanup.allows(b, const TagScope(id: 't', name: 'tech')),
        isFalse,
      );
    });

    test(
      'the final check protects a changed, moved or re-saved bookmark',
      () async {
        final cleanup = PostCleanup(repo, {AutoRemoveScope.tags});
        final b = link('b', url: reddit, tags: [tag]);
        repo.items['all'] = [b];
        expect(await cleanup.stillAllows(b, all), isTrue);
        for (final changed in [
          b.copyWith(favourited: true),
          b.copyWith(archived: true),
          b.copyWith(tags: []),
          link('b', url: facebook, tags: [tag]),
          Bookmark(
            id: 'b',
            createdAt: DateTime.utc(2027),
            content: b.content,
            tags: [tag],
          ),
        ]) {
          repo.items['all'] = [changed];
          expect(await cleanup.stillAllows(b, all), isFalse);
        }
        repo.items['all'] = [b];
        repo.listMembership[b.id] = {'saved'};
        expect(await cleanup.stillAllows(b, all), isFalse);
      },
    );
  });

  group('public removal checks', () {
    late FakeServerAdapter server;
    late PostRemovalChecker checker;
    setUp(() {
      server = FakeServerAdapter({});
      checker = PostRemovalChecker(adapter: server);
      addTearDown(checker.close);
    });

    Future<bool> check(String address, Object body, {int status = 200}) {
      final post = socialPost(address)!;
      server.routes['GET ${post.url.path}'] = (_) =>
          (status: status, body: body);
      return checker.isRemoved(post);
    }

    test('only recognized social post addresses are checked', () {
      for (final address in [
        'https://www.reddit.com/r/tech/',
        'https://www.reddit.com/r/tech/comments/abc/title/def/',
        'https://www.facebook.com.evil.example/reel/123',
        'https://facebook.com/profile.php?id=1',
        'https://www.facebook.com/plugins/video.php?v=123',
        'https://www.facebook.com/watch?v=%ff',
        'https://user@www.facebook.com/reel/123',
        'https://www.facebook.com:9012/reel/123',
        'https://www.instagram.com/user/',
        'https://youtube.com/channel/abc',
        'https://i.redd.it/test.jpg',
        'https://127.0.0.1/reel/123',
        'file:///r/test/comments/abc',
      ]) {
        expect(socialPost(address), isNull, reason: address);
      }
      expect(socialPost('https://redd.it/abc'), socialPost(reddit));
      expect(
        socialPost('https://www.facebook.com/name/posts/123')?.site,
        SocialSite.facebook,
      );
      expect(
        socialPost('https://facebook.com/groups/g/posts/123/')?.site,
        SocialSite.facebook,
      );
    });

    test(
      'Reddit requires the matching submission, never a deleted author alone',
      () async {
        Future<bool> removed(Map<String, Object?> data) => check(reddit, [
          {
            'data': {
              'children': [
                {
                  'kind': 't3',
                  'data': {'id': 'abc', ...data},
                },
              ],
            },
          },
        ]);
        expect(await removed({'removed_by_category': 'moderator'}), isTrue);
        expect(await removed({'removed_by_category': 'deleted'}), isTrue);
        expect(
          await removed({'author': '[deleted]', 'selftext': '[deleted]'}),
          isTrue,
        );
        expect(await removed({'author': '[deleted]'}), isFalse);
        expect(
          await removed({'title': '[removed]', 'selftext': '[deleted]'}),
          isFalse,
        );
        expect(
          await removed({'id': 'xyz', 'removed_by_category': 'deleted'}),
          isFalse,
        );
        expect(
          await removed({
            'crosspost_parent_list': [
              {'removed_by_category': 'deleted'},
            ],
          }),
          isFalse,
        );
        expect(await check(reddit, 'not json'), isFalse);
        expect(await check(reddit, '', status: 410), isFalse);
      },
    );

    test(
      'checks the post, strips tracking and sends no session headers',
      () async {
        expect(
          await check(facebook, '<h1>This post was deleted.</h1>'),
          isTrue,
        );
        final request = server.requests.single;
        expect(request.uri.toString(), 'https://www.facebook.com/reel/123');
        expect(request.followRedirects, isFalse);
        expect(request.headers, isNot(contains('Authorization')));
        expect(request.headers, isNot(contains('Cookie')));
        expect(
          await check('https://instagram.com/p/SomeCode/', '', status: 410),
          isTrue,
        );
        expect(await check(facebook, '<p>This post was deleted.</p>'), isFalse);
        expect(
          await check(
            facebook,
            '<h1>This content isn’t available right now</h1>',
          ),
          isFalse,
        );
        expect(
          await check(
            facebook,
            '<form action="/login"></form><h1>This post was deleted.</h1>',
          ),
          isFalse,
        );
      },
    );

    test('blocked, ambiguous and temporary responses never qualify', () async {
      for (final status in [301, 401, 403, 404, 429, 500, 503]) {
        expect(await check(facebook, 'Not Found', status: status), isFalse);
      }
      server.hold = (_) => throw Exception('offline');
      expect(await check(facebook, '', status: 410), isFalse);
    });

    test('a share must lead to a real post on the same site', () async {
      const share = 'https://facebook.com/share/r/abc/';
      expect(await check(share, '', status: 410), isFalse);
      expect(
        await check(
          share,
          '<link rel="canonical" href="https://instagram.com/p/abc/">',
        ),
        isFalse,
      );
      expect(server.requests, hasLength(2));
      server.routes['GET /reel/123'] = (_) => (status: 410, body: '');
      expect(
        await check(share, '<link rel="canonical" href="$facebook">'),
        isTrue,
      );
    });

    test('YouTube requires an explicit removal in the player error', () async {
      const url = 'https://youtu.be/M7lc1UVf-VE';
      const removed =
          '{"status":"ERROR","reason":"This video has been removed by the uploader"}';
      expect(await check(url, 'This video has been removed'), isFalse);
      expect(
        await check(
          url,
          '{"playabilityStatus":{"status":"ERROR","reason":"Video unavailable"}}',
        ),
        isFalse,
      );
      expect(
        await check(
          url,
          '<script>var ytInitialPlayerResponse = {"playabilityStatus":$removed};</script>',
        ),
        isTrue,
      );
      expect(
        await check(
          url,
          '{"recommendations":[{"playabilityStatus":$removed}]}',
        ),
        isFalse,
      );
      expect(
        await check(
          url,
          '{"videoDetails":{"videoId":"wrong"},"playabilityStatus":$removed}',
        ),
        isFalse,
      );
    });
  });
}
