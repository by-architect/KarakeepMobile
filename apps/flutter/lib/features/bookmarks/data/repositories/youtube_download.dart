import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../../../../core/downloads/download_storage.dart';
import '../../../../core/error/failure.dart';

/// One public lookup and transfer per tap. This client has no access to the
/// Karakeep session, proxy headers or the embedded player's browser cookies.
class YouTubeDownload {
  YouTubeDownload(this._streams, this._close);

  factory YouTubeDownload.open() {
    final client = YoutubeExplode();
    return YouTubeDownload(client.videos.streams, client.close);
  }

  final StreamClient _streams;
  final void Function() _close;

  static const _unavailable = NotFoundFailure(
    'YouTube didn’t offer a download with sound. Try again or use a video saved by Karakeep.',
  );

  /// Prefer a single file. When sound and picture are separate, use tracks
  /// both phone platforms can copy to MP4 without transcoding.
  List<StreamInfo> _tracks(String id, StreamManifest manifest) {
    bool usable(StreamInfo track) =>
        track.videoId.value == id &&
        track.url.isScheme('https') &&
        track.url.userInfo.isEmpty &&
        track.url.host.endsWith('.googlevideo.com') &&
        track.fragments.isEmpty;

    final combined = manifest.muxed
        .where(usable)
        .where(
          (s) =>
              s.container == StreamContainer.mp4 ||
              s.container == StreamContainer.webM,
        )
        .sortByBitrate();
    if (combined.isNotEmpty) return [combined.first];

    final video = manifest.videoOnly
        .where(usable)
        .where(
          (s) =>
              s.container == StreamContainer.mp4 &&
              s.videoCodec.startsWith('avc1'),
        )
        .sortByBitrate();
    final audio = manifest.audioOnly
        .where(usable)
        .where(
          (s) =>
              s.container == StreamContainer.mp4 &&
              s.audioCodec.startsWith('mp4a'),
        )
        .sortByBitrate();
    if (video.isEmpty || audio.isEmpty) throw _unavailable;
    final primary = audio.where((s) => s.audioTrack?.audioIsDefault == true);
    return [video.first, primary.firstOrNull ?? audio.first];
  }

  Future<void> write(
    String id,
    File output,
    CancelToken token,
    void Function(int received, int total) onProgress,
  ) async {
    var closed = false;
    void close() {
      if (closed) return;
      closed = true;
      _close();
    }

    token.whenCancel.then((_) => close());
    try {
      final manifest = await _streams
          .getManifest(id, ytClients: [YoutubeApiClient.androidSdkless])
          .timeout(const Duration(seconds: 20));
      if (token.isCancelled) return;
      final tracks = _tracks(id, manifest);
      final total = tracks.every((t) => t.size.totalBytes > 0)
          ? tracks.fold<int>(0, (sum, t) => sum + t.size.totalBytes)
          : 0;
      var received = 0;
      Future<void> transfer(StreamInfo track, File target) async {
        final start = received;
        final bytes = _streams
            .get(track)
            .timeout(const Duration(seconds: 30))
            .takeWhile((_) => !token.isCancelled)
            .map((chunk) {
              received += chunk.length;
              onProgress(received, total);
              return chunk;
            });
        final sink = target.openWrite();
        try {
          await sink.addStream(bytes);
        } finally {
          await sink.close();
        }
        if (token.isCancelled) return;
        final expected = track.size.totalBytes;
        if (received == start ||
            (expected > 0 && received - start != expected)) {
          throw const NetworkFailure('Download incomplete. Try again.');
        }
      }

      if (tracks.length == 1) {
        await transfer(tracks.single, output);
        return;
      }
      final video = File('${output.parent.path}/picture.mp4');
      final audio = File('${output.parent.path}/sound.m4a');
      await transfer(tracks.first, video);
      if (token.isCancelled) return;
      await transfer(tracks.last, audio);
      if (token.isCancelled) return;
      await DownloadStorage.combineTracks(
        video: video.path,
        audio: audio.path,
        output: output.path,
      );
    } on Failure {
      rethrow;
    } on FileSystemException {
      rethrow;
    } on PlatformException {
      throw const UnknownFailure('Couldn’t combine the video and sound.');
    } on YoutubeExplodeException {
      if (!token.isCancelled) throw _unavailable;
    } on Object {
      // Provider responses can also fail with a parsing or type error.
      // Never show raw responses or temporary media URLs in the viewer.
      if (!token.isCancelled) {
        throw const NetworkFailure(
          'Couldn’t download from YouTube. Try again.',
        );
      }
    } finally {
      close();
    }
  }
}
