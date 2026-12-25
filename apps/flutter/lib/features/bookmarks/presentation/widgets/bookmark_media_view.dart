import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/media_link.dart';
import 'bookmark_image.dart';
import 'media_player.dart';

/// Renders a single photo, stream or an ordered, possibly mixed, gallery.
class BookmarkMediaView extends StatelessWidget {
  const BookmarkMediaView({
    super.key,
    required this.media,
    required this.onSelection,
    this.singlePhotoPages,
    required this.onRetry,
    required this.onOriginal,
  });

  final AsyncValue<List<MediaItem>> media;
  final void Function(MediaItem item, MediaFile? file) onSelection;
  final PageController? singlePhotoPages;
  final VoidCallback onRetry;
  final VoidCallback onOriginal;

  @override
  Widget build(BuildContext context) {
    if (media.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final fallback = Center(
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
                TextButton(onPressed: onRetry, child: const Text('Try again')),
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
      singlePhotoPages: singlePhotoPages,
      fallback: fallback,
    );
  }
}

class _Gallery extends StatefulWidget {
  const _Gallery({
    super.key,
    required this.items,
    required this.onSelection,
    required this.singlePhotoPages,
    required this.fallback,
  });

  final List<MediaItem> items;
  final void Function(MediaItem item, MediaFile? file) onSelection;
  final PageController? singlePhotoPages;
  final Widget fallback;

  @override
  State<_Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<_Gallery> {
  final _pages = PageController();
  int _index = 0;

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
    if (item.kind == MediaKind.photo) {
      return _Photo(
        pages: widget.items.length > 1 ? _pages : widget.singlePhotoPages,
        child: Center(
          child: BookmarkImage(
            image: ExternalImage(item.url.toString()),
            fit: BoxFit.contain,
            fallback: widget.fallback,
          ),
        ),
      );
    }
    if (index != _index) return const SizedBox.expand();
    return item.kind == MediaKind.video
        ? StreamPlayer(url: item.url, fallback: widget.fallback)
        : EmbeddedPlayer(
            url: item.url,
            isolateVideo: item.kind == MediaKind.webVideo,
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
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: 'Previous item',
              onPressed: _index > 0 ? () => _goTo(_index - 1) : null,
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Semantics(liveRegion: true, child: Text('${_index + 1} / $count')),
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
/// Let the photo handle the gesture and pass a single finger's horizontal
/// movement to PageView only when the whole photo fits.
class _Photo extends StatefulWidget {
  const _Photo({required this.pages, required this.child});

  final PageController? pages;
  final Widget child;

  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  final _transform = TransformationController();
  Drag? _drag;
  Offset? _start;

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
            widget.pages != null &&
                details.pointerCount == 1 &&
                _transform.value.getMaxScaleOnAxis() <= 1.001
            ? details.focalPoint
            : null;
      },
      onInteractionUpdate: (details) {
        // Wait for horizontal movement before starting the page drag.
        // Otherwise the scroller blocks the second finger of a pinch.
        if (_start case final start?) {
          final movement = details.focalPoint - start;
          if (movement.distance <= kTouchSlop) return;
          _start = null;
          if (movement.dx.abs() <= movement.dy.abs()) return;
          _drag = widget.pages!.position.drag(
            DragStartDetails(globalPosition: start),
            () => _drag = null,
          );
        }
        final dx = details.focalPointDelta.dx;
        _drag?.update(
          DragUpdateDetails(
            delta: Offset(dx, 0),
            primaryDelta: dx,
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
        final dx = details.velocity.pixelsPerSecond.dx;
        _drag?.end(
          DragEndDetails(
            velocity: Velocity(pixelsPerSecond: Offset(dx, 0)),
            primaryVelocity: dx,
          ),
        );
      },
      child: widget.child,
    );
  }
}
