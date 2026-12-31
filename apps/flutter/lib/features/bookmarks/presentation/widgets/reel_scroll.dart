import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

typedef ScrollEdges = ({bool top, bool bottom});

/// Observe a native scroll without taking the gesture away from the page.
/// A fresh, one-finger swipe must start and end at the same edge. In
/// particular, a fling that *reaches* the end still belongs to the article.
class ReelScroll extends StatefulWidget {
  const ReelScroll({
    super.key,
    required this.edgesAt,
    required this.onSwipe,
    required this.child,
  });

  final Future<ScrollEdges> Function(Offset fraction) edgesAt;
  final ValueChanged<int> onSwipe;
  final Widget child;

  @override
  State<ReelScroll> createState() => _ReelScrollState();
}

class _ReelScrollState extends State<ReelScroll>
    with AutomaticKeepAliveClientMixin {
  // Only the active page builds this widget. Keep that page's native view
  // and scroll position when archiving shifts it to a lower page index.
  @override
  bool get wantKeepAlive => true;

  final _pointers = <int>{};
  int _generation = 0;
  Offset? _start;
  late Offset _fraction;
  late Future<ScrollEdges> _edges;

  void _down(PointerDownEvent event) {
    _generation++;
    _pointers.add(event.pointer);
    if (_pointers.length != 1) {
      _start = null;
      return;
    }
    final point = _start = event.localPosition;
    final size = context.size!;
    _fraction = Offset(point.dx / size.width, point.dy / size.height);
    _edges = widget.edgesAt(_fraction);
  }

  Future<void> _up(PointerUpEvent event) async {
    _pointers.remove(event.pointer);
    final start = _start;
    if (start == null) return;
    _start = null;
    final delta = event.localPosition - start;
    if (delta.dy.abs() < 72 || delta.dy.abs() < delta.dx.abs() * 1.5) return;
    final generation = _generation;
    final next = delta.dy < 0;
    bool atEdge(ScrollEdges edges) => next ? edges.bottom : edges.top;
    if (!atEdge(await _edges) || !mounted || generation != _generation) return;
    if (atEdge(await widget.edgesAt(_fraction)) &&
        mounted &&
        generation == _generation) {
      widget.onSwipe(next ? 1 : -1);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Listener(
      onPointerDown: _down,
      onPointerUp: _up,
      onPointerCancel: (event) {
        _pointers.remove(event.pointer);
        _start = null;
        _generation++;
      },
      child: widget.child,
    );
  }
}

/// Reader has scripting disabled. Android exposes both edges directly on the
/// native view. WebKit allows evaluation by the host in a script-free page.
Future<ScrollEdges> webScrollEdges(
  WebViewController controller,
  Offset point, {
  required bool reader,
}) async {
  const unknown = (top: false, bottom: false);
  try {
    final platform = controller.platform;
    final Object result;
    if (reader && platform is AndroidWebViewController) {
      result =
          await const MethodChannel('com.byarchitect.linkstow/scroll')
              .invokeMethod<int>('edges', platform.webViewIdentifier) ??
          0;
    } else {
      result = await controller.runJavaScriptReturningResult(
        '($scrollEdgesScript)(${point.dx}, ${point.dy})',
      );
    }
    if (result is! num) return unknown;
    return (top: result.toInt() & 1 != 0, bottom: result.toInt() & 2 != 0);
  } on Exception {
    // A redirect or a detached page cannot safely authorize a change.
    return unknown;
  }
}

/// Check the document AND every scrollable container under the finger.
/// A fixed-height site often scrolls just a central div. Re-evaluate on
/// lift so infinite lists can append more rows while the user is scrolling.
const scrollEdgesScript = r'''
(x, y) => {
  const viewport = window.visualViewport;
  if (viewport && viewport.scale > 1.01) return 0;
  const root = document.scrollingElement;
  if (!root) return 0;
  let el = document.elementFromPoint(x * innerWidth, y * innerHeight);
  if (!el) return 0;
  // Components can keep their scrollable elements inside a shadow tree.
  while (el.shadowRoot) {
    const inner = el.shadowRoot.elementFromPoint(x * innerWidth, y * innerHeight);
    if (!inner || inner === el || inner.getRootNode() !== el.shadowRoot) break;
    el = inner;
  }
  let edges = 3;
  const check = (node, height) => {
    if (node.scrollTop > 1) edges &= ~1;
    if (node.scrollHeight - height - node.scrollTop > 1) edges &= ~2;
  };
  check(root, innerHeight);
  while (el && el !== root) {
    if (el.matches('iframe, select, [contenteditable=true]')) return 0;
    if (/^(auto|scroll|overlay)$/.test(getComputedStyle(el).overflowY)) {
      check(el, el.clientHeight);
    }
    el = el.parentElement || el.getRootNode().host;
  }
  return edges;
}
''';

class ReelWebView extends StatelessWidget {
  const ReelWebView({
    super.key,
    required this.controller,
    required this.onSwipe,
    this.reader = false,
  });

  final WebViewController controller;
  final ValueChanged<int> onSwipe;
  final bool reader;

  @override
  Widget build(BuildContext context) => ReelScroll(
    edgesAt: (point) => webScrollEdges(controller, point, reader: reader),
    onSwipe: onSwipe,
    child: WebViewWidget(
      controller: controller,
      gestureRecognizers: {
        Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
      },
    ),
  );
}
