import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../../core/error/failure.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../settings/domain/settings_repository.dart';
import '../../bookmarks_providers.dart';
import '../../data/mappers/post_media.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/media_link.dart';
import 'bookmark_image.dart';

/// Builds the body of one viewer page. Swapped in tests, where platform
/// web views don't exist.
typedef BookmarkPageBuilder = Widget Function(
  Bookmark bookmark,
  ViewerMode mode, {
  ValueChanged<List<MediaItem>>? onRedditMedia,
});

final bookmarkPageBuilderProvider = Provider<BookmarkPageBuilder>(
  (ref) => (bookmark, mode, {onRedditMedia}) => BookmarkPageView(
        bookmark: bookmark,
        mode: mode,
        onRedditMedia: onRedditMedia,
      ),
);

/// Which touches a web page gets while they happen: vertical drags (scroll)
/// and long presses (select text). Horizontal drags stay with the viewer and
/// swipe to the next or previous bookmark. With no recognizers a platform
/// view only gets gestures nothing else claimed — and the viewer's swipe
/// claims any drag that moves a little sideways, so pages wouldn't scroll.
final _webPageGestures = <Factory<OneSequenceGestureRecognizer>>{
  Factory<VerticalDragGestureRecognizer>(VerticalDragGestureRecognizer.new),
  Factory<LongPressGestureRecognizer>(LongPressGestureRecognizer.new),
};

/// Whether a web view can show [uri] itself.
bool opensInWebView(Uri uri) => const {
      'http',
      'https',
      'about',
      'data',
      'blob',
      'javascript',
    }.contains(uri.scheme.toLowerCase());

/// What to hand to the phone for a link only another app can open.
/// `intent://host/path#Intent;scheme=fb;…;end` (Chrome's app-link format)
/// becomes `fb://host/path`; `fb://…`, `mailto:…` and the like stay as they
/// are. Null when the link doesn't say which app it's for.
Uri? appLinkTarget(Uri uri) {
  if (uri.scheme.toLowerCase() != 'intent') return uri;
  String? scheme;
  for (final part in uri.fragment.split(';')) {
    if (part.startsWith('scheme=')) scheme = part.substring('scheme='.length);
  }
  if (scheme == null || scheme.isEmpty) return null;
  final rest = uri.toString().substring('intent:'.length).split('#').first;
  return Uri.tryParse('$scheme:$rest');
}

/// Reader-view HTML for a bookmark, loaded once per page.
final readerHtmlProvider =
    FutureProvider.autoDispose.family<String?, String>((ref, id) {
  return ref.read(bookmarksRepositoryProvider).getReaderHtml(id);
});

/// One bookmark's content: the page (browser or reader) for links, the text
/// for notes, the image or a PDF opener for uploads.
class BookmarkPageView extends StatelessWidget {
  const BookmarkPageView({
    super.key,
    required this.bookmark,
    required this.mode,
    this.onRedditMedia,
  });

  final Bookmark bookmark;
  final ViewerMode mode;
  final ValueChanged<List<MediaItem>>? onRedditMedia;

  @override
  Widget build(BuildContext context) {
    return switch (bookmark.content) {
      LinkContent(:final url) => switch (mode) {
          ViewerMode.browser => _LivePage(url: url, onRedditMedia: onRedditMedia),
          ViewerMode.reader => _ReaderPage(bookmark: bookmark, url: url),
        },
      TextContent(:final text) => _TextPage(text: text),
      AssetContent(assetType: AssetKind.image, :final assetId) =>
        InteractiveViewer(
          maxScale: 5,
          child: Center(
            child: BookmarkImage(
              image: ServerImage(assetId),
              fit: BoxFit.contain,
            ),
          ),
        ),
      AssetContent(:final assetId, :final fileName) =>
        _PdfPage(assetId: assetId, fileName: fileName),
      UnknownContent() => const _Notice(
          icon: Icons.help_outline_rounded,
          text: 'This kind of bookmark can’t be shown yet.',
        ),
    };
  }
}

