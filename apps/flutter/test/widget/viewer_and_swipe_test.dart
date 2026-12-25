import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/app.dart';
import 'package:linkstow/core/downloads/download_preferences.dart';
import 'package:linkstow/features/auth/auth_providers.dart';
import 'package:linkstow/features/auth/domain/entities/server_connection.dart';
import 'package:linkstow/features/auth/domain/entities/session.dart';
import 'package:linkstow/features/bookmarks/bookmarks_providers.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark_list.dart';
import 'package:linkstow/features/bookmarks/domain/media_link.dart';
import 'package:linkstow/features/bookmarks/domain/repositories/media_repository.dart';
import 'package:linkstow/features/bookmarks/presentation/widgets/bookmark_image.dart';
import 'package:linkstow/features/bookmarks/presentation/widgets/bookmark_media_view.dart';
import 'package:linkstow/features/bookmarks/presentation/widgets/bookmark_page_views.dart';
import 'package:linkstow/features/settings/domain/settings_repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../unit/auth/fake_auth_repository.dart';
import '../unit/bookmarks/fakes.dart';
import '../unit/settings/fakes.dart';
import 'fake_video_player.dart';

class _Downloads implements MediaDownloader {
  final saved = <({MediaFile file, String? folder, String? title})>[];
  bool hold = false;
  bool cancelled = false;

  @override
  Future<String?> download(
    MediaFile file, {
    required String? title,
    required String? folder,
    required Future<void> cancel,
    required void Function(int received, int total) onProgress,
    required void Function() onSaving,
  }) async {
    saved.add((file: file, folder: folder, title: title));
    onProgress(1, 2);
    if (hold) {
      await cancel;
      cancelled = true;
      return null;
    }
    onSaving();
    return file.video ? 'movie.mp4' : 'photo.jpg';
  }
}

