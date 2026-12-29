import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../../core/error/failure.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/media_link.dart';
import '../../domain/repositories/bookmarks_repository.dart';
import '../../domain/repositories/media_repository.dart';
import '../mappers/post_media.dart';

/// One lookup per open bookmark. Public requests have their own client and
/// never receive the Karakeep session or custom proxy headers.
class MediaRepositoryImpl implements MediaRepository {
  MediaRepositoryImpl(this._bookmarks, {HttpClientAdapter? adapter}) {
    if (adapter != null) _public.httpClientAdapter = adapter;
  }

  final BookmarksRepository _bookmarks;
  final _public = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 8),
      followRedirects: false,
      validateStatus: (status) =>
          status != null && status >= 200 && status < 400,
      responseType: ResponseType.stream,
    ),
  );

  void close() => _public.close(force: true);

  @override
  Future<MediaFile?> findDownload(
    Bookmark bookmark, {
    MediaItem? item,
    required bool inGallery,
  }) async {
    final direct = item?.download;
    if (direct != null) return direct;
    // A background job can finish saving the video while the feed is open.
    // Never substitute a whole-post attachment for one item in a carousel.
    if (!inGallery) {
      try {
        final fresh = await _bookmarks.getBookmark(bookmark.id);
        if (fresh.content case LinkContent(:final videoAssetId?)
            when fresh.id == bookmark.id &&
                fresh.url == bookmark.url &&
                videoAssetId.isNotEmpty) {
          return MediaFile.asset(videoAssetId, video: true);
        }
      } on Failure {
        // Public media can still be available while the server is offline.
      }
    }
    final source = item?.url ?? webUri(bookmark.url);
    if (source == null) return null;
    // The Facebook player can still work when the first metadata request
    // failed. Retry its public endpoint when the user asks for the file.
    if (item?.kind == MediaKind.player &&
        source.isScheme('https') &&
        source.authority == 'www.facebook.com' &&
        source.path == '/plugins/video.php') {
      final files = await _resolve((
        source: MediaSource.facebookVideo,
        url: source,
      ), redirects: 2);
      return files.firstOrNull?.download;
    }
    final target = mediaLink(source.toString());
    if (target == null) return null;
    final stream = target.url;
    if (target.source == MediaSource.youtube && !inGallery) {
      return MediaFile.youtube(stream.pathSegments.last);
    }
    if (stream.isScheme('https') && stream.authority == 'v.redd.it') {
      final id = RegExp(
        r'^/([a-zA-Z0-9]+)/(?:HLSPlaylist\.m3u8|DASHPlaylist\.mpd)$',
      ).firstMatch(stream.path)?[1];
      if (id != null) {
        try {
          final manifest = Uri.https(stream.host, '/$id/DASHPlaylist.mpd');
          final response = await _public.getUri<ResponseBody>(manifest);
          final body = await _readMetadata(response.data!);
          if (response.statusCode != 200 || body == null) return null;
          final file = PostMedia.redditVideoFile(body, id);
          return file == null ? null : MediaFile.videoFile(file);
        } on DioException {
          return null;
        }
      }
    }
    if (target.source == MediaSource.reel) {
      final url = target.url;
      final id = url.pathSegments[1];
      final post = url.host == 'www.instagram.com'
          ? 'https://www.instagram.com/p/$id/'
          : 'https://www.facebook.com/watch/?v=$id';
      final files = await _resolve(mediaLink(post)!, redirects: 2);
      // Ignore thumbnails, page URLs and other items in a multi-item post.
      if (files.length == 1 && files.single.kind == MediaKind.video) {
        return files.single.download;
      }
      return null;
    }
    if (item == null && !inGallery) {
      final files = await _resolve(target, redirects: 2);
      return files.firstOrNull?.download;
    }
    return null;
  }

  // Bound metadata reads, including unexpected responses to short links.
  Future<String?> _readMetadata(ResponseBody body) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in body.stream) {
      if (bytes.length + chunk.length > 2 * 1024 * 1024) return null;
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }

  @override
  Future<List<MediaItem>> resolve(LinkContent link) async {
    final asset = link.videoAssetId;
    if (asset != null && asset.isNotEmpty) {
      try {
        final url = webUri(await _bookmarks.openableAssetUrl(asset));
        if (url != null) {
          return [MediaItem(MediaKind.video, url, assetId: asset)];
        }
      } on Failure {
        // The original post may still work if the saved file is gone.
      }
    }
    final target = mediaLink(link.url);
    if (target == null) return const [];
    return _resolve(target, redirects: 3);
  }

  Future<List<MediaItem>> _resolve(
    MediaLink target, {
    required int redirects,
  }) async {
    final (:source, :url) = target;
    switch (source) {
      case MediaSource.video:
        return [MediaItem(MediaKind.video, url)];
      case MediaSource.photo:
        return [MediaItem(MediaKind.photo, url)];
      case MediaSource.youtube:
        return [MediaItem(MediaKind.player, url)];
      case MediaSource.reel:
        return [MediaItem(MediaKind.webVideo, url)];
      default:
        break;
    }

    try {
      final response = await _public.getUri<ResponseBody>(url);
      final body = response.data!;
      if (response.statusCode! >= 300) {
        await body.stream.listen(null).cancel();
        final location = response.headers.value('location');
        if (location == null || redirects == 0) return const [];
        // Reclassify share redirects. Don't fetch an arbitrary destination.
        final next = mediaLink(url.resolve(location).toString());
        if (next == null || next == target) return const [];
        return await _resolve(next, redirects: redirects - 1);
      }

      final page = await _readMetadata(body);
      if (page == null) return const [];
      switch (source) {
        case MediaSource.reddit:
          return PostMedia.reddit(page);
        case MediaSource.instagram:
          return PostMedia.instagram(page);
        case MediaSource.facebookPhoto:
          return PostMedia.facebook(page, video: false);
        case MediaSource.facebookVideo:
          final items = PostMedia.facebook(page, video: true);
          if (items.isNotEmpty) return items;
          break;
        case MediaSource.share:
          final next = PostMedia.sharedLink(page);
          if (redirects == 0 || next == null || next == target) return const [];
          return await _resolve(next, redirects: redirects - 1);
        default:
          return const [];
      }
    } on DioException {
      // A provider may decline metadata requests but allow its own player.
    } on FormatException {
      // Broken redirect or post data.
    }
    if (source == MediaSource.facebookVideo) {
      return [MediaItem(MediaKind.player, url)];
    }
    return const [];
  }
}
