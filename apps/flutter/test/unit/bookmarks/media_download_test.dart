import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/core/error/failure.dart';
import 'package:linkstow/features/bookmarks/data/repositories/media_downloader_impl.dart';
import 'package:linkstow/features/bookmarks/data/repositories/youtube_download.dart';
import 'package:linkstow/features/bookmarks/domain/media_link.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import 'fakes.dart';

const _videoId = 'M7lc1UVf-VE';

class _YouTubeStreams extends Fake implements yt.StreamClient {
  final available = <yt.StreamInfo>[];
  final requested = <int>[];
  final data = <int, List<int>>{};
  int closed = 0;
  bool unavailable = false;

  @override
  Future<yt.StreamManifest> getManifest(
    dynamic videoId, {
    bool fullManifest = false,
    List<yt.YoutubeApiClient>? ytClients,
    bool requireWatchPage = true,
  }) async {
    expect(videoId, _videoId);
    if (unavailable) throw yt.YoutubeExplodeException('Unavailable');
    return yt.StreamManifest(available);
  }

  @override
  Stream<List<int>> get(yt.StreamInfo streamInfo) async* {
    requested.add(streamInfo.tag);
    final bytes = data[streamInfo.tag]!;
    yield bytes.sublist(0, 4);
    yield bytes.sublist(4);
  }

  void add(
    int tag,
    List<int> bytes, {
    String id = _videoId,
    String host = 'cdn.googlevideo.com',
  }) {
    data[tag] = bytes;
    final info = {
      'videoId': {'value': id},
      'tag': tag,
      'url': 'https://$host/videoplayback',
      'container': {'name': 'mp4'},
      'size': {'totalBytes': bytes.length},
      'bitrate': {'bitsPerSecond': 100000},
      'qualityLabel': '360p',
      'videoQuality': 'medium360',
      'videoResolution': {'width': 640, 'height': 360},
      'framerate': {'framesPerSecond': 30},
      'videoCodec': 'avc1.42001E',
      'audioCodec': 'mp4a.40.2',
      'codec': tag == 140 ? 'audio/mp4' : 'video/mp4',
      'fragments': [],
    };
    available.add(switch (tag) {
      140 => yt.AudioOnlyStreamInfo.fromJson(info),
      136 => yt.VideoOnlyStreamInfo.fromJson(info),
      _ => yt.MuxedStreamInfo.fromJson(info),
    });
  }
}