void main() {
  late FakeBookmarksRepository bookmarks;
  late InMemoryHomePreferences prefs;
  late InMemorySettings settings;

  /// [settle] off when the feed has more pages: the spinner under the list
  /// keeps turning, so it never settles.
  Future<void> pumpSignedIn(
    WidgetTester tester, {
    bool settle = true,
    List<MediaItem>? media,
    MediaDownloader? downloads,
    BookmarkPageBuilder? pageBuilder,
  }) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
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
          homePreferencesProvider.overrideWithValue(prefs),
          ...settingsOverrides(settings: settings),
          if (downloads != null) mediaDownloaderProvider.overrideWithValue(downloads),
          if (media != null)
            bookmarkMediaProvider.overrideWith((ref, link) async => media),
          // No platform web views in tests: pages are just labels.
          bookmarkPageBuilderProvider.overrideWithValue(
            pageBuilder ??
                (b, mode, {onRedditMedia}) => Center(
                  child: Text('page ${b.id} ${mode.name}'),
                ),
          ),
        ],
        child: const App(),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  setUp(() {
    bookmarks = FakeBookmarksRepository(
      pageSize: 20,
      items: {
        'all': [
          link('a'),
          link('b'),
          link('c'),
          link('z', archived: true),
        ],
      },
    );
    prefs = InMemoryHomePreferences();
    settings = InMemorySettings();
  });

  group('viewer', () {
    Bookmark mediaLinkBookmark(String url) => Bookmark(
          id: 'media',
          createdAt: DateTime.utc(2026),
          content: LinkContent(url: url, title: 'Public post'),
        );

    FakeVideoPlayer installPlayer() {
      final previous = VideoPlayerPlatform.instance;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      final player = FakeVideoPlayer();
      VideoPlayerPlatform.instance = player;
      return player;
    }

    Future<void> waitForPlayerRemoval(WidgetTester tester) async {
      expect(find.byType(VideoPlayer, skipOffstage: false), findsNothing);
      // The device player disposes asynchronously after cancelling events.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }

    testWidgets('plays only the visible video and keeps controls in full screen',
        (tester) async {
      final player = installPlayer();
      const url = 'https://example.org/video.mp4';
      bookmarks.items['all'] = [mediaLinkBookmark(url), link('b')];
      await pumpSignedIn(tester);
      expect(player.sources, isEmpty);
      await tester.tap(find.text('Public post'));
      await tester.pumpAndSettle();
      expect(player.sources.single.uri, url);
      expect(player.sources.single.httpHeaders, isEmpty);
      expect(player.playing, isTrue);

      expect(find.byTooltip('Exit full screen'), findsOneWidget);
      expect(find.byTooltip('Archive'), findsNothing);
      expect(player.sources, hasLength(1));
      await tester.tap(find.byTooltip('Mute'));
      await tester.tap(find.byTooltip('Pause'));
      await tester.pumpAndSettle();
      expect(player.volume, 0);
      expect(player.playing, isFalse);
      await tester.tap(find.byType(VideoProgressIndicator));
      await tester.pumpAndSettle();
      expect(player.position.inSeconds, closeTo(60, 1));

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Archive'), findsOneWidget);
      expect(player.sources, hasLength(1));
      await tester.tap(find.byTooltip('Play'));
      await tester.pumpAndSettle();
      await tester.fling(find.byType(VideoPlayer), const Offset(-310, 0), 1600);
      await tester.pumpAndSettle();
      expect(find.text('page b browser'), findsOneWidget);
      await waitForPlayerRemoval(tester);
      expect(player.disposed, 1);
      expect(player.playing, isFalse);
    });

    testWidgets('a playback error offers retry and the original link',
        (tester) async {
      final player = installPlayer()..fail = true;
      bookmarks.items['all'] = [mediaLinkBookmark('https://example.org/video.mp4')];
      await pumpSignedIn(tester);
      await tester.tap(find.text('Public post'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(player.sources, hasLength(2));
      await tester.tap(find.text('View original'));
      await tester.pumpAndSettle();
      expect(find.text('page media browser'), findsOneWidget);
      player.fail = false;
      await tester.tap(find.byTooltip('View'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Media'));
      await tester.pumpAndSettle();
      expect(player.playing, isTrue);
      await tester.tap(find.byTooltip('Exit full screen'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await waitForPlayerRemoval(tester);
      expect(player.playing, isFalse);
    });

    testWidgets('download can be cancelled in full screen without restarting playback',
        (tester) async {
      final player = installPlayer();
      final downloads = _Downloads()..hold = true;
      const url = 'https://example.org/movie.mp4';
      bookmarks.items['all'] = [mediaLinkBookmark(url)];
      await pumpSignedIn(tester, downloads: downloads);
      await tester.tap(find.text('Public post'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Download'));
      await tester.pumpAndSettle();
      expect(find.text('50%'), findsOneWidget);
      expect(downloads.saved.single.folder, isNull);
      expect(downloads.saved.single.file.url.toString(), url);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(downloads.cancelled, isTrue);
      expect(player.playing, isTrue);
      expect(player.sources, hasLength(1));
      await tester.tap(find.byTooltip('Exit full screen'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Download'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await waitForPlayerRemoval(tester);
    });

    Future<MediaItem> testPhoto(WidgetTester tester, String name) async {
      final uri = Uri.parse('https://example.org/$name.jpg');
      final image = await tester.runAsync(() => createTestImage());
      imageCache.putIfAbsent(
        CachedNetworkImageProvider(uri.toString()),
        () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image!))),
      );
      return MediaItem(MediaKind.photo, uri);
    }

    testWidgets('a single photo only swipes to a bookmark outside full screen',
        (tester) async {
      final photo = await testPhoto(tester, 'single');
      bookmarks.items['all'] = [
        mediaLinkBookmark(photo.url.toString()),
        link('b'),
      ];
      await pumpSignedIn(tester);
      await tester.tap(find.text('Public post'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Full screen'));
      await tester.pumpAndSettle();
      await tester.fling(find.byType(InteractiveViewer), const Offset(-310, 0), 1600);
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byTooltip('Exit full screen'));
      await tester.pumpAndSettle();
      await tester.fling(find.byType(InteractiveViewer), const Offset(-310, 0), 1600);
      await tester.pumpAndSettle();
      expect(find.text('page b browser'), findsOneWidget);
    });

    testWidgets('gallery pages swipe within their bookmark and zoom',
        (tester) async {
      final photos = [await testPhoto(tester, 'a'), await testPhoto(tester, 'b')];
      bookmarks.items['all'] = [
        mediaLinkBookmark('https://reddit.com/gallery/abc'),
        link('b'),
      ];
      await pumpSignedIn(tester, media: photos);
      await tester.tap(find.text('Public post'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.fling(find.byType(InteractiveViewer), const Offset(-310, 0), 1600);
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.text('Public post'), findsOneWidget);
      await tester.tap(find.byTooltip('Previous item'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);

      final center = tester.getCenter(find.byType(InteractiveViewer));
      // A quick swipe on Android can move past both the scale and the drag
      // thresholds in a single frame. A slower drag should work as well.
      Future<void> swipe(double dx, int milliseconds) async {
        await tester.timedDragFrom(
          center - Offset(dx / 2, 0),
          Offset(dx, 12),
          Duration(milliseconds: milliseconds),
          frequency: 40,
        );
        await tester.pumpAndSettle();
      }

      await swipe(-300, 150);
      expect(find.text('2 / 2'), findsOneWidget);
      await swipe(300, 650);
      expect(find.text('1 / 2'), findsOneWidget);

      final left = await tester.startGesture(center - const Offset(0, 30));
      final right = await tester.startGesture(center + const Offset(0, 30));
      for (var distance = 40.0; distance <= 90; distance += 10) {
        await left.moveTo(center - Offset(0, distance));
        await right.moveTo(center + Offset(0, distance));
        await tester.pump();
      }
      await left.up();
      await right.up();
      await tester.pumpAndSettle();
      final image = tester.renderObject<RenderBox>(find.byType(BookmarkImage));
      expect(image.getTransformTo(null).getMaxScaleOnAxis(), greaterThan(1));
      final before = image.localToGlobal(Offset.zero);
      await swipe(-300, 650);
      expect(find.text('1 / 2'), findsOneWidget);
      expect(image.localToGlobal(Offset.zero).dx, lessThan(before.dx));
    });

    testWidgets('a mixed gallery plays only the current video', (tester) async {
      final player = installPlayer();
      bookmarks.items['all'] = [
        mediaLinkBookmark('https://instagram.com/p/abc/'),
        link('b'),
      ];
      final photo = await testPhoto(tester, 'photo');
      await pumpSignedIn(tester, media: [
        photo,
        MediaItem(MediaKind.video, Uri.parse('https://example.org/movie.mp4')),
      ]);
      await tester.tap(find.text('Public post'));
      await tester.pumpAndSettle();
      expect(player.sources, isEmpty);
      await tester.fling(find.byType(InteractiveViewer), const Offset(-310, 0), 1600);
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      expect(player.playing, isTrue);
      await tester.fling(find.byType(VideoPlayer), const Offset(310, 0), 1600);
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      await waitForPlayerRemoval(tester);
      expect(player.playing, isFalse);
    });

    testWidgets('download follows the current gallery item and uses the selected folder',
        (tester) async {
      final downloads = _Downloads();
      settings.downloads = const DownloadPreferences(
        folder: (id: 'tree1', name: 'Photos'),
        askEveryTime: false,
      );
      final photos = [await testPhoto(tester, 'first'), await testPhoto(tester, 'second')];
      bookmarks.items['all'] = [mediaLinkBookmark('https://reddit.com/gallery/abc')];
      await pumpSignedIn(tester, media: photos, downloads: downloads);
      await tester.tap(find.text('Public post'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next item'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('View'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Media'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Full screen'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Download'));
      await tester.pumpAndSettle();
      expect(downloads.saved.single.file.url, photos.last.url);
      expect(downloads.saved.single.folder, 'tree1');
      expect(downloads.saved.single.title, 'Public post - 2');
      expect(find.text('Saved photo.jpg'), findsOneWidget);
      await tester.tap(find.byTooltip('Previous item'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Download'));
      await tester.pumpAndSettle();
      expect(downloads.saved.last.file.url, photos.first.url);
    });

    testWidgets('a Reddit post can supply video when the public lookup fails',
        (tester) async {
      final player = installPlayer();
      bookmarks.items['all'] = [
        mediaLinkBookmark('https://reddit.com/r/test/s/abc'),
      ];
      ValueChanged<List<MediaItem>>? found;
      await pumpSignedIn(
        tester,
        media: [],
        pageBuilder: (bookmark, mode, {onRedditMedia}) {
          found = onRedditMedia;
          return const Text('original post');
        },
      );
      await tester.tap(find.text('Public post'));
      await tester.pumpAndSettle();
      final stream = Uri.parse('https://v.redd.it/abc/HLSPlaylist.m3u8');
      found!([MediaItem(MediaKind.video, stream)]);
      await tester.pumpAndSettle();
      expect(player.sources.single.uri, stream.toString());
      expect(player.playing, isTrue);
      expect(find.byTooltip('Download'), findsNothing);
      await tester.tap(find.byTooltip('Exit full screen'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('View'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Browser'));
      await tester.pumpAndSettle();
      expect(find.text('original post'), findsOneWidget);
      expect(found, isNull);
      await waitForPlayerRemoval(tester);
      expect(player.playing, isFalse);
    });

    testWidgets('Reader avoids loading videos until Media is chosen',
        (tester) async {
      final player = installPlayer();
      settings.viewerMode = ViewerMode.reader;
      bookmarks.items['all'] = [mediaLinkBookmark('https://example.org/video.mp4')];
      await pumpSignedIn(tester);
      await tester.tap(find.text('Public post'));
      await tester.pumpAndSettle();
      expect(find.text('page media reader'), findsOneWidget);
      expect(find.byTooltip('Download'), findsNothing);
      expect(player.sources, isEmpty);
      await tester.tap(find.byTooltip('View'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Media'));
      await tester.pumpAndSettle();
      expect(player.playing, isTrue);
      expect(settings.viewerMode, ViewerMode.reader);
      await tester.tap(find.byTooltip('Exit full screen'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await waitForPlayerRemoval(tester);
    });

    testWidgets('a non-media Reddit post and Reader preference use ordinary pages',
        (tester) async {
      bookmarks.items['all'] = [mediaLinkBookmark('https://reddit.com/comments/abc')];
      await pumpSignedIn(tester, media: []);
      await tester.tap(find.text('Public post'));
      await tester.pumpAndSettle();
      expect(find.text('page media browser'), findsOneWidget);
      expect(find.byType(BookmarkMediaView), findsNothing);
      await tester.tap(find.byTooltip('View'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reader'));
      await tester.pumpAndSettle();
      expect(find.text('page media reader'), findsOneWidget);
      expect(settings.viewerMode, ViewerMode.reader);
    });

    Future<void> openFirst(WidgetTester tester) async {
      await pumpSignedIn(tester);
      await tester.tap(find.text('Article a'));
      await tester.pumpAndSettle();
      expect(find.text('page a browser'), findsOneWidget);
    }

    testWidgets('swipes to the next and previous bookmark', (tester) async {
      await openFirst(tester);

      await tester.fling(find.text('page a browser'), const Offset(-250, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.text('page b browser'), findsOneWidget);
      expect(find.text('Article b'), findsOneWidget); // title bar

      await tester.fling(find.text('page b browser'), const Offset(250, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.text('page a browser'), findsOneWidget);
    });

    testWidgets('archive hides it and shows the next; undo brings it back',
        (tester) async {
      await openFirst(tester);

      await tester.tap(find.byTooltip('Archive'));
      await tester.pumpAndSettle();
      expect(find.text('page b browser'), findsOneWidget);
      expect(find.text('Archived'), findsOneWidget);
      expect(bookmarks.items['all']!.first.archived, isTrue);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('page a browser'), findsOneWidget);
      expect(bookmarks.items['all']!.first.archived, isFalse);
    });

    testWidgets('archiving past the loaded ones goes on to the next page, '
        'and closes only at the real end', (tester) async {
      bookmarks = FakeBookmarksRepository(
        pageSize: 2,
        items: {
          'all': [link('a'), link('b'), link('c')],
        },
      );
      await pumpSignedIn(tester, settle: false);
      await tester.tap(find.text('Article a'));
      await tester.pumpAndSettle(); // home, spinner and all, is covered now

      for (final next in ['b', 'c']) {
        await tester.tap(find.byTooltip('Archive'));
        await tester.pumpAndSettle();
        expect(find.text('page $next browser'), findsOneWidget);
      }
      await tester.tap(find.byTooltip('Archive'));
      await tester.pumpAndSettle();

      expect(find.byType(PageView), findsNothing); // back home
      expect(find.text('No bookmarks yet'), findsOneWidget);
      expect(bookmarks.items['all']!.every((b) => b.archived), isTrue);
    });

    testWidgets('waits on a loading page when the next ones are slow',
        (tester) async {
      bookmarks = FakeBookmarksRepository(
        pageSize: 1,
        items: {
          'all': [link('a'), link('b')],
        },
      )..holdNextPages = Completer<void>();
      await pumpSignedIn(tester, settle: false);
      await tester.tap(find.text('Article a'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1)); // route transition

      await tester.tap(find.byTooltip('Archive'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Loading more…'), findsOneWidget);
      expect(find.byTooltip('Archive'), findsNothing); // no toolbar

      bookmarks.holdNextPages!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('page b browser'), findsOneWidget);
      expect(find.text('Loading more…'), findsNothing);
    });

    testWidgets('with archived shown, archive keeps the page', (tester) async {
      prefs.showArchived = true;
      await openFirst(tester);

      await tester.tap(find.byTooltip('Archive'));
      await tester.pumpAndSettle();
      expect(find.text('page a browser'), findsOneWidget);
      expect(find.byTooltip('Unarchive'), findsOneWidget);
    });

    testWidgets('favorite toggles; delete asks and moves on', (tester) async {
      await openFirst(tester);

      await tester.tap(find.byTooltip('Favorite'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Unfavorite'), findsOneWidget);

      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('page b browser'), findsOneWidget);
      // The server delete waits until Undo is no longer offered.
      expect(bookmarks.deleted, isEmpty);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(bookmarks.deleted, ['a']);
    });

    testWidgets('title menu switches to reader and remembers it',
        (tester) async {
      await openFirst(tester);
      await tester.tap(find.byTooltip('View'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reader'));
      await tester.pumpAndSettle();
      expect(find.text('page a reader'), findsOneWidget);
      expect(settings.viewerMode, ViewerMode.reader);
    });
  });

  group('card swipes', () {
    testWidgets('right archives (with undo), left favorites', (tester) async {
      await pumpSignedIn(tester);

      await tester.drag(find.text('Article a'), const Offset(500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Article a'), findsNothing);
      expect(find.text('Archived'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Article a'), findsOneWidget);

      await tester.drag(find.text('Article b'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Article b'), findsOneWidget); // springs back
      expect(bookmarks.items['all']![1].favourited, isTrue);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget); // card badge
    });

    testWidgets('delete asks first; cancel keeps the card', (tester) async {
      settings.swipeLeft = SwipeAction.delete;
      await pumpSignedIn(tester);

      await tester.drag(find.text('Article c'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Article c'), findsOneWidget);
      expect(bookmarks.deleted, isEmpty);

      await tester.drag(find.text('Article c'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Article c'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(bookmarks.deleted, ['c']);
    });

    testWidgets('undo a delete: nothing is deleted on the server',
        (tester) async {
      settings
        ..swipeLeft = SwipeAction.delete
        ..confirmDelete = false; // no question asked
      await pumpSignedIn(tester);

      await tester.drag(find.text('Article c'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Article c'), findsNothing);
      expect(find.text('Deleted'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('Article c'), findsOneWidget);
      expect(bookmarks.deleted, isEmpty);
    });

    testWidgets('favorite has undo too', (tester) async {
      await pumpSignedIn(tester);
      await tester.drag(find.text('Article b'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Added to favorites'), findsOneWidget);
      expect(bookmarks.items['all']![1].favourited, isTrue);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(bookmarks.items['all']![1].favourited, isFalse);
    });

    testWidgets('cards show every tag', (tester) async {
      bookmarks.items['all'] = [
        link('t').copyWith(
          tags: [
            for (var i = 0; i < 9; i++)
              BookmarkTag(id: 't$i', name: 'tag$i'),
          ],
        ),
      ];
      await pumpSignedIn(tester);
      for (var i = 0; i < 9; i++) {
        expect(find.text('#tag$i'), findsOneWidget);
      }
    });
  });

  testWidgets('the list picker explains a duplicate and leaves the row unchecked',
      (tester) async {
    bookmarks.lists = const [BookmarkList(id: 'L', name: 'Later', icon: '📋')];
    bookmarks.items['list:L'] = [link('copy', url: 'https://example.com/a')];
    await pumpSignedIn(tester);
    await tester.tap(find.text('Article a'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Lists'));
    await tester.pumpAndSettle();
    final row = find.widgetWithText(CheckboxListTile, '📋  Later');
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(row).value, isFalse);
    expect(find.textContaining('same tags'), findsOneWidget);
    expect(bookmarks.listMembership, isEmpty);
  });

  testWidgets('the lists sheet makes a new list with the bookmark in it',
      (tester) async {
    await pumpSignedIn(tester);
    await tester.tap(find.text('Article a'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Lists')); // the viewer's toolbar
    await tester.pumpAndSettle();
    expect(find.text('Add to lists'), findsOneWidget);

    await tester.tap(find.text('New list'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Later');
    await tester.tap(find.text('Create list'));
    await tester.pumpAndSettle();

    final list = bookmarks.lists.single;
    expect(list.name, 'Later');
    expect(bookmarks.listMembership['a'], {list.id});
    final row = find.widgetWithText(CheckboxListTile, '📋  Later');
    expect(tester.widget<CheckboxListTile>(row).value, isTrue);
  });

  testWidgets('drawer creates a list and a tag', (tester) async {
    await pumpSignedIn(tester);
    await tester.tap(find.byTooltip('Lists'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add list'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Later');
    await tester.tap(find.text('Create list'));
    await tester.pumpAndSettle();
    expect(bookmarks.lists.single.name, 'Later');
    expect(find.text('Later'), findsOneWidget); // now in the drawer

    await tester.tap(find.text('Add tag'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Tag name'), '#rust');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(bookmarks.tags.single.name, 'rust');
    expect(find.text('rust'), findsOneWidget);
  });

  testWidgets('a smart list needs a query', (tester) async {
    await pumpSignedIn(tester);
    await tester.tap(find.byTooltip('Lists'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add list'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Recent');
    await tester.tap(find.text('Smart'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create list'));
    await tester.pumpAndSettle();
    expect(find.text('A smart list needs a search query.'), findsOneWidget);
    expect(bookmarks.lists, isEmpty);
  });

  testWidgets('Tags section shows even when there are no tags',
      (tester) async {
    await pumpSignedIn(tester);
    await tester.tap(find.byTooltip('Lists'));
    await tester.pumpAndSettle();
    expect(find.text('TAGS'), findsOneWidget);
    expect(find.text('No tags yet.'), findsOneWidget);
  });
}
