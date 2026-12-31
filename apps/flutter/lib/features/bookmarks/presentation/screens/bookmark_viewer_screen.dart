import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../settings/domain/settings_repository.dart';
import '../../../settings/presentation/device_orientation.dart';
import '../../../settings/presentation/settings_view_model.dart';
import '../../bookmarks_providers.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/media_link.dart';
import '../bookmark_ui_actions.dart';
import '../feed_host.dart';
import '../open_bookmark.dart';
import '../widgets/bookmark_image.dart';
import '../widgets/bookmark_media_view.dart';
import '../widgets/bookmark_page_views.dart';
import '../widgets/bookmark_sheets.dart';
import '../widgets/media_download_button.dart';
import '../widgets/viewer_actions.dart';

/// One vertical feed. Only the active bookmark loads its media, article or
/// live website. A manual view choice lasts until the next bookmark.
class BookmarkViewerScreen extends ConsumerStatefulWidget {
  const BookmarkViewerScreen({
    super.key,
    required this.bookmarkId,
    required this.source,
  }) : preview = null,
       onSave = null;

  /// A link opened from Android may not belong to the library yet.
  BookmarkViewerScreen.preview({
    super.key,
    required Bookmark link,
    required this.onSave,
  }) : bookmarkId = link.id,
       preview = link,
       source = FeedSource.home;

  final String bookmarkId;
  final FeedSource source;
  final Bookmark? preview;
  final VoidCallback? onSave;

  @override
  ConsumerState<BookmarkViewerScreen> createState() =>
      _BookmarkViewerScreenState();
}

class _BookmarkViewerScreenState extends ConsumerState<BookmarkViewerScreen> {
  late final PageController _pages;
  late int _index;
  String? _currentId;
  _View? _viewOverride;
  bool _controlsVisible = true;
  OrientationMode? _restoreOrientation;
  String? _readyId;
  String? _leavingId;
  String? _waitingForNextPage;
  AsyncValue<List<MediaItem>>? _pageMedia;
  bool _checkedPost = false;
  bool _failedPlayback = false;
  ({MediaItem item, MediaFile? file})? _selection;

  void _resetView([_View? view]) {
    _viewOverride = view;
    _readyId = null;
    _controlsVisible = true;
    _pageMedia = null;
    _checkedPost = false;
    _failedPlayback = false;
    _selection = null;
  }

  BookmarkFeedHost get _host => feedHost(ref, widget.source);

  @override
  void initState() {
    super.initState();
    _index = widget.preview == null
        ? math.max(0, _host.indexOf(widget.bookmarkId))
        : 0;
    _currentId = widget.bookmarkId;
    _pages = PageController(initialPage: _index, keepPage: false);
  }

  @override
  void dispose() {
    if (_restoreOrientation case final mode?) applyOrientation(mode);
    _pages.dispose();
    super.dispose();
  }

  void _rotate(bool portrait) {
    // Keep the override across bookmarks and view changes.
    _restoreOrientation ??= ref.read(settingsViewModelProvider).orientation;
    applyOrientation(
      portrait ? OrientationMode.landscape : OrientationMode.portrait,
    );
  }

  void _onPageChanged(int index, List<Bookmark> items) {
    final id = items.elementAtOrNull(index)?.id;
    if (_currentId == id && _index == index) return;
    setState(() {
      _index = index;
      _currentId = id;
      _resetView();
    });
  }

  // Arrow buttons deliberately skip reading and never count as a view.
  void _move(int direction, int count, {bool swipe = false}) {
    final target = _index + direction;
    if (target < 0 ||
        target >= count ||
        !_pages.hasClients ||
        _pages.position.isScrollingNotifier.value) {
      return;
    }
    _beginMove(swipe);
    _pages.animateToPage(
      target,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
    );
  }

  void _beginMove(bool swipe) {
    _waitingForNextPage = null;
    _leavingId = swipe && ref.read(settingsViewModelProvider).autoArchiveReels
        ? _readyId
        : null;
  }

  bool _onScroll(ScrollNotification event) {
    if (event.depth != 0 || event.metrics.axis != Axis.vertical) return false;
    if (event is ScrollStartNotification && event.dragDetails != null) {
      _beginMove(true);
    } else if (event is ScrollEndNotification && _leavingId != null) {
      final seenId = _leavingId!;
      _leavingId = null;
      if (_currentId == null) {
        _waitingForNextPage = seenId;
      } else if (seenId != _currentId) {
        _archiveSeen(seenId);
      }
    }
    return false;
  }

