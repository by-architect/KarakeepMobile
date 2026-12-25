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

      // Bound metadata reads, including unexpected responses to short links.
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in body.stream) {
        if (bytes.length + chunk.length > 2 * 1024 * 1024) return const [];
        bytes.add(chunk);
      }
      final page = utf8.decode(bytes.takeBytes(), allowMalformed: true);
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
