import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../../../core/theme/app_colors.dart';
import '../../domain/media_link.dart';

/// Plays directly from the network. No Karakeep headers are passed to the
/// device player, even for a temporary signed URL from our own server.
class StreamPlayer extends StatefulWidget {
  const StreamPlayer({
    super.key,
    required this.url,
    required this.fallback,
    this.loop = false,
    this.onReady,
  });

  final Uri url;
  final Widget fallback;
  final bool loop;
  final VoidCallback? onReady;

  @override
  State<StreamPlayer> createState() => _StreamPlayerState();
}

class _StreamPlayerState extends State<StreamPlayer> {
  late final _controller = VideoPlayerController.networkUrl(widget.url);
  bool _failed = false;
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    _timeout = Timer(const Duration(seconds: 20), () {
      if (mounted) setState(() => _failed = true);
    });
    try {
      await _controller.initialize();
      _timeout?.cancel();
      if (!mounted || _failed) return;
      if (widget.loop) await _controller.setLooping(true);
      if (mounted) await _controller.play();
      if (mounted && !_controller.value.hasError) widget.onReady?.call();
    } on Exception {
      _timeout?.cancel();
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void didUpdateWidget(StreamPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loop != oldWidget.loop && _controller.value.isInitialized) {
      _controller.setLooping(widget.loop);
      // Switching to Reels after the clip ended should start its first loop.
      if (widget.loop && _controller.value.isCompleted) _controller.play();
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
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
        final muted = video.volume == 0;
        return Column(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: toggle,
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
                    else if (!video.isPlaying)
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
                IconButton(
                  tooltip: muted ? 'Unmute' : 'Mute',
                  onPressed: () => _controller.setVolume(muted ? 1 : 0),
                  icon: Icon(
                    muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  ),
                ),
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

String playerDocument(Uri player) =>
    '''<!doctype html>
<html><head><meta name="viewport" content="width=device-width, initial-scale=1">
<style>html,body,iframe{margin:0;width:100%;height:100%;border:0;background:black;display:block}</style>
</head><body><iframe src="${const HtmlEscape().convert(player.toString())}"
  title="Video player" referrerpolicy="strict-origin-when-cross-origin"
  allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen
  sandbox="allow-scripts allow-same-origin allow-presentation"></iframe></body></html>''';

/// Reels may be assembled from many segments into a page-local blob. Keep
/// that video in its original document so the site's stream stays attached.
/// Only the visible video gets controls, never offscreen recommendations.
const _focusVideo = r'''
(() => {
  const videos = [...document.querySelectorAll('video')];
  const area = v => {
    const r = v.getBoundingClientRect();
    return Math.max(0, Math.min(r.right, innerWidth) - Math.max(r.left, 0)) *
           Math.max(0, Math.min(r.bottom, innerHeight) - Math.max(r.top, 0));
  };
  const video = videos.sort((a, b) => area(b) - area(a))[0];
  if (!video || !area(video) || video.error) return false;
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
    'max-width:none!important;object-fit:contain!important;transform:none!important}';
  document.head.appendChild(style);
  for (let p = video.parentElement; p; p = p.parentElement) p.dataset.linkstowParent = '';
  video.dataset.linkstow = '';
  video.controls = true;
  video.playsInline = true;
  video.addEventListener('click', e => e.stopPropagation());
  if (Number.isFinite(video.duration)) video.currentTime = 0;
  video.play().catch(() => {});
  const files = [video.currentSrc, ...Array.from(video.querySelectorAll('source'), s => s.src)];
  const direct = files.find(url => url.startsWith('https://') && !/\.(m3u8|mpd)($|[?#])/i.test(url));
  if (direct) return direct;
  const meta = document.querySelector('meta[property="og:video:secure_url"],meta[property="og:video"]');
  return meta && /\.(mp4|mov|webm|m4v)($|[?#])/i.test(meta.content) ? meta.content : true;
})()
''';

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

class EmbeddedPlayer extends StatefulWidget {
  const EmbeddedPlayer({
    super.key,
    required this.url,
    required this.isolateVideo,
    required this.onVideoSource,
    required this.fallback,
    this.onReady,
    this.loop = false,
  });

  final Uri url;
  final bool isolateVideo;
  final ValueChanged<Uri> onVideoSource;
  final Widget fallback;
  final VoidCallback? onReady;
  final bool loop;

  @override
  State<EmbeddedPlayer> createState() => _EmbeddedPlayerState();
}

class _EmbeddedPlayerState extends State<EmbeddedPlayer> {
  late final WebViewController _controller;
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
    if (widget.isolateVideo) _setLoop();
    widget.onReady?.call();
  }

  @override
  void didUpdateWidget(EmbeddedPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_loading &&
        !_failed &&
        widget.isolateVideo &&
        oldWidget.loop != widget.loop) {
      _setLoop();
    }
  }

  Future<void> _setLoop() async {
    try {
      await _controller.runJavaScript(
        'document.querySelector("video[data-linkstow]").loop = ${widget.loop};',
      );
    } on PlatformException {
      // The page may have removed its player.
    }
  }

  // The player can appear after the document finishes loading.
  Future<void> _findVideo() async {
    while (mounted && !_failed && _loading) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!mounted || _failed) return;
      try {
        final result = await _controller.runJavaScriptReturningResult(
          _focusVideo,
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
          playerDocument(widget.url),
          baseUrl: _appOrigin,
        );
      }
    } on Exception {
      _fail();
    }
  }

  Future<void> _stop() async {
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
        WebViewWidget(controller: _controller),
        if (_loading)
          const ColoredBox(
            color: AppColors.background,
            child: Center(child: CircularProgressIndicator()),
          ),
      ],
    );
  }
}