/// The live website.
class _LivePage extends StatefulWidget {
  const _LivePage({required this.url, this.onRedditMedia});

  final String url;
  final ValueChanged<List<MediaItem>>? onRedditMedia;

  @override
  State<_LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<_LivePage> {
  /// Email, call and text links open their app straight away, as in a
  /// browser; other apps are offered first.
  static const _directSchemes = {'mailto', 'tel', 'sms'};

  late final WebViewController _controller;
  var _progress = 0;
  bool _checkingPost = false;

  /// Why the page didn't load, shown instead of the web view's own error.
  String? _error;

  /// An app this page wants to open, offered in a bar at the bottom.
  Uri? _appLink;
  var _appLinkDismissed = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(AppColors.background)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
          onPageStarted: (_) {
            if (mounted && _error != null) setState(() => _error = null);
          },
          onNavigationRequest: _onNavigation,
          onWebResourceError: _onError,
        ),
      )
      ..loadRequest(Uri.parse(widget.url));
    if (widget.onRedditMedia != null) {
      _checkingPost = true;
      _checkPost();
    }
  }

  // Reddit can show the post in a browser even when public JSON is
  // unavailable. Use just the main post from this same page, leaving it
  // in place for text posts, sign-in screens and unsupported media.
  Future<void> _checkPost() async {
    for (var attempt = 0; attempt < 25; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!mounted || _error != null || widget.onRedditMedia == null) return;
      try {
        final result = await _controller.runJavaScriptReturningResult(
          _redditSources,
        );
        if (!mounted || widget.onRedditMedia == null) return;
        if (result == false) continue;
        final items = PostMedia.redditPage(result);
        if (items.isNotEmpty) {
          widget.onRedditMedia!(items);
          return;
        }
        break;
      } on PlatformException {
        // A shared post may still be redirecting.
      }
    }
    if (mounted) setState(() => _checkingPost = false);
  }

  static const _redditSources = r'''
(() => {
  if (!/(^|\.)reddit\.com$/.test(location.hostname)) return false;
  const id = location.pathname.match(/\/(?:comments|gallery)\/([a-z0-9]+)/i)?.[1];
  if (!id) return false;
  const post = document.querySelector('shreddit-post[id="t3_' + id + '"]');
  if (!post) return false;
  const type = post.getAttribute('post-type');
  if (type === 'gallery') {
    const photos = [...post.querySelectorAll(
      'gallery-carousel img, shreddit-gallery img, shreddit-gallery-carousel img, ' +
      '[slot="post-media-container"] li img'
    )];
    if (!photos.length) return false;
    return JSON.stringify(photos.map(img =>
      img.dataset.lazySrc || img.dataset.src || img.currentSrc || img.src));
  }
  if (type === 'video' || type === 'gif' || type === 'image') {
    const player = post.querySelector('shreddit-player, shreddit-player-2');
    const sources = [post.getAttribute('content-href'), player?.getAttribute('src')];
    return sources.some(Boolean) ? JSON.stringify(sources) : false;
  }
  return '[]';
})()
''';

  /// Sites like Facebook send phones on to their app — `fb://…`,
  /// `intent://…` — as the page loads or from an "Open app" button. A web
  /// view can't follow those and would show an error page instead, so stay
  /// on the page and offer the app.
  NavigationDecision _onNavigation(NavigationRequest request) {
    final uri = Uri.tryParse(request.url);
    if (uri == null || opensInWebView(uri)) return NavigationDecision.navigate;
    final target = appLinkTarget(uri);
    if (request.isMainFrame && target != null && mounted) {
      if (_directSchemes.contains(target.scheme.toLowerCase())) {
        _launch(target);
      } else if (!_appLinkDismissed) {
        setState(() => _appLink = target);
      }
    }
    return NavigationDecision.prevent;
  }

  void _onError(WebResourceError error) {
    // Images, ads and frames fail all the time; only the page itself counts.
    if (error.isForMainFrame != true || !mounted) return;
    // A navigation cut short (e.g. the app redirect prevented above).
    if (error.description.contains('ERR_ABORTED')) return;
    setState(() {
      _checkingPost = false;
      _error = switch (error.errorType) {
        WebResourceErrorType.hostLookup =>
          'Couldn’t find ${Uri.tryParse(widget.url)?.host ?? 'the site'}. '
              'Check your connection.',
        WebResourceErrorType.timeout => 'The site took too long to answer.',
        WebResourceErrorType.connect => 'Couldn’t connect to the site.',
        WebResourceErrorType.failedSslHandshake =>
          'The site’s secure connection failed.',
        _ => 'Couldn’t load this page.',
      };
    });
  }

  Future<void> _launch(Uri uri) async {
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      opened = false;
    }
    if (!opened) {
      messenger.showSnackBar(
        const SnackBar(content: Text('No app on this phone can open that.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final appLink = _appLink;
    return Stack(
      children: [
        WebViewWidget(
          controller: _controller,
          gestureRecognizers: _webPageGestures,
        ),
        if (_checkingPost && widget.onRedditMedia != null && error == null)
          const ColoredBox(
            color: AppColors.background,
            child: Center(child: CircularProgressIndicator()),
          ),
        if (_progress < 100 && error == null)
          LinearProgressIndicator(
            value: _progress / 100,
            minHeight: 2,
            color: AppColors.primary,
            backgroundColor: Colors.transparent,
          ),
        if (error != null)
          Positioned.fill(
            child: ColoredBox(
              color: AppColors.background,
              child: _Notice(
                icon: Icons.cloud_off_rounded,
                text: error,
                actions: [
                  TextButton(
                    onPressed: _controller.reload,
                    child: const Text('Try again'),
                  ),
                  TextButton(
                    onPressed: () => _launch(Uri.parse(widget.url)),
                    child: const Text('Open in browser'),
                  ),
                ],
              ),
            ),
          ),
        if (appLink != null && error == null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: _AppLinkBar(
              onOpen: () {
                setState(() => _appLink = null);
                _launch(appLink);
              },
              onDismiss: () => setState(() {
                _appLink = null;
                _appLinkDismissed = true;
              }),
            ),
          ),
      ],
    );
  }
}

/// "This page wants to open an app" with Open and close.
class _AppLinkBar extends StatelessWidget {
  const _AppLinkBar({required this.onOpen, required this.onDismiss});

  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.popover,
      elevation: 4,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.only(left: 16),
        child: Row(
          children: [
            const Icon(
              Icons.open_in_new_rounded,
              size: 18,
              color: AppColors.mutedForeground,
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'This page wants to open an app.',
                style: TextStyle(fontSize: 14),
              ),
            ),
            TextButton(onPressed: onOpen, child: const Text('Open')),
            IconButton(
              tooltip: 'Dismiss',
              icon: const Icon(Icons.close_rounded, size: 18),
              onPressed: onDismiss,
            ),
          ],
        ),
      ),
    );
  }
}

