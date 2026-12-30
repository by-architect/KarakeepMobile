import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/features/bookmarks/data/mappers/bookmark_json.dart';
import 'package:linkstow/features/bookmarks/data/mappers/post_media.dart';
import 'package:linkstow/features/bookmarks/data/repositories/media_repository_impl.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark.dart';
import 'package:linkstow/features/bookmarks/domain/media_link.dart';
import 'package:linkstow/features/bookmarks/presentation/widgets/media_player.dart';

import '../auth/fake_server.dart';
import 'fakes.dart';

void main() {
  group('media links', () {
    test('reels accept a direct video from either web view and ignore local blobs', () {
      const url = 'https://cdn.example/reel.mp4?one=1&two=2';
      expect(reelVideoSource(url), Uri.parse(url));
      expect(reelVideoSource(jsonEncode(url)), Uri.parse(url));
      expect(reelVideoSource('blob:https://www.instagram.com/post'), isNull);
      expect(reelVideoSource('file:///local.mp4'), isNull);
      expect(reelVideoSource('"unsafe'), isNull);
      expect(reelVideoSource('true'), isNull);
    });

    test('only standalone media files offer a download', () {
      for (final item in [
        MediaItem(MediaKind.webVideo, Uri.parse('https://instagram.com/reel/abc/')),
        MediaItem(MediaKind.player, Uri.parse('https://youtube.com/embed/M7lc1UVf-VE')),
        MediaItem(MediaKind.video, Uri.parse('https://video.example/live.M3U8?a=1')),
        MediaItem(MediaKind.video, Uri.parse('https://video.example/live.mpd')),
      ]) {
        expect(item.download, isNull);
      }
      final direct = Uri.parse('https://example.org/clip.mp4?token=test');
      expect(MediaItem(MediaKind.video, direct).download?.url, direct);
    });

    test('YouTube links play the video and keep the requested time', () {
      for (final url in [
        'https://youtu.be/M7lc1UVf-VE?t=1m25s',
        'https://m.youtube.com/watch?v=M7lc1UVf-VE&t=85',
        'https://youtube.com/shorts/M7lc1UVf-VE?start=85',
        'https://www.youtube-nocookie.com/embed/M7lc1UVf-VE#t=85s',
        'https://youtube.com/live/M7lc1UVf-VE?t=85s',
      ]) {
        final target = mediaLink(url)!;
        expect(target.source, MediaSource.youtube);
        expect(target.url.host, 'www.youtube-nocookie.com');
        expect(target.url.path, '/embed/M7lc1UVf-VE');
        expect(target.url.queryParameters['start'], '85');
      }
    });

    test('Facebook and Instagram use dedicated public video endpoints', () {
      for (final url in [
        'https://m.facebook.com/watch/?v=12345',
        'https://facebook.com/name/videos/12345/',
      ]) {
        final target = mediaLink(url)!;
        expect(target.source, MediaSource.facebookVideo);
        expect(target.url.path, '/plugins/video.php');
        expect(target.url.queryParameters['href'], endsWith('?v=12345'));
      }
      expect(
        mediaLink('https://instagram.com/sam/reel/Ab-c_1/?igsh=unused')!
            .url
            .path,
        '/reel/Ab-c_1/',
      );
      expect(
        mediaLink('https://www.facebook.com/reel/12345/?tracking=unused'),
        (
          source: MediaSource.reel,
          url: Uri.parse('https://www.facebook.com/reel/12345'),
        ),
      );
      expect(
        mediaLink('https://www.instagram.com/p/hi123/')!.url.path,
        '/p/hi123/embed/',
      );
    });

    test('recognizes files with signed queries and Reddit links', () {
      const video = 'https://example.org/CLIP.MP4?tag=one&test=two';
      expect(mediaLink(video), (
        source: MediaSource.video,
        url: Uri.parse(video),
      ));
      expect(
        mediaLink('https://i.redd.it/pic.JPG?size=203')!.source,
        MediaSource.photo,
      );
      for (final extension in ['heic', 'HEIF']) {
        expect(
          mediaLink('https://example.org/camera.$extension?full=1')!.source,
          MediaSource.photo,
        );
      }
      expect(
        mediaLink('https://v.redd.it/abc123')!.url.path,
        '/abc123/HLSPlaylist.m3u8',
      );
      for (final url in [
        'https://reddit.com/gallery/1abc',
        'https://redd.it/1abc',
        'https://old.reddit.com/r/test/comments/1abc/example/',
      ]) {
        expect(mediaLink(url)!.url.path, '/comments/1abc.json');
      }
    });

    test(
      'ordinary pages, previews and lookalike domains stay in the viewer',
      () {
        for (final url in [
          'https://notyoutube.com/watch?v=M7lc1UVf-VE',
          'https://www.facebook.com.evil.org/reel/12345/',
          'https://example.com/article?image=a.jpg',
          'https://instagram.com/artist/',
          'https://www.instagram.com/reels/audio/1234/',
          'https://www.facebook.com/page/photos/',
          'https://reddit.com/r/test/',
          'https://youtube.com/watch?v=bad%2Fid',
          'https://youtube.com/watch?v=%ff',
          'https://example.org/%ff/clip.mp4',
          'https://www.facebook.com/profile.php?id=123',
          'https://name@instagram.com/p/hi123/',
          'file:///movie.mp4',
          'javascript:alert(0)',
          'not a link',
        ]) {
          expect(
            hasMediaLink(LinkContent(url: url, imageAssetId: 'cover')),
            isFalse,
            reason: url,
          );
        }
      },
    );

    test(
      'reels request the desktop layout with the installed Chrome version',
      () {
        const agent =
            'Mozilla/5.0 (Linux; Android 16; phone Build/test; wv) '
            'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
            'Chrome/151.0.7922.71 Mobile Safari/537.36';
        expect(
          desktopReelAgent(agent),
          'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/151.0.7922.71 Safari/537.36',
        );
      },
    );

    test('iframe data is escaped', () {
      final page = playerDocument(
        Uri.parse('https://a.example/embed/ab?start=1&key=2'),
      );
      expect(page, contains('start=1&amp;key=2'));
      expect(
        page,
        contains('referrerpolicy="strict-origin-when-cross-origin"'),
      );
      expect(page, isNot(contains('enablejsapi')));
    });

    test(
      'the YouTube player receives the saved sound choice before autoplay',
      () {
        final url = mediaLink('https://youtu.be/M7lc1UVf-VE?t=30')!.url;
        final page = playerDocument(url, muted: true);
        expect(page, contains('start=30'));
        expect(page, contains('mute=1'));
        expect(page, contains('enablejsapi=1'));
        expect(page, contains('origin=https%3A%2F%2Fcom.byarchitect.linkstow'));
        expect(playerDocument(url), contains('mute=0'));
      },
    );
  });

  group('post media', () {
    test('Instagram carousel keeps the order and ignores video covers', () {
      final data = jsonEncode({
        'gql_data': {
          'shortcode_media': {
            'edge_sidecar_to_children': {
              'edges': [
                {
                  'node': {'display_url': 'https://example.org/photo.jpg'},
                },
                {
                  'node': {
                    'is_video': true,
                    'display_url': 'https://example.org/cover.jpg',
                    'video_url': 'https://example.org/video.mp4?a=5&b=2',
                  },
                },
                {
                  'node': {'display_url': 'javascript:bad()'},
                },
              ],
            },
          },
        },
      });
      final page =
          '<script>embed.init(${jsonEncode({'contextJSON': data})});</script>';
      final media = PostMedia.instagram(page);
      expect(media.map((i) => i.kind), [MediaKind.photo, MediaKind.video]);
      expect(media.last.url.query, 'a=5&b=2');
    });

    test('HTML metadata does not turn a reel into its poster or avatar', () {
      const page =
          '<img src="https://example.org/face.jpg">'
          '<meta content="https://example.org/a.jpg?a=1&amp;b=2" property="og:image">'
          '<meta property="og:image" content="https://example.org/b.jpg">';
      final photos = PostMedia.instagram(page);
      expect(photos.length, 2);
      expect(photos.first.url.query, 'a=1&b=2');
      expect(PostMedia.facebook(page, video: true), isEmpty);
    });

    test('Instagram may supply a page-local stream without a video URL', () {
      final post = jsonEncode({
        'gql_data': {
          'shortcode_media': {
            'is_video': true,
            'shortcode': 'Abc-12',
            'display_url': 'https://example.org/cover.jpg',
          },
        },
      });
      final item = PostMedia.instagram(jsonEncode({'contextJSON': post}))
          .single;
      expect(item.kind, MediaKind.webVideo);
      expect(item.url.path, '/reel/Abc-12/');
    });

    test('Facebook decodes stream URLs with escaped characters', () {
      const page =
          r'<script>init({"hd_src":"https:\/\/cdn.example.org\/video.mp4?a=1\u0026b=2"})</script>';
      final item = PostMedia.facebook(page, video: true).single;
      expect(item.kind, MediaKind.video);
      expect(item.url.toString(), 'https://cdn.example.org/video.mp4?a=1&b=2');
    });

    String listing(Map<String, Object?> post) => jsonEncode([
      {
        'data': {
          'children': [
            {'data': post},
          ],
        },
      },
      {
        'data': {'children': []},
      },
    ]);

    test('Reddit chooses the stream with audio over a silent fallback', () {
      final video = PostMedia.reddit(
        listing({
          'secure_media': {
            'reddit_video': {
              'hls_url': 'https://v.redd.it/abc/HLSPlaylist.m3u8',
              'fallback_url': 'https://v.redd.it/abc/DASH_360.mp4',
            },
          },
        }),
      ).single;
      expect(video.kind, MediaKind.video);
      expect(video.url.path, endsWith('.m3u8'));
      expect(video.download?.url?.path, '/abc/DASH_360.mp4');
    });

    test('Reddit keeps single images and videos from crossposts', () {
      final photo = PostMedia.reddit(
        listing({'url_overridden_by_dest': 'https://i.redd.it/example.png'}),
      ).single;
      expect(photo.kind, MediaKind.photo);
      final video = PostMedia.reddit(
        listing({
          'crosspost_parent_list': [
            {
              'media': {
                'reddit_video': {
                  'fallback_url': 'https://v.redd.it/id/video.mp4',
                },
              },
            },
          ],
        }),
      ).single;
      expect(video.kind, MediaKind.video);
      expect(video.url.path, '/id/video.mp4');
    });

    test('Reddit gallery follows item IDs even with missing data', () {
      final gallery = PostMedia.reddit(
        listing({
          'gallery_data': {
            'items': [
              {'media_id': 'b'},
              {'media_id': 'missing'},
              {'media_id': 'a'},
            ],
          },
          'media_metadata': {
            'a': {
              's': {'u': 'https://i.redd.it/a.jpg'},
            },
            'b': {
              's': {'u': 'https://i.redd.it/b.jpg?size=200&amp;q=1'},
            },
          },
        }),
      );
      expect(gallery.map((p) => p.url.path), ['/b.jpg', '/a.jpg']);
      expect(gallery.first.url.query, 'size=200&q=1');
    });

    test('Reddit browser fallback is limited to posts and share links', () {
      expect(isRedditPost('https://redd.it/abc'), isTrue);
      expect(isRedditPost('https://reddit.com/r/test/s/example'), isTrue);
      expect(isRedditPost('https://www.reddit.com/r/test'), isFalse);
      expect(isRedditPost('https://facebook.com/share/r/example'), isFalse);
      expect(isRedditPost('https://instagram.com/share/example'), isFalse);
    });

    test('Reddit page media keeps gallery order across mobile platforms', () {
      final sources = jsonEncode([
        'https://preview.redd.it/b.jpg?width=1000&amp;s=abc',
        'https://i.redd.it/a.jpg',
        'https://i.redd.it/a.jpg',
        'https://i.redd.it.example.com/pic.jpg',
        'javascript:alert(1)',
        'http://i.redd.it/unsafe.jpg',
      ]);
      for (final result in [sources, jsonEncode(sources)]) {
        final items = PostMedia.redditPage(result);
        expect(items.map((item) => item.url.path), ['/b.jpg', '/a.jpg']);
        expect(items.first.url.query, 'width=1000&s=abc');
      }
      expect(PostMedia.redditPage(false), isEmpty);
      expect(PostMedia.redditPage('[]'), isEmpty);
    });

    test('ScreenGuard gallery counts each Reddit preview and original once', () {
      const ids = [
        '9h39zgxyeesh1',
        'm0fckhxyeesh1',
        'b75sxfxyeesh1',
        'bqp77gxyeesh1',
        '4ap3wfxyeesh1',
      ];
      String preview(String id) =>
          'https://preview.redd.it/a-little-update-to-screenguard-try-out-the-beta-version-v0-$id.png?width=640&amp;crop=smart';
      String original(String id) => 'https://i.redd.it/$id.png';
      final sources = jsonEncode([
        for (final id in ids) ...[preview(id), original(id)],
      ]);
      for (final result in [sources, jsonEncode(sources)]) {
        final photos = PostMedia.redditPage(result);
        expect(photos.map((item) => item.url.toString()), ids.map(original));
        expect(photos[1].download?.url, Uri.parse(original(ids[1])));
      }
      final mixed = PostMedia.redditPage(
        jsonEncode([
          original(ids.first),
          preview(ids.first),
          preview(ids[1]),
          preview(ids[2]),
          'https://preview.redd.it/${ids[1]}.png?width=320',
          original(ids[1]),
        ]),
      );
      expect(mixed.map((item) => item.url.host), [
        'i.redd.it',
        'i.redd.it',
        'preview.redd.it',
      ]);
      expect(mixed.last.url.query, 'width=640&crop=smart');
    });

    test('Reddit video posts open the stream with audio', () {
      final video = PostMedia.redditPage(
        '["https://v.redd.it/xyz123/DASHPlaylist.mpd"]',
      ).single;
      expect(video.kind, MediaKind.video);
      expect(video.url.toString(), 'https://v.redd.it/xyz123/HLSPlaylist.m3u8');
      expect(video.download, isNull);
      final withFile = PostMedia.redditPage(
        '["https://v.redd.it/xyz123/video.mp4","https://v.redd.it/xyz123/DASHPlaylist.mpd"]',
      ).single;
      expect(withFile.url, video.url);
      expect(withFile.download?.url?.path, '/xyz123/video.mp4');
    });

    test('Reddit skips text posts, unrelated previews and broken bodies', () {
      expect(
        PostMedia.reddit(
          listing({'is_self': true, 'thumbnail': 'https://i.redd.it/a.jpg'}),
        ),
        isEmpty,
      );
      expect(PostMedia.reddit('<html>sign in</html>'), isEmpty);
      expect(PostMedia.reddit(listing({'media_metadata': 5})), isEmpty);
    });
  });

  group('resolving a bookmark', () {
    late FakeServerAdapter server;
    late MediaRepositoryImpl repository;
    late FakeBookmarksRepository bookmarks;

    setUp(() {
      server = FakeServerAdapter({});
      bookmarks = FakeBookmarksRepository();
      repository = MediaRepositoryImpl(bookmarks, adapter: server);
      addTearDown(repository.close);
    });

    test(
      'uses a newly saved server video only for the matching bookmark',
      () async {
        const url = 'https://youtu.be/M7lc1UVf-VE';
        final original = link('abc', url: url);
        final fresh = BookmarkJson.bookmark({
          'id': original.id,
          'createdAt': '2026-01-01T12:00:00Z',
          'content': {'type': 'link', 'url': url},
          'assets': [
            {'assetType': 'video', 'id': 'finished'},
          ],
        });
        bookmarks.items['all'] = [fresh];
        final player = (await repository.resolve(
          original.content as LinkContent,
        )).single;
        final file = await repository.findDownload(
          original,
          item: player,
          inGallery: false,
        );
        expect(file?.assetId, 'finished');
        expect(file?.video, isTrue);
        final changed = link('abc', url: 'https://youtu.be/aqz-KE-bpKQ');
        final other = await repository.findDownload(changed, inGallery: false);
        expect(other?.assetId, isNull);
        expect(other?.youtubeId, 'aqz-KE-bpKQ');
        expect(
          await repository.findDownload(
            original,
            item: player,
            inGallery: true,
          ),
          isNull,
        );
        expect(server.requests, isEmpty);
      },
    );

    test(
      'YouTube videos and Shorts use their video ID when no copy is saved',
      () async {
        for (final url in [
          'https://www.youtube.com/watch?v=M7lc1UVf-VE&t=5',
          'https://youtu.be/M7lc1UVf-VE',
          'https://youtube.com/shorts/M7lc1UVf-VE',
        ]) {
          final bookmark = link('abc', url: url);
          bookmarks.items['all'] = [bookmark];
          final player = (await repository.resolve(
            bookmark.content as LinkContent,
          )).single;
          expect(player.kind, MediaKind.player);
          for (final item in [player, null]) {
            final file = await repository.findDownload(
              bookmark,
              item: item,
              inGallery: false,
            );
            expect(file?.youtubeId, 'M7lc1UVf-VE');
            expect(file?.video, isTrue);
            expect(file?.url, isNull);
          }
          expect(bookmarks.items['all']!.single.tags, isEmpty);
          expect(bookmarks.tags, isEmpty);
        }
        expect(server.requests, isEmpty);
      },
    );

    test('a public reel can supply a video but never a poster', () async {
      final original = link('abc', url: 'https://instagram.com/reel/Code/');
      bookmarks.items['all'] = [original];
      final player = (await repository.resolve(original.content as LinkContent))
          .single;
      Future<MediaFile?> download() =>
          repository.findDownload(original, item: player, inGallery: false);
      server.routes['GET /p/Code/embed/'] = (_) => (
        status: 200,
        body: '<meta property="og:image" content="https://cdn.example/preview.jpg">',
      );
      expect(await download(), isNull);
      server.routes['GET /p/Code/embed/'] = (_) => (
        status: 200,
        body: '<video src="https://cdn.example/video.mp4"></video>',
      );
      expect((await download())?.url?.path, '/video.mp4');
      for (final request in server.requests) {
        expect(request.headers, isNot(contains('Authorization')));
        expect(request.headers, isNot(contains('Cookie')));
      }
    });

    test(
      'a Reddit playlist only downloads a video from the same post',
      () async {
        final original = link('abc', url: 'https://v.redd.it/abc');
        bookmarks.items['all'] = [original];
        final stream = (await repository.resolve(
          original.content as LinkContent,
        )).single;
        expect(stream.download, isNull);
        server.routes['GET /abc/DASHPlaylist.mpd'] = (_) => (
          status: 200,
          body: '''<MPD><Period>
          <BaseURL>DASH_360.mp4</BaseURL>
          <BaseURL>https://v.redd.it/abc/DASH_720.mp4?x=1&amp;y=2</BaseURL>
          <BaseURL>DASH_AUDIO_128.mp4</BaseURL>
          <BaseURL>https://elsewhere.example/abc/DASH_1080.mp4</BaseURL>
          <BaseURL>file:///abc/DASH_1920.mp4</BaseURL>
          <BaseURL>../wrong/DASH_2160.mp4</BaseURL>
        </Period></MPD>''',
        );
        final file = await repository.findDownload(
          original,
          item: stream,
          inGallery: false,
        );
        expect(
          file?.url.toString(),
          'https://v.redd.it/abc/DASH_720.mp4?x=1&y=2',
        );
        expect(file?.video, isTrue);
        expect(
          server.requests.single.headers,
          isNot(contains('Authorization')),
        );
        server.routes.clear();
        expect(
          await repository.findDownload(
            original,
            item: stream,
            inGallery: false,
          ),
          isNull,
        );
      },
    );

    test(
      'saved video is signed on the server before contacting the website',
      () async {
        final bookmark = BookmarkJson.bookmark({
          'id': 'b1',
          'createdAt': '2026-01-01T12:00:00Z',
          'content': {
            'type': 'link',
            'url': 'https://www.instagram.com/reel/Abc/',
            'videoAssetId': 'saved',
          },
        });
        final video = (await repository.resolve(
          bookmark.content as LinkContent,
        )).single;
        expect(video.kind, MediaKind.video);
        expect(video.url.host, 'keep.example.com');
        expect(video.url.path, '/api/public/assets/saved');
        expect(video.download?.assetId, 'saved');
        expect(server.requests, isEmpty);
      },
    );

    test(
      'a shared reel uses a dedicated client and exposes no credentials',
      () async {
        server.routes.addAll({
          'GET /share/r/sharecode/': (_) => (
            status: 200,
            body: '<link rel="canonical" href="https://www.facebook.com/reel/123/">',
          ),
        });
        final result = await repository.resolve(
          const LinkContent(url: 'https://www.facebook.com/share/r/sharecode/'),
        );
        expect(result.single.kind, MediaKind.webVideo);
        expect(server.requests.length, 1);
        for (final request in server.requests) {
          expect(request.headers, isNot(contains('Authorization')));
          expect(request.headers, isNot(contains('Cookie')));
        }
      },
    );

    test('a Facebook player can provide a file after playback starts', () async {
      final original = link('abc', url: 'https://www.facebook.com/watch?v=123');
      bookmarks.items['all'] = [original];
      final player = (await repository.resolve(original.content as LinkContent)).single;
      expect(player.kind, MediaKind.player);
      server.routes['GET /plugins/video.php'] = (_) => (
        status: 200,
        body: '{"hd_src":"https://cdn.example/full.mp4"}',
      );
      final file = await repository.findDownload(original, item: player, inGallery: false);
      expect(file?.url?.path, '/full.mp4');
      expect(file?.video, isTrue);
      expect(server.requests.last.headers, isNot(contains('Authorization')));
    });

    test(
      'failed public requests fall back without sending the preview image',
      () async {
        final result = await repository.resolve(
          const LinkContent(
            url: 'https://www.reddit.com/gallery/abc/',
            imageUrl: 'https://example.org/a.jpg',
          ),
        );
        expect(result, isEmpty);
        final facebook = await repository.resolve(
          const LinkContent(url: 'https://www.facebook.com/watch?v=123'),
        );
        expect(facebook.single.kind, MediaKind.player);
      },
    );
  });
}
