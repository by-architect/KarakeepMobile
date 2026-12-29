import 'dart:io';

import 'package:dio/dio.dart';

import '../../../../core/downloads/download_storage.dart';
import '../../../../core/error/failure.dart';
import '../../domain/media_link.dart';
import '../../domain/repositories/bookmarks_repository.dart';
import '../../domain/repositories/media_repository.dart';
import 'youtube_download.dart';

class MediaDownloaderImpl implements MediaDownloader {
  MediaDownloaderImpl(
    this._bookmarks, {
    HttpClientAdapter? adapter,
    this.openYouTube = YouTubeDownload.open,
  }) {
    if (adapter != null) _public.httpClientAdapter = adapter;
  }

  final BookmarksRepository _bookmarks;
  final YouTubeDownload Function() openYouTube;

  // Never attach Karakeep credentials, including on redirects to a CDN.
  final _public = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 30),
      receiveDataWhenStatusError: false,
      validateStatus: (status) => status == 200,
    ),
  );

  void close() => _public.close(force: true);

  @override
  Future<String?> download(
    MediaFile file, {
    required String? title,
    required String? folder,
    required Future<void> cancel,
    required void Function(int received, int total) onProgress,
    required void Function() onSaving,
  }) async {
    final token = CancelToken();
    cancel.then((_) => token.cancel());
    Directory? temp;
    try {
      // Stream to a private file. The platform only sees a complete download
      // and can copy it to a document provider without buffering it in Dart.
      temp = await Directory.systemTemp.createTemp('linkstow-');
      if (token.isCancelled) return null;
      final nameInProgress = file.youtubeId == null
          ? 'download.part'
          : '.download.mp4';
      final part = File('${temp.path}/$nameInProgress');
      if (file.youtubeId case final id?) {
        await openYouTube().write(id, part, token, onProgress);
      } else {
        final url =
            file.url ??
            webUri(await _bookmarks.openableAssetUrl(file.assetId!));
        if (url == null) {
          throw const NotFoundFailure('Couldn’t open this file.');
        }
        if (token.isCancelled) return null;
        final response = await _public.downloadUri(
          url,
          part.path,
          cancelToken: token,
          onReceiveProgress: onProgress,
        );
        final expected = int.tryParse(
          response.headers.value('content-length') ?? '',
        );
        if (expected != null &&
            response.headers.value('content-encoding') == null &&
            await part.length() != expected) {
          throw const NetworkFailure('Download incomplete. Try again.');
        }
      }
      if (token.isCancelled) return null;
      final (type, extension) = await _fileType(
        part,
        video: file.video,
        pdf: file.pdf,
      );
      final name = _fileName(title, file, extension);
      final ready = await part.rename('${temp.path}/$name');
      if (token.isCancelled) return null;
      onSaving();
      return await DownloadStorage.save(
        path: ready.path,
        mimeType: type,
        folder: folder,
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) return null;
      throw const NetworkFailure(
        'Couldn’t download the file. Check your connection and try again.',
      );
    } on Failure {
      rethrow;
    } on Exception {
      throw const UnknownFailure(
        'Couldn’t save the file. Check the folder and available space.',
      );
    } finally {
      if (temp != null) {
        try {
          await temp.delete(recursive: true);
        } on FileSystemException {
          // The system can evict temporary files independently.
        }
      }
    }
  }

  // Some media URLs return a sign-in page, playlist or poster even with HTTP
  // 200. Only publish a recognizable photo or video of the requested kind.
  static Future<(String, String)> _fileType(
    File file, {
    required bool video,
    required bool pdf,
  }) async {
    final input = await file.open();
    final String head;
    try {
      head = String.fromCharCodes(await input.read(32));
    } finally {
      await input.close();
    }
    if (head.length < 12) {
      throw const UnknownFailure('The downloaded file is incomplete.');
    }
    if (pdf) {
      if (head.startsWith('%PDF-')) return ('application/pdf', 'pdf');
      throw const UnknownFailure('This site didn’t provide a PDF file.');
    }
    if (head.startsWith('ftyp', 4)) {
      if (head.startsWith('avif', 8) || head.startsWith('avis', 8)) {
        if (!video) return ('image/avif', 'avif');
      } else if (head.startsWith('hei', 8)) {
        if (!video) return ('image/heic', 'heic');
      } else if (head.startsWith('mif1', 8)) {
        if (!video) return ('image/heif', 'heif');
      } else if (video) {
        if (head.startsWith('qt  ', 8)) return ('video/quicktime', 'mov');
        return ('video/mp4', 'mp4');
      }
    }
    if (video) {
      if (head.startsWith('\x1a\x45\xdf\xa3')) return ('video/webm', 'webm');
      if (head.startsWith('moov', 4) || head.startsWith('mdat', 4)) {
        return ('video/quicktime', 'mov');
      }
    } else {
      if (head.startsWith('\xff\xd8\xff')) return ('image/jpeg', 'jpg');
      if (head.startsWith('\x89PNG\r\n\x1a\n')) return ('image/png', 'png');
      if (head.startsWith('GIF87a') || head.startsWith('GIF89a')) {
        return ('image/gif', 'gif');
      }
      if (head.startsWith('BM')) return ('image/bmp', 'bmp');
      if (head.startsWith('RIFF') && head.startsWith('WEBP', 8)) {
        return ('image/webp', 'webp');
      }
    }
    throw const UnknownFailure(
      'This site didn’t provide a downloadable media file.',
    );
  }

  static String _fileName(String? title, MediaFile file, String extension) {
    var stem = title?.trim() ?? '';
    if (stem.isEmpty || webUri(stem) != null) {
      // Avoid putting signed query parameters in the file name.
      stem = file.youtubeId ?? file.url?.pathSegments.lastOrNull ?? '';
    }
    stem = stem
        .replaceFirst(
          RegExp(
            r'\.(jpe?g|gif|png|webp|avif|heic|heif|bmp|mov|mp4|webm|m4v|m3u8|mpd|pdf)$',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f\u202a-\u202e]'), '_')
        .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
    if (stem.isEmpty) {
      stem = file.pdf
          ? 'Document'
          : file.video
          ? 'Video'
          : 'Photo';
    }
    return '${String.fromCharCodes(stem.runes.take(50))}.$extension';
  }
}