/// Karakeep's saved article, styled for the black theme. Links inside open
/// in the browser app.
class _ReaderPage extends ConsumerStatefulWidget {
  const _ReaderPage({required this.bookmark, required this.url});

  final Bookmark bookmark;
  final String url;

  @override
  ConsumerState<_ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends ConsumerState<_ReaderPage> {
  WebViewController? _controller;

  WebViewController _build(String html) {
    return WebViewController()
      ..setJavaScriptMode(JavaScriptMode.disabled)
      ..setBackgroundColor(AppColors.background)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.navigate;
            // Only the article itself loads here: web links open in the
            // browser, app links (mailto:, fb://…) in their app.
            if (request.url.startsWith('http')) {
              launchUrl(uri, mode: LaunchMode.externalApplication);
              return NavigationDecision.prevent;
            }
            if (opensInWebView(uri)) return NavigationDecision.navigate;
            final target = appLinkTarget(uri);
            if (target != null) {
              launchUrl(target, mode: LaunchMode.externalApplication);
            }
            return NavigationDecision.prevent;
          },
        ),
      )
      ..loadHtmlString(
        readerDocument(widget.bookmark.displayTitle, widget.url, html),
        baseUrl: widget.url,
      );
  }

  @override
  Widget build(BuildContext context) {
    final html = ref.watch(readerHtmlProvider(widget.bookmark.id));
    return html.when(
      loading: () => const Center(
        child: SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
      error: (e, _) => _Notice(
        icon: Icons.cloud_off_rounded,
        text: e is Failure ? e.message : 'Couldn’t load the article.',
      ),
      data: (content) {
        if (content == null) {
          return const _Notice(
            icon: Icons.chrome_reader_mode_outlined,
            text: 'No reader view for this page yet. Karakeep may still be '
                'crawling it — switch to Browser from the title menu.',
          );
        }
        return WebViewWidget(
          controller: _controller ??= _build(content),
          gestureRecognizers: _webPageGestures,
        );
      },
    );
  }
}

