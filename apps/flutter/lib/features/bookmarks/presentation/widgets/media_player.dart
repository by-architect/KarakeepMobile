import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../settings/presentation/settings_view_model.dart';
import '../../domain/media_link.dart';
import 'playback_screen.dart';

/// Plays directly from the network. No Karakeep headers are passed to the
/// device player, even for a temporary signed URL from our own server.
class StreamPlayer extends ConsumerStatefulWidget {
  const StreamPlayer({
    super.key,
    required this.url,
    required this.fallback,
    required this.onToggleControls,
    required this.controlsVisible,
    this.onReady,
  });

  final Uri url;
  final Widget fallback;
  final VoidCallback onToggleControls;
  final bool controlsVisible;
  final VoidCallback? onReady;

  @override
  ConsumerState<StreamPlayer> createState() => _StreamPlayerState();
}

class _StreamPlayerState extends ConsumerState<StreamPlayer> {
  late final _controller = VideoPlayerController.networkUrl(widget.url);
  final _screen = PlaybackScreen();
  bool _failed = false;
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    // The controller applies this volume on initialization, before autoplay.
    ref.listenManual(
      settingsViewModelProvider.select((s) => s.videoMuted),
      (_, muted) => _controller.setVolume(muted ? 0 : 1),
      fireImmediately: true,
    );
    _controller.addListener(_syncScreen);
    _start();
  }

  void _syncScreen() {
    final video = _controller.value;
    _screen.playing =
        !_failed && video.isPlaying && !video.hasError && !video.isCompleted;
  }

  void _fail() {
    if (!mounted) return;
    setState(() => _failed = true);
    _screen.playing = false;
  }

  Future<void> _start() async {
    _timeout = Timer(const Duration(seconds: 20), _fail);
    try {
      await _controller.initialize();
      _timeout?.cancel();
      if (!mounted || _failed) return;
      await _controller.setLooping(true);
      if (mounted) await _controller.play();
      if (mounted && !_controller.value.hasError) widget.onReady?.call();
    } on Exception {
      _timeout?.cancel();
      _fail();
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _controller.removeListener(_syncScreen);
    _screen.dispose();
    _controller.dispose();
    super.dispose();
  }

  String _clock(Duration time) {
    final minutes = time.inMinutes;
    final seconds = time.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.fallback;
    return ValueListenableBuilder(
      valueListenable: _controller,
      builder: (context, video, child) {
        if (video.hasError) return widget.fallback;
        if (!video.isInitialized) {
          return const Center(child: CircularProgressIndicator());
        }
        final toggle = video.isPlaying ? _controller.pause : _controller.play;
        return Column(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onToggleControls,
                child: Stack(
                  alignment: Alignment.center,
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: AspectRatio(
                        aspectRatio: video.aspectRatio,
                        child: VideoPlayer(_controller),
                      ),
                    ),
                    if (video.isBuffering)
                      const Center(child: CircularProgressIndicator())
                    else if (!video.isPlaying && widget.controlsVisible)
                      Center(
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Icon(
                              video.isCompleted
                                  ? Icons.replay_rounded
                                  : Icons.play_arrow_rounded,
                              size: 40,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (widget.controlsVisible)
              Row(
                children: [
                  IconButton(
                    tooltip: video.isPlaying ? 'Pause' : 'Play',
                    onPressed: toggle,
                    icon: Icon(
                      video.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
                  ),
                  Text(_clock(video.position)),
                  Expanded(
                    child: VideoProgressIndicator(
                      _controller,
                      allowScrubbing: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 22,
                      ),
                      colors: const VideoProgressColors(
                        playedColor: AppColors.primary,
                        bufferedColor: AppColors.muted,
                        backgroundColor: AppColors.popover,
                      ),
                    ),
                  ),
                  Text(_clock(video.duration)),
                  const SizedBox(width: 16),
                ],
              ),
          ],
        );
      },
    );
  }
}

/// YouTube requires a referring origin. Use the app ID as the base URL of a
/// local document with only the provider's player, never the user's server.
const _appOrigin = 'https://com.byarchitect.linkstow/';

/// Instagram's Android layout can replace a public reel with an "Open
/// Instagram" card. Request the desktop layout using this WebView's Chrome
/// version, keeping the actual stream in the site's own player.
String desktopReelAgent(String agent) => agent
    .replaceFirst(RegExp(r'\(Linux; Android [^)]+\)'), '(X11; Linux x86_64)')
    .replaceFirst(' Version/4.0', '')
    .replaceFirst(' Mobile Safari/', ' Safari/');

String playerDocument(Uri player, {bool muted = false}) {
  final youtube = player.host == 'www.youtube-nocookie.com';
  if (youtube) {
    player = player.replace(
      queryParameters: {
        ...player.queryParameters,
        'enablejsapi': '1',
        'origin': Uri.parse(_appOrigin).origin,
        'mute': muted ? '1' : '0',
      },
    );
  }
  return '''<!doctype html>
<html><head><meta name="viewport" content="width=device-width, initial-scale=1">
<style>html,body,iframe{margin:0;width:100%;height:100%;border:0;background:black;display:block}</style>
</head><body><iframe id="player" src="${const HtmlEscape().convert(player.toString())}"
  title="Video player" referrerpolicy="strict-origin-when-cross-origin"
  allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen
  sandbox="allow-scripts allow-same-origin allow-presentation"></iframe>
${youtube ? _youtubeControls : ''}
</body></html>''';
}

// The video lives in a cross-origin frame. Only exchange player commands
// and state with the specific YouTube frame we created.
const _youtubeControls = r'''
<script>
const frame = document.getElementById('player');
const origin = new URL(frame.src).origin;
let muted = new URL(frame.src).searchParams.get('mute') === '1';
let lastState, lastMuted;
const send = data => frame.contentWindow.postMessage(JSON.stringify(data), origin);
window.linkstowSettings = value => {
  muted = value;
  send({event: 'command', func: muted ? 'mute' : 'unMute', args: []});
};
window.addEventListener('message', event => {
  if (event.source !== frame.contentWindow || event.origin !== origin) return;
  let data;
  try { data = JSON.parse(event.data); } catch { return; }
  if (data?.event === 'onReady') window.linkstowSettings(muted);
  if (data?.event === 'onError') {
    LinkstowPlayback.postMessage('unavailable');
    return;
  }
  const state = data?.info?.playerState;
  if (typeof state === 'number' && state !== lastState) {
    lastState = state;
    LinkstowPlayback.postMessage(state === 1 ? 'playing' : 'paused');
  }
  const soundOff = data?.info?.muted;
  if (typeof soundOff === 'boolean' && soundOff !== lastMuted) {
    if (lastMuted !== undefined && soundOff !== muted) {
      LinkstowPlayback.postMessage(soundOff ? 'mute' : 'unmute');
    }
    lastMuted = soundOff;
  }
});
frame.addEventListener('load', () => {
  send({event: 'listening'});
  send({event: 'command', func: 'addEventListener', args: ['onError']});
});
</script>''';

/// Reels may be assembled from many segments into a page-local blob. Keep
/// that video in its original document so the site's stream stays attached.
/// Only the visible video gets controls, never offscreen recommendations.
String focusVideoScript({required bool muted, required bool loop}) =>
    r'''
((muted, loop) => {
  const videos = [...document.querySelectorAll('video')];
  const area = v => {
    const r = v.getBoundingClientRect();
    return Math.max(0, Math.min(r.right, innerWidth) - Math.max(r.left, 0)) *
           Math.max(0, Math.min(r.bottom, innerHeight) - Math.max(r.top, 0));
  };
  const video = videos.sort((a, b) => area(b) - area(a))[0];
  if (!video || !area(video) || video.error) return false;
  video.muted = muted;
  if (!video.videoWidth) {
    if (video.currentSrc && video.paused && !video.dataset.linkstowStarted) {
      video.dataset.linkstowStarted = 'yes';
      video.play().catch(() => {});
    }
    return false;
  }
  const style = document.createElement('style');
  style.textContent = 'html,body{background:black!important;overflow:hidden!important}' +
    'body *{visibility:hidden!important;pointer-events:none!important}' +
    '[data-linkstow-parent]{transform:none!important;filter:none!important;' +
    'contain:none!important;overflow:visible!important;clip-path:none!important}' +
    'video[data-linkstow]{visibility:visible!important;pointer-events:auto!important;' +
    'position:fixed!important;inset:0!important;z-index:2147483647!important;' +
    'width:100vw!important;height:100vh!important;max-height:none!important;' +
    'max-width:none!important;object-fit:contain!important;transform:none!important}' +
    'video[data-linkstow]::-webkit-media-controls-mute-button{display:none!important}';
  document.head.appendChild(style);
  for (let p = video.parentElement; p; p = p.parentElement) p.dataset.linkstowParent = '';
  video.dataset.linkstow = '';
  video.controls = true;
  video.playsInline = true;
  window.linkstowSettings = (value, repeat, controls = true) => {
    video.controls = controls;
    video.loop = repeat;
    video.muted = value;
    if (!value && !video.volume) video.volume = 1;
  };
  window.linkstowSettings(muted, loop);
  const report = () => LinkstowPlayback.postMessage(
    !video.paused && !video.ended && !video.error && video.isConnected ? 'playing' : 'paused');
  for (const name of ['playing', 'pause', 'ended', 'error', 'emptied']) {
    video.addEventListener(name, report);
  }
  report();
  video.addEventListener('click', e => e.stopPropagation());
  if (Number.isFinite(video.duration)) video.currentTime = 0;
  video.play().catch(() => {});
  const files = [video.currentSrc, ...Array.from(video.querySelectorAll('source'), s => s.src)];
  const direct = files.find(url => url.startsWith('https://') && !/\.(m3u8|mpd)($|[?#])/i.test(url));
  if (direct) return direct;
  const meta = document.querySelector('meta[property="og:video:secure_url"],meta[property="og:video"]');
  return meta && /\.(mp4|mov|webm|m4v)($|[?#])/i.test(meta.content) ? meta.content : true;
})'''
    '($muted, $loop)';

/// Android quotes JavaScript strings a second time. A page-local blob or
/// a malformed file link must never prevent the original player from working.
Uri? reelVideoSource(String result) {
  try {
    final source = webUri(result.startsWith('"') ? jsonDecode(result) : result);
    return source != null && source.isScheme('https') ? source : null;
  } on FormatException {
    return null;
  }
}

class EmbeddedPlayer extends ConsumerStatefulWidget {
  const EmbeddedPlayer({
    super.key,
    required this.url,
    required this.isolateVideo,
    required this.onVideoSource,
    required this.fallback,
    this.onReady,
    required this.onToggleControls,
    required this.controlsVisible,
  });

  final Uri url;
  final bool isolateVideo;
  final ValueChanged<Uri> onVideoSource;
  final Widget fallback;
  final VoidCallback? onReady;
  final VoidCallback onToggleControls;
  final bool controlsVisible;

  @override
  ConsumerState<EmbeddedPlayer> createState() => _EmbeddedPlayerState();
}

class _EmbeddedPlayerState extends ConsumerState<EmbeddedPlayer> {
  late final WebViewController _controller;
  final _screen = PlaybackScreen();
  final _playerTap = Stopwatch();
  bool get _muted => ref.read(settingsViewModelProvider).videoMuted;
  bool _failed = false;
  bool _loading = true;
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    final params = WebViewPlatform.instance is WebKitWebViewPlatform
        ? WebKitWebViewControllerCreationParams(
            allowsInlineMediaPlayback: true,
            mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
          )
        : const PlatformWebViewControllerCreationParams();
    _controller = WebViewController.fromPlatformCreationParams(params);
    ref.listenManual(
      settingsViewModelProvider.select((s) => s.videoMuted),
      (_, _) => _applySettings(),
    );
    _timeout = Timer(const Duration(seconds: 20), _fail);
    _load();
  }

  void _fail() {
    if (!mounted || _failed) return;
    _timeout?.cancel();
    setState(() => _failed = true);
    _stop();
  }

  void _ready() {
    if (!mounted || _failed || !_loading) return;
    _timeout?.cancel();
    setState(() => _loading = false);
    _applySettings();
    widget.onReady?.call();
  }

  @override
  void didUpdateWidget(EmbeddedPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controlsVisible != widget.controlsVisible) _applySettings();
  }

  Future<void> _applySettings() async {
    if (_loading || _failed) return;
    try {
      await _controller.runJavaScript(
        'window.linkstowSettings?.($_muted, true, ${widget.controlsVisible});',
      );
    } on PlatformException {
      // The page may have removed its player.
    }
  }

  void _onPlayback(JavaScriptMessage event) {
    if (!mounted || _failed) return;
    switch (event.message) {
      case 'unavailable':
        if (!widget.isolateVideo) _fail();
      case 'playing':
      case 'paused':
        _screen.playing = event.message == 'playing';
      case 'mute':
      case 'unmute':
        // YouTube also has its own speaker button. Only save a change
        // following a touch in that frame. Autoplay can force mute.
        if (widget.isolateVideo ||
            !_playerTap.isRunning ||
            _playerTap.elapsed > const Duration(seconds: 1)) {
          return;
        }
        _playerTap.stop();
        final muted = event.message == 'mute';
        if (muted != _muted) {
          ref.read(settingsViewModelProvider.notifier).setVideoMuted(muted);
        }
    }
  }

  // The player can appear after the document finishes loading.
  Future<void> _findVideo() async {
    while (mounted && !_failed && _loading) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!mounted || _failed) return;
      try {
        final result = await _controller.runJavaScriptReturningResult(
          focusVideoScript(muted: _muted, loop: true),
        );
        if (!mounted || _failed) return;
        if (result == true || (result is String && result != 'false')) {
          if (result is String) {
            final source = reelVideoSource(result);
            if (source != null) widget.onVideoSource(source);
          }
          _ready();
        }
      } on PlatformException {
        // The site may still be redirecting to its mobile page.
      }
    }
  }

  NavigationDecision _navigate(NavigationRequest request) {
    if (request.url == _appOrigin || request.url == 'about:blank') {
      return NavigationDecision.navigate;
    }
    final uri = Uri.tryParse(request.url);
    if (uri == null || !uri.isScheme('https')) {
      return NavigationDecision.prevent;
    }
    if (!request.isMainFrame) return NavigationDecision.navigate;
    if (widget.isolateVideo &&
        _loading &&
        (uri.host == widget.url.host ||
            (widget.url.host == 'www.facebook.com' &&
                uri.host == 'm.facebook.com'))) {
      return NavigationDecision.navigate;
    }
    return NavigationDecision.prevent;
  }

  Future<void> _load() async {
    try {
      if (_controller.platform case final AndroidWebViewController android) {
        await android.setMediaPlaybackRequiresUserGesture(false);
        if (widget.isolateVideo) {
          final agent = await _controller.getUserAgent();
          if (agent != null) {
            await _controller.setUserAgent(desktopReelAgent(agent));
          }
        }
      }
      await _controller.setBackgroundColor(AppColors.background);
      await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _controller.addJavaScriptChannel(
        'LinkstowPlayback',
        onMessageReceived: _onPlayback,
      );
      await _controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _navigate,
          onPageFinished: (_) {
            if (!widget.isolateVideo) _ready();
          },
          onWebResourceError: (error) {
            if (!error.description.contains('ERR_ABORTED') &&
                (error.isForMainFrame == true ||
                    error.url == widget.url.toString())) {
              _fail();
            }
          },
        ),
      );
      if (!mounted || _failed) return;
      if (widget.isolateVideo) {
        await _controller.loadRequest(widget.url);
        await _findVideo();
      } else {
        await _controller.loadHtmlString(
          playerDocument(widget.url, muted: _muted),
          baseUrl: _appOrigin,
        );
      }
    } on Exception {
      _fail();
    }
  }

  Future<void> _stop() async {
    _screen.dispose();
    try {
      await _controller.loadRequest(Uri.parse('about:blank'));
    } on PlatformException {
      // The native view may have already been removed.
    }
  }

  @override
  void dispose() {
    // Tear down the iframe immediately, even when the platform view is
    // retained for a route animation.
    _timeout?.cancel();
    if (!_failed) _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.fallback;
    return Stack(
      fit: StackFit.expand,
      children: [
        Listener(
          onPointerDown: (_) => _playerTap
            ..reset()
            ..start(),
          child: WebViewWidget(controller: _controller),
        ),
        // Leave the provider's timeline and buttons at the edges interactive.
        if (!_loading)
          Center(
            child: FractionallySizedBox(
              widthFactor: widget.controlsVisible ? .58 : 1,
              heightFactor: widget.controlsVisible ? .48 : 1,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onToggleControls,
              ),
            ),
          ),
        if (_loading)
          const ColoredBox(
            color: AppColors.background,
            child: Center(child: CircularProgressIndicator()),
          ),
      ],
    );
  }
}
