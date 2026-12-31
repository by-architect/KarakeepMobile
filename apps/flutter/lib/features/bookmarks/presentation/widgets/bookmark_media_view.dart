import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/media_link.dart';
import 'bookmark_image.dart';
import 'media_player.dart';

extension MediaControlsLayout on MediaItem {
  // YouTube uses a separate frame with its own header and timeline. Facebook's
  // plugin can be opened directly, like a reel, to control its video element.
  bool get usesFrame =>
      kind == MediaKind.player && url.host != 'www.facebook.com';

  double get controlsHeight => switch (kind) {
    MediaKind.photo => 0,
    MediaKind.video => 48,
    MediaKind.webVideo || MediaKind.player => usesFrame ? 0 : 76,
  };
}

/// Renders a single photo, stream or an ordered, possibly mixed, gallery.
class BookmarkMediaView extends StatelessWidget {
  const BookmarkMediaView({
    super.key,
    required this.media,
    required this.onSelection,
    required this.reelPages,
    required this.onToggleControls,
    required this.controlsVisible,
    this.onReady,
    this.onUnavailable,
    required this.onRetry,
    required this.onOriginal,
  });

  final AsyncValue<List<MediaItem>> media;
  final void Function(MediaItem item, MediaFile? file) onSelection;
  final PageController reelPages;
  final VoidCallback onToggleControls;
  final bool controlsVisible;
  final VoidCallback? onReady;
  final VoidCallback? onUnavailable;
  final VoidCallback onRetry;
  final VoidCallback? onOriginal;

