import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// A device player with no decoder or network needed in widget tests.
class FakeVideoPlayer extends VideoPlayerPlatform {
  bool fail = false;
  bool playing = false;
  bool looping = false;
  int disposed = 0;
  double volume = 1;
  final volumesAtPlay = <double>[];
  Duration position = Duration.zero;
  final sources = <DataSource>[];
  final _events = <int, StreamController<VideoEvent>>{};

  void finish() => _events.values.single.add(
    VideoEvent(eventType: VideoEventType.completed),
  );

  @override
  Future<void> init() async {}

  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    sources.add(options.dataSource);
    return sources.length;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final controller = _events[playerId] = StreamController<VideoEvent>();
    if (fail) {
      controller.addError(PlatformException(code: 'video', message: 'Failed'));
      return controller.stream;
    }
    controller.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(minutes: 2),
        size: const Size(180, 320),
      ),
    );
    return controller.stream;
  }

  @override
  Future<void> dispose(int playerId) async {
    playing = false;
    disposed++;
    await _events.remove(playerId)?.close();
  }

  @override
  Future<void> play(int playerId) async {
    volumesAtPlay.add(volume);
    playing = true;
  }

  @override
  Future<void> pause(int playerId) async => playing = false;

  @override
  Future<void> setLooping(int playerId, bool looping) async =>
      this.looping = looping;

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async =>
      this.volume = volume;

  @override
  Future<void> seekTo(int playerId, Duration position) async =>
      this.position = position;

  @override
  Future<Duration> getPosition(int playerId) async => position;

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const ColoredBox(color: Colors.black);
}
