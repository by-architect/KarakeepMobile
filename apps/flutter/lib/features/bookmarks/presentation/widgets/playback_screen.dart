import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keep the display awake only for foreground playback. Two players can
/// briefly overlap when a swipe replaces the current page.
class PlaybackScreen with WidgetsBindingObserver {
  static const _channel = OptionalMethodChannel(
    'com.byarchitect.linkstow/playback',
  );
  static final _active = <PlaybackScreen>{};
  bool _playing = false;

  set playing(bool value) {
    if (_playing == value) return;
    _playing = value;
    final binding = WidgetsBinding.instance;
    if (value) {
      binding.addObserver(this);
    } else {
      binding.removeObserver(this);
    }
    _sync(binding.lifecycleState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync(state);

  void _sync(AppLifecycleState? state) {
    final wasAwake = _active.isNotEmpty;
    if (_playing && state == AppLifecycleState.resumed) {
      _active.add(this);
    } else {
      _active.remove(this);
    }
    if (wasAwake != _active.isNotEmpty) {
      _channel.invokeMethod<void>('keepScreenOn', _active.isNotEmpty);
    }
  }

  void dispose() => playing = false;
}