class _Server implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  late List<int> bytes;
  int? length;
  int status = 200;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody(
      Stream.fromIterable([
        Uint8List.fromList(bytes.take(4).toList()),
        Uint8List.fromList(bytes.skip(4).toList()),
      ]),
      status,
      headers: {
        'content-length': ['${length ?? bytes.length}'],
        'content-type': ['application/octet-stream'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.byarchitect.linkstow/downloads');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final video = MediaFile.network(
    Uri.parse('https://cdn.example/movie.mp4?id=7'),
    video: true,
  );
  final movie = '\x00\x00\x00\x18ftypisom\x00\x00\x00\x01'.codeUnits;
  final image = '\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR'.codeUnits;
  late _Server server;
  late _YouTubeStreams youtube;
  late MediaDownloaderImpl downloader;
  late Completer<void> cancel;
  late List<(int, int)> progress;
  late List<MethodCall> saves;

  setUp(() {
    server = _Server()..bytes = movie;
    youtube = _YouTubeStreams();
    downloader = MediaDownloaderImpl(
      FakeBookmarksRepository(),
      adapter: server,
      openYouTube: () => YouTubeDownload(youtube, () => youtube.closed++),
    );
    progress = [];
    saves = [];
    cancel = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'save');
      saves.add(call);
      final file = File(call.arguments['path'] as String);
      expect(await file.readAsBytes(), server.bytes);
      return file.uri.pathSegments.last;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    downloader.close();
    for (final save in saves) {
      expect(
        File(save.arguments['path'] as String).parent.existsSync(),
        isFalse,
      );
    }
  });

  Future<String?> download(MediaFile file, {String? folder, String? title}) =>
      downloader.download(
        file,
        title: title,
        folder: folder,
        cancel: cancel.future,
        onProgress: (received, total) => progress.add((received, total)),
        onSaving: () {},
      );

  test(
    'direct downloads stream to disk and omit private URL data from names',
    () async {
      expect(await download(video, title: video.url.toString()), 'movie.mp4');
      expect(progress, [(4, movie.length), (movie.length, movie.length)]);
      expect(saves.single.arguments['mimeType'], 'video/mp4');
      expect(saves.single.arguments['folder'], isNull);
      final request = server.requests.single;
      expect(request.uri, video.url);
      expect(request.headers, isNot(contains('Authorization')));
      expect(request.headers, isNot(contains('Cookie')));
    },
  );

  test('server files use a new signed URL and their real file type', () async {
    server.bytes = image;
    final name = await download(
      const MediaFile.asset('saved', video: false),
      title: '../Dogs: photo.jpg',
      folder: 'tree1',
    );
    expect(name, '_Dogs_ photo.png');
    expect(saves.single.arguments['folder'], 'tree1');
    expect(saves.single.arguments['mimeType'], 'image/png');
    final request = server.requests.single;
    expect(
      request.uri.toString(),
      'https://keep.example.com/api/public/assets/saved?token=t',
    );
    expect(request.headers, isNot(contains('Authorization')));
  });

  group('YouTube downloads', () {
    const file = MediaFile.youtube(_videoId);

    test(
      'prefers a complete file and saves it with the selected folder',
      () async {
        youtube
          ..add(136, movie)
          ..add(18, movie)
          ..add(140, movie);
        expect(
          await download(file, folder: 'tree1', title: 'My clip'),
          'My clip.mp4',
        );
        expect(youtube.requested, [18]);
        expect(youtube.closed, 1);
        expect(server.requests, isEmpty);
        expect(progress.last, (movie.length, movie.length));
        expect(saves.single.arguments['folder'], 'tree1');
        expect(saves.single.arguments['mimeType'], 'video/mp4');
      },
    );

    test(
      'combines picture and sound before presenting the file picker',
      () async {
        final audio = 'audio samples'.codeUnits;
        youtube
          ..add(136, movie)
          ..add(140, audio);
        final calls = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          File part(String key) => File(call.arguments[key] as String);
          if (call.method == 'combineTracks') {
            expect(await part('video').readAsBytes(), movie);
            expect(await part('audio').readAsBytes(), audio);
            await part('output').writeAsBytes(movie);
            return null;
          }
          saves.add(call);
          expect(await part('path').readAsBytes(), movie);
          return part('path').uri.pathSegments.last;
        });
        expect(await download(file), '$_videoId.mp4');
        expect(calls, ['combineTracks', 'save']);
        expect(youtube.requested, [136, 140]);
        expect(youtube.closed, 1);
        final total = movie.length + audio.length;
        expect(progress.last, (total, total));
      },
    );

    test(
      'rejects unrelated files, silent video and unavailable streams',
      () async {
        youtube
          ..add(18, movie, id: 'anotherId00')
          ..add(18, movie, host: 'googlevideo.com.example.com')
          ..add(136, movie);
        await expectLater(download(file), throwsA(isA<NotFoundFailure>()));
        youtube.unavailable = true;
        await expectLater(download(file), throwsA(isA<NotFoundFailure>()));
        expect(youtube.requested, isEmpty);
        expect(youtube.closed, 2);
        expect(saves, isEmpty);
      },
    );

    test('never saves partial transfers or an HTML response', () async {
      youtube.add(18, movie);
      youtube.data[18] = movie.sublist(0, movie.length - 1);
      await expectLater(download(file), throwsA(isA<NetworkFailure>()));
      youtube.data[18] = '<html>bad</html>'.codeUnits;
      await expectLater(download(file), throwsA(isA<UnknownFailure>()));
      expect(saves, isEmpty);
    });

    test('cancel stops before the second track or the picker', () async {
      youtube
        ..add(136, movie)
        ..add(140, movie);
      final result = await downloader.download(
        file,
        title: null,
        folder: null,
        cancel: cancel.future,
        onProgress: (_, _) {
          if (!cancel.isCompleted) cancel.complete();
        },
        onSaving: () => fail('Cancelled download reached storage'),
      );
      expect(result, isNull);
      expect(youtube.closed, 1);
      expect(youtube.requested, [136]);
      expect(saves, isEmpty);
    });
  });

  test('phone photos retain the file type and cannot be saved as video', () async {
    for (final (brand, extension) in [('heic', 'heic'), ('mif1', 'heif')]) {
      server.bytes = '\x00\x00\x00\x18ftyp$brand\x00\x00\x00\x01'.codeUnits;
      final photo = MediaFile.network(
        Uri.parse('https://example.org/camera.$extension'),
        video: false,
      );
      expect(await download(photo), 'camera.$extension');
      expect(saves.last.arguments['mimeType'], 'image/$extension');
      await expectLater(download(video), throwsA(isA<Failure>()));
    }
    expect(saves, hasLength(2));
  });

  test('linked and uploaded PDFs are validated before saving', () async {
    final url = Uri.parse('https://example.org/paper.pdf?link=temporary');
    server.bytes = '%PDF-1.7\nexample\n%%EOF'.codeUnits;
    expect(await download(MediaFile.pdfLink(url)), 'paper.pdf');
    expect(server.requests.single.uri, url);
    expect(saves.single.arguments['mimeType'], 'application/pdf');
    expect(await download(const MediaFile.pdfAsset('print')), 'Document.pdf');
    expect(server.requests.last.uri.path, '/api/public/assets/print');
    for (final invalid in [movie, image, '<html>Sign in</html>'.codeUnits]) {
      server.bytes = invalid;
      await expectLater(
        download(MediaFile.pdfLink(url)),
        throwsA(isA<Failure>()),
      );
    }
    expect(saves, hasLength(2));
  });

  test('a lost folder grant opens Save As for the same file, which can be cancelled', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      saves.add(call);
      if (saves.length == 1) {
        throw PlatformException(code: 'folder_unavailable');
      }
      return null;
    });
    expect(await download(video, folder: 'old'), isNull);
    expect(server.requests, hasLength(1));
    expect(saves.map((s) => s.arguments['folder']), ['old', null]);
    expect(saves.first.arguments['path'], saves.last.arguments['path']);
  });

  test(
    'rejects login pages, playlists, covers and incomplete responses',
    () async {
      for (final invalid in [
        '<html>please sign in</html>'.codeUnits,
        '#EXTM3U\n#EXT-X-STREAM-INF:'.codeUnits,
        image,
        <int>[],
      ]) {
        server.bytes = invalid;
        await expectLater(download(video), throwsA(isA<Failure>()));
      }
      server.bytes = movie;
      server.length = 5000;
      await expectLater(download(video), throwsA(isA<NetworkFailure>()));
      server.status = 404;
      await expectLater(download(video), throwsA(isA<NetworkFailure>()));
      expect(saves, isEmpty);
    },
  );

  test('cancelling an active transfer never opens the picker', () async {
    final result = await downloader.download(
      video,
      title: null,
      folder: null,
      cancel: cancel.future,
      onProgress: (_, _) {
        if (!cancel.isCompleted) cancel.complete();
      },
      onSaving: () => fail('Cancelled transfer reached storage'),
    );
    expect(result, isNull);
    expect(saves, isEmpty);
  });
}