  @override
  Widget build(BuildContext context) {
    if (media.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final fallback = onUnavailable != null
        ? Builder(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (context.mounted) onUnavailable!();
              });
              return const Center(child: CircularProgressIndicator());
            },
          )
        : Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  const Icon(
                    Icons.broken_image_outlined,
                    color: AppColors.muted,
                    size: 40,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Couldn’t load this media.',
                    textAlign: TextAlign.center,
                  ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    children: [
                      TextButton(
                        onPressed: onRetry,
                        child: const Text('Try again'),
                      ),
                      if (onOriginal != null)
                        TextButton(
                          onPressed: onOriginal,
                          child: const Text('View original'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
    final items = media.value;
    if (items == null || items.isEmpty) return fallback;
    return _Gallery(
      key: ObjectKey(items),
      items: items,
      onSelection: onSelection,
      onToggleControls: onToggleControls,
      controlsVisible: controlsVisible,
      reelPages: reelPages,
      onReady: onReady,
      fallback: fallback,
    );
  }
}

class _Gallery extends StatefulWidget {
  const _Gallery({
    super.key,
    required this.items,
    required this.onSelection,
    required this.onToggleControls,
    required this.controlsVisible,
    required this.reelPages,
    required this.onReady,
    required this.fallback,
  });

  final List<MediaItem> items;
  final void Function(MediaItem item, MediaFile? file) onSelection;
  final PageController reelPages;
  final VoidCallback onToggleControls;
  final bool controlsVisible;
  final VoidCallback? onReady;
  final Widget fallback;

  @override
  State<_Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<_Gallery> with AutomaticKeepAliveClientMixin {
  final _pages = PageController();
  int _index = 0;

  // The viewer only builds a gallery for the active bookmark. Keep it
  // attached while a removed earlier bookmark shifts it to a new page.
  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _goTo(int index) => _pages.animateToPage(
    index,
    duration: const Duration(milliseconds: 240),
    curve: Curves.easeOut,
  );

  Widget _item(int index) {
    final item = widget.items[index];
    void ready() {
      if (mounted && index == _index) widget.onReady?.call();
    }

    if (item.kind == MediaKind.photo) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onToggleControls,
        child: _Photo(
          pages: widget.items.length > 1 ? _pages : null,
          reelPages: widget.reelPages,
          child: Center(
            child: BookmarkImage(
              image: item.assetId == null
                  ? ExternalImage(item.url.toString())
                  : ServerImage(item.assetId!),
              onReady: ready,
              fit: BoxFit.contain,
              fallback: widget.fallback,
            ),
          ),
        ),
      );
    }
    if (index != _index) return const SizedBox.expand();
    return item.kind == MediaKind.video
        ? StreamPlayer(
            url: item.url,
            fallback: widget.fallback,
            onToggleControls: widget.onToggleControls,
            controlsVisible: widget.controlsVisible,
            onReady: ready,
          )
        : EmbeddedPlayer(
            url: item.url,
            isolateVideo: !item.usesFrame,
            onToggleControls: widget.onToggleControls,
            controlsVisible: widget.controlsVisible,
            onReady: ready,
            onVideoSource: (url) {
              if (mounted && index == _index) {
                widget.onSelection(item, MediaFile.videoFile(url));
              }
            },
            fallback: widget.fallback,
          );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final count = widget.items.length;
    if (count == 1) return _item(0);
    return Column(
      children: [
        Expanded(
          child: PageView.builder(
            controller: _pages,
            physics: widget.items[_index].kind == MediaKind.photo
                ? const NeverScrollableScrollPhysics()
                : null,
            itemCount: count,
            onPageChanged: (index) {
              setState(() => _index = index);
              final item = widget.items[index];
              widget.onSelection(item, item.download);
            },
            itemBuilder: (_, index) => _item(index),
          ),
        ),
        if (widget.controlsVisible)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Previous item',
                onPressed: _index > 0 ? () => _goTo(_index - 1) : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Semantics(
                liveRegion: true,
                child: Text('Item ${_index + 1} / $count'),
              ),
              IconButton(
                tooltip: 'Next item',
                onPressed: _index < count - 1 ? () => _goTo(_index + 1) : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
      ],
    );
  }
}

/// The scale recognizer and PageView otherwise race to claim a fast swipe.
/// Forward an unzoomed one-finger drag to the horizontal gallery or the
/// vertical reel feed. Two fingers and zoomed pans belong to the photo.
class _Photo extends StatefulWidget {
  const _Photo({
    required this.pages,
    required this.reelPages,
    required this.child,
  });

  final PageController? pages;
  final PageController reelPages;
  final Widget child;

  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  final _transform = TransformationController();
  Drag? _drag;
  Offset? _start;
  bool _vertical = false;

  @override
  void dispose() {
    _drag?.cancel();
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: _transform,
      minScale: 1,
      maxScale: 5,
      onInteractionStart: (details) {
        _start =
            details.pointerCount == 1 &&
                _transform.value.getMaxScaleOnAxis() <= 1.001
            ? details.focalPoint
            : null;
      },
      onInteractionUpdate: (details) {
        if (details.pointerCount != 1) {
          _start = null;
          _drag?.cancel();
          _drag = null;
          return;
        }
        if (_start case final start?) {
          final movement = details.focalPoint - start;
          if (movement.distance <= kTouchSlop) return;
          _start = null;
          _vertical = movement.dy.abs() > movement.dx.abs();
          final pages = _vertical ? widget.reelPages : widget.pages;
          if (pages == null || !pages.hasClients) return;
          _drag = pages.position.drag(
            DragStartDetails(globalPosition: start),
            () => _drag = null,
          );
        }
        final delta = details.focalPointDelta;
        final amount = _vertical ? delta.dy : delta.dx;
        _drag?.update(
          DragUpdateDetails(
            delta: _vertical ? Offset(0, amount) : Offset(amount, 0),
            primaryDelta: amount,
            globalPosition: details.focalPoint,
          ),
        );
      },
      onInteractionEnd: (details) {
        _start = null;
        if (details.pointerCount != 0) {
          _drag?.cancel();
          return;
        }
        final velocity = details.velocity.pixelsPerSecond;
        final speed = _vertical ? velocity.dy : velocity.dx;
        _drag?.end(
          DragEndDetails(
            velocity: Velocity(
              pixelsPerSecond: _vertical ? Offset(0, speed) : Offset(speed, 0),
            ),
            primaryVelocity: speed,
          ),
        );
      },
      child: widget.child,
    );
  }
}