  void _archiveSeen(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _currentId == null ||
          _currentId == id ||
          widget.preview != null) {
        return;
      }
      final seen = _host.items.where((b) => b.id == id).firstOrNull;
      if (seen != null && !seen.archived) {
        archiveWithUndo(context, ref, _host, seen, silent: true);
      }
    });
  }

  /// After the feed changed, keep showing the same bookmark — or, if it was
  /// removed, whatever now sits at its position: the next one, or the
  /// loading page when the next ones aren't here yet. Runs during build;
  /// only the page jump waits for the frame.
  void _sync(List<Bookmark> items, int pageCount) {
    final id = _currentId;
    final byId = id == null ? -1 : items.indexWhere((b) => b.id == id);
    if (byId >= 0 && byId == _index) return;
    final target = byId >= 0 ? byId : _index.clamp(0, pageCount - 1);
    _index = target;
    _currentId = target < items.length ? items[target].id : null;
    if (id != _currentId) _resetView();
    final waiting = _waitingForNextPage;
    if (waiting != null && _currentId != null) {
      _waitingForNextPage = null;
      if (_currentId != waiting) _archiveSeen(waiting);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_index == target &&
          _pages.hasClients &&
          _pages.page?.round() != target) {
        _pages.jumpToPage(target);
      }
    });
  }

  /// Fetch the server's next page while a few loaded ones are still ahead —
  /// whether we got here by swiping or because archiving moved us along.
  void _loadMoreIfNear(FeedView feed, int visibleCount) {
    if (!feed.hasMore || feed.loadingMore || feed.error != null) return;
    if (_index < visibleCount - 3) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _host.loadMore();
    });
  }

  /// Show [b] again once Undo brings it back.
  void _showAgain(Bookmark b) {
    if (_currentId != b.id) _resetView();
    _currentId = b.id;
  }

  Future<void> _share(Bookmark b) async {
    final url = b.url;
    if (url == null) {
      if (b.content case TextContent(:final text)) {
        await SharePlus.instance.share(ShareParams(text: text));
      }
      return;
    }
    await SharePlus.instance.share(
      ShareParams(text: url, subject: b.displayTitle),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview;
    final FeedView feed = preview == null
        ? watchFeed(ref, widget.source)
        : (items: [preview], hasMore: false, loadingMore: false, error: null);
    final items = feed.items;
    final pageBuilder = ref.watch(bookmarkPageBuilderProvider);
    final pageCount = items.length + (feed.hasMore ? 1 : 0);
    if (pageCount == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
      return const Scaffold();
    }
    _sync(items, pageCount);
    _loadMoreIfNear(feed, items.length);
    final current = items.elementAtOrNull(_index);
    final content = current?.content;
    final link = content is LinkContent && hasMediaLink(content)
        ? content
        : null;
    final tryMedia = _viewOverride == null || _viewOverride == _View.media;
    final media = switch (content) {
      AssetContent(assetType: AssetKind.image, :final assetId) =>
        _pageMedia ??= AsyncData([MediaItem.imageAsset(assetId)]),
      _ when link != null && tryMedia =>
        _pageMedia ?? ref.watch(bookmarkMediaProvider(link)),
      _ => null,
    };
    final resolved = media?.value;
    final hasMedia = resolved != null && resolved.isNotEmpty;
    final showingMedia = hasMedia || media?.isLoading == true;
    // Reddit may only expose media after its live post loads.
    final inspectPost =
        tryMedia &&
        !showingMedia &&
        !_checkedPost &&
        link != null &&
        isRedditPost(link.url);
    final article =
        current != null &&
            preview == null &&
            content is LinkContent &&
            !showingMedia &&
            !inspectPost &&
            _viewOverride != _View.browser
        ? ref.watch(readerHtmlProvider(current.id))
        : null;
    final view = showingMedia
        ? _View.media
        : article?.value != null
        ? _View.reader
        : _View.browser;
    final waiting = article?.isLoading == true || inspectPost;
    final selection = _selection;
    final itemIndex = selection != null && hasMedia
        ? resolved.indexOf(selection.item)
        : -1;
    final item = itemIndex >= 0 ? selection?.item : resolved?.firstOrNull;
    final gallery = hasMedia && resolved.length > 1;
    final file = !hasMedia
        ? documentDownload(content)
        : itemIndex >= 0
        ? selection?.file
        : item?.download;
    final download = current != null && (hasMedia || file != null)
        ? MediaDownloadButton(
            bookmark: current,
            item: item,
            inGallery: gallery,
            file: file,
            title: gallery
                ? '${current.displayTitle} - ${itemIndex < 0 ? 1 : itemIndex + 1}'
                : current.displayTitle,
          )
        : null;
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final bottomInset = (gallery ? 48.0 : 0.0) + (item?.controlsHeight ?? 0.0);
    final height =
        MediaQuery.sizeOf(context).height -
        MediaQuery.paddingOf(context).vertical;
    final horizontal =
        !showingMedia || item?.usesFrame == true || height - bottomInset < 370;
    final position =
        '${_index + 1} / ${items.length}${feed.hasMore ? '+' : ''}';
    final controls = _controlsVisible || !hasMedia;
    final caption = showingMedia && (item?.usesFrame != true || portrait);
    final insets = !controls
        ? EdgeInsets.zero
        : !showingMedia
        ? EdgeInsets.only(top: 56, bottom: preview == null ? 56 : 0)
        : item?.usesFrame == true
        ? EdgeInsets.only(
            top: 56,
            bottom: preview == null ? (portrait ? 156 : 56) : 0,
          )
        : EdgeInsets.only(bottom: horizontal && preview == null ? 56 : 0);

    void selectView(_View next) {
      if (next == view && !waiting) return;
      setState(() {
        _resetView(next);
        _waitingForNextPage = _leavingId = null;
      });
      if (next == _View.media && link != null) {
        ref.invalidate(bookmarkMediaProvider(link));
      }
    }

    Widget page(int i) {
      if (i >= items.length) {
        return _MorePage(error: feed.error, onRetry: _host.loadMore);
      }
      final bookmark = items[i];
      if (i != _index) {
        final picture = bookmark.previewImage;
        return Center(
          child: picture != null
              ? BookmarkImage(image: picture, fit: BoxFit.contain)
              : const Icon(
                  Icons.bookmark_outline_rounded,
                  size: 48,
                  color: AppColors.muted,
                ),
        );
      }
      void ready(bool loaded) {
        if (mounted && _currentId == bookmark.id) {
          _readyId = loaded ? bookmark.id : null;
        }
      }

      if (showingMedia) {
        return Padding(
          padding: insets,
          child: BookmarkMediaView(
            media: media!,
            reelPages: _pages,
            controlsVisible: controls,
            onToggleControls: () =>
                setState(() => _controlsVisible = !controls),
            onReady: () => ready(true),
            // A playable-looking URL can still be blocked or expired.
            // Preserve a working gallery if just one of its items fails.
            onUnavailable: link == null || gallery || _viewOverride != null
                ? null
                : () {
                    if (!mounted ||
                        _currentId != bookmark.id ||
                        _viewOverride != null) {
                      return;
                    }
                    setState(() {
                      _resetView(_View.reader);
                      _failedPlayback = true;
                    });
                  },
            onSelection: (item, file) {
              if (mounted && _currentId == bookmark.id) {
                setState(() => _selection = (item: item, file: file));
              }
            },
            onRetry: () {
              setState(() => _resetView(_View.media));
              if (link != null) ref.invalidate(bookmarkMediaProvider(link));
            },
            onOriginal: link == null ? null : () => selectView(_View.browser),
          ),
        );
      }
      if (article?.isLoading == true) {
        return const Center(child: CircularProgressIndicator());
      }
      return Padding(
        padding: insets,
        child: pageBuilder(
          bookmark,
          view == _View.reader ? ViewerMode.reader : ViewerMode.browser,
          article: article?.value,
          onReady: (loaded) => ready(loaded && !_failedPlayback),
          onSwipe: (direction) {
            if (mounted && _currentId == bookmark.id) {
              _move(direction, pageCount, swipe: true);
            }
          },
          onRedditMedia: inspectPost
              ? (items) {
                  if (mounted &&
                      _currentId == bookmark.id &&
                      _viewOverride != _View.browser) {
                    setState(() {
                      _checkedPost = true;
                      if (items.isNotEmpty) _pageMedia = AsyncData(items);
                    });
                  }
                }
              : null,
        ),
      );
    }

    final viewer = Scaffold(
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: PageView.builder(
                controller: _pages,
                scrollDirection: Axis.vertical,
                physics: item?.kind == MediaKind.photo
                    ? const NeverScrollableScrollPhysics()
                    : null,
                itemCount: pageCount,
                onPageChanged: (i) => _onPageChanged(i, items),
                findChildIndexCallback: (key) {
                  if (key is! ValueKey<String?> || key.value == null) {
                    return null;
                  }
                  final i = items.indexWhere((b) => b.id == key.value);
                  return i < 0 ? null : i;
                },
                itemBuilder: (context, i) => KeyedSubtree(
                  key: ValueKey(items.elementAtOrNull(i)?.id),
                  child: page(i),
                ),
              ),
            ),
            if (controls && current != null && preview == null)
              ViewerActions(
                bookmark: current,
                position: position,
                media: caption,
                showSound: item != null && item.kind != MediaKind.photo,
                horizontal: horizontal,
                bottomInset: bottomInset,
                onPrevious: _index == 0 ? null : () => _move(-1, pageCount),
                onNext: _index + 1 == pageCount
                    ? null
                    : () => _move(1, pageCount),
                onLists: () =>
                    showListsSheet(context, host: _host, bookmark: current),
                onFavourite: () =>
                    favouriteWithUndo(context, ref, _host, current),
                onShare: () => _share(current),
                onBrowser: current.url == null
                    ? null
                    : () => openExternalLink(context, current.url!),
                onArchive: () => archiveWithUndo(
                  context,
                  ref,
                  _host,
                  current,
                  onUndo: () => _showAgain(current),
                ),
                onTags: () =>
                    showTagsSheet(context, host: _host, bookmark: current),
                onCopy: current.url == null
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: current.url!));
                        ScaffoldMessenger.of(context)
                          ..removeCurrentSnackBar()
                          ..showSnackBar(
                            const SnackBar(content: Text('Link copied')),
                          );
                      },
              ),
            if (controls)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 56,
                child: Material(
                  color: showingMedia ? Colors.black54 : AppColors.background,
                  child: Row(
                    children: [
                      const BackButton(),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              current == null ? 'Loading more…' : 'Reels',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (!caption && current != null)
                              Text(
                                '$position  ${current.displayTitle}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.mutedForeground,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (content is LinkContent)
                        _ViewMenu(
                          view: view,
                          media: link != null,
                          reader: preview == null,
                          missingReader:
                              article != null &&
                              !waiting &&
                              article.value == null,
                          onMode: selectView,
                        ),
                      ?download,
                      IconButton(
                        tooltip: portrait
                            ? 'Rotate to landscape'
                            : 'Rotate to portrait',
                        icon: const Icon(Icons.screen_rotation_rounded),
                        onPressed: () => _rotate(portrait),
                      ),
                      if (preview != null)
                        IconButton(
                          tooltip: 'Save bookmark',
                          icon: const Icon(Icons.bookmark_add_outlined),
                          onPressed: widget.onSave,
                        )
                      else if (current != null)
                        IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () => deleteWithUndo(
                            context,
                            ref,
                            _host,
                            current,
                            onUndo: () => _showAgain(current),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    final size = MediaQuery.sizeOf(context);
    return SnackBarTheme(
      data: SnackBarTheme.of(context).copyWith(
        insetPadding: EdgeInsets.fromLTRB(
          12,
          0,
          horizontal ? 12 : math.max(72.0, size.width - 332),
          math.min(height * .5, bottomInset + (horizontal ? 64 : 110)),
        ),
      ),
      child: viewer,
    );
  }
}

/// The page after the last loaded bookmark: a spinner while the server's
/// next page loads, or why it didn't.
class _MorePage extends StatelessWidget {
  const _MorePage({required this.error, required this.onRetry});

  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    if (error == null) {
      return const Center(
        child: SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 40,
              color: AppColors.muted,
            ),
            const SizedBox(height: 12),
            Text(
              error,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.mutedForeground),
            ),
            const SizedBox(height: 8),
            TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}

enum _View { media, browser, reader }

class _ViewMenu extends StatelessWidget {
  const _ViewMenu({
    required this.view,
    required this.media,
    required this.reader,
    required this.missingReader,
    required this.onMode,
  });

  final _View view;
  final bool media;
  final bool reader;
  final bool missingReader;
  final ValueChanged<_View> onMode;

  @override
  Widget build(BuildContext context) {
    const options = {
      _View.media: (Icons.perm_media_outlined, 'Media'),
      _View.reader: (Icons.chrome_reader_mode_outlined, 'Reader'),
      _View.browser: (Icons.public_rounded, 'Website'),
    };
    final available = [
      if (media) _View.media,
      if (reader && !missingReader) _View.reader,
      _View.browser,
    ];
    if (!reader && !media) return const SizedBox.shrink();
    final compact =
        MediaQuery.sizeOf(context).width < 375 ||
        MediaQuery.textScalerOf(context).scale(14) > 17;
    return GestureDetector(
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity.abs() < 80) return;
        final step = velocity < 0 ? 1 : -1;
        onMode(available[(available.indexOf(view) + step) % available.length]);
      },
      child: PopupMenuButton<_View>(
        tooltip: 'View',
        color: AppColors.popover,
        initialValue: view,
        onSelected: onMode,
        itemBuilder: (_) => [
          for (final mode in options.keys)
            if ((mode != _View.media || media) &&
                (mode != _View.reader || reader))
              CheckedPopupMenuItem(
                value: mode,
                checked: view == mode,
                enabled: mode != _View.reader || !missingReader,
                child: Text(
                  mode == _View.reader && missingReader
                      ? 'Reader unavailable'
                      : options[mode]!.$2,
                ),
              ),
        ],
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: AppColors.popover,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(options[view]!.$1, size: 19),
              if (!compact) ...[
                const SizedBox(width: 6),
                Text(
                  options[view]!.$2,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ],
              const Icon(Icons.expand_more_rounded, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}