/// Wraps Karakeep's article HTML in a black, readable page.
String readerDocument(String title, String url, String body) {
  String esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
  final host = Uri.tryParse(url)?.host ?? '';
  return '''<!doctype html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
html,body{background:#000;color:#e6e6ea;margin:0}
body{font:18px/1.65 -apple-system,Roboto,"Segoe UI",sans-serif;padding:20px 18px 96px;word-wrap:break-word}
h1{font-size:1.55em;line-height:1.25;color:#fff;margin:.2em 0 .3em}
.src{color:#707073;font-size:.8em;margin-bottom:1.6em}
h2,h3,h4{color:#fff;line-height:1.3}
a{color:#3b9dff}
img,video,iframe,figure{max-width:100%;height:auto}
figure{margin:1em 0}
figcaption{color:#a1a1a6;font-size:.85em}
pre,code{background:#151518;border-radius:6px;font-size:.88em}
pre{padding:12px;overflow-x:auto}
code{padding:2px 4px}
blockquote{border-left:3px solid #333;margin:1em 0;padding-left:14px;color:#a1a1a6}
table{border-collapse:collapse;display:block;overflow-x:auto}
td,th{border:1px solid #282828;padding:6px}
hr{border:0;border-top:1px solid #282828}
</style></head><body>
<h1>${esc(title)}</h1><div class="src">${esc(host)}</div>
$body
</body></html>''';
}

class _TextPage extends StatelessWidget {
  const _TextPage({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
      child: SelectableText(
        text,
        style: const TextStyle(fontSize: 17, height: 1.6),
      ),
    );
  }
}

class _PdfPage extends ConsumerWidget {
  const _PdfPage({required this.assetId, this.fileName});

  final String assetId;
  final String? fileName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.picture_as_pdf_outlined,
              size: 56,
              color: AppColors.mutedForeground,
            ),
            const SizedBox(height: 12),
            Text(fileName ?? 'PDF', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                try {
                  final url = await ref
                      .read(bookmarksRepositoryProvider)
                      .openableAssetUrl(assetId);
                  await launchUrl(
                    Uri.parse(url),
                    mode: LaunchMode.externalApplication,
                  );
                } on Failure catch (f) {
                  messenger.showSnackBar(SnackBar(content: Text(f.message)));
                }
              },
              child: const Text('Open PDF'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.text,
    this.actions = const [],
  });

  final IconData icon;
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: AppColors.muted),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.mutedForeground),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(alignment: WrapAlignment.center, children: actions),
            ],
          ],
        ),
      ),
    );
  }
}
