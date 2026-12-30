import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../settings/domain/settings_repository.dart';
import '../../../settings/presentation/device_orientation.dart';
import '../../../settings/presentation/settings_view_model.dart';
import '../../bookmarks_providers.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/media_link.dart';
import '../bookmark_ui_actions.dart';
import '../feed_host.dart';
import '../widgets/bookmark_image.dart';
import '../widgets/bookmark_media_view.dart';
import '../widgets/bookmark_page_views.dart';
import '../widgets/bookmark_sheets.dart';
import '../widgets/media_controls.dart';
import '../widgets/media_download_button.dart';
import '../widgets/viewer_actions.dart';

/// Reads bookmarks one at a time, in the order of the feed they were opened
/// from. Swipe left/right, or up/down in Reels. The toolbar acts on the one
/// shown. Items the feed drops (e.g. archived while archived are hidden)
/// disappear here too and the next one slides in — from the server's next
/// page when the loaded ones run out. Closes when nothing is left.
class BookmarkViewerScreen extends ConsumerStatefulWidget {
  const BookmarkViewerScreen({
    super.key,
    required this.bookmarkId,
    required this.source,
  });

  final String bookmarkId;
  final FeedSource source;

  @override
  ConsumerState<BookmarkViewerScreen> createState() =>
      _BookmarkViewerScreenState();
}

class _BookmarkViewerScreenState extends ConsumerState<BookmarkViewerScreen> {
  late final PageController _pages;
  late int _index;

  /// The bookmark on screen; tracked by id so removals don't lose our place.
  /// Null on the page after the last one, while more are loading.
  String? _currentId;

  // A one-bookmark choice. Viewing the original post must not disable media
  // for the next bookmark.
  _View? _viewOverride;
  bool _reels = false;
  bool _minimized = false;
  OrientationMode? _restoreOrientation;
  String? _readyId;
  String? _leavingId;
  String? _waitingForNextPage;
  AsyncValue<List<MediaItem>>? _pageMedia;
  ({MediaItem item, MediaFile? file})? _selection;

  void _resetView([_View? view]) {
    _viewOverride = view;
    _readyId = null;
    _minimized = false;
    _pageMedia = null;
    _selection = null;
  }

  BookmarkFeedHost get _host => feedHost(ref, widget.source);

  List<Bookmark> _visible(List<Bookmark> items) =>
      _reels ? items.where(isReelCandidate).toList() : items;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsViewModelProvider);
    final items = _host.items;
    final first = items.where((b) => b.id == widget.bookmarkId).firstOrNull;
    _reels =
        settings.mediaLayout == MediaLayout.reels &&
        first != null &&
        isReelCandidate(first) &&
        (settings.viewerMode == ViewerMode.browser ||
            first.content is AssetContent);
    _index = _visible(items)
        .indexWhere((b) => b.id == widget.bookmarkId)
        .clamp(0, items.length);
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
    // Keep the override across swipes, layout changes and the original page.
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

  void _chooseLayout(MediaLayout layout) {
    setState(() {
      _reels = layout == MediaLayout.reels;
      _minimized = false;
      _leavingId = _waitingForNextPage = null;
    });
    ref.read(settingsViewModelProvider.notifier).setMediaLayout(layout);
  }

  // Only an actual drag of the outer pager counts as seeing a reel.
  // Gallery changes, retries, Undo and automatic page jumps never archive.
  bool _onScroll(ScrollNotification event) {
    if (!_reels || event.depth != 0 || event.metrics.axis != Axis.vertical) {
      return false;
    }
    if (event is ScrollStartNotification && event.dragDetails != null) {
      _waitingForNextPage = null;
      _leavingId = ref.read(settingsViewModelProvider).autoArchiveReels
          ? _readyId
          : null;
    } else if (event is ScrollEndNotification && _leavingId != null) {
      final seenId = _leavingId!;
      _leavingId = null;
      if (_currentId == null) {
        // A swipe to the loading page counts only if it finds another reel.
        _waitingForNextPage = seenId;
      } else if (seenId != _currentId) {
        _archiveSeen(seenId);
      }
    }
    return false;
  }

  void _archiveSeen(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_reels || _currentId == null || _currentId == id) return;
      final seen = _host.items.where((b) => b.id == id).firstOrNull;
      if (seen != null && !seen.archived) {
        archiveWithUndo(context, ref, _host, seen);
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

  Future<void> _openExternally(Bookmark b) async {
    final url = b.url;
    if (url == null) return;
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final feed = watchFeed(ref, widget.source);
    final items = _visible(feed.items);
    final mode = ref.watch(
      settingsViewModelProvider.select((s) => s.viewerMode),
    );
    final layout = ref.watch(
      settingsViewModelProvider.select((s) => s.mediaLayout),
    );
    final pageBuilder = ref.watch(bookmarkPageBuilderProvider);

    // One page per bookmark, plus one that waits for the server's next page.
    final pageCount = items.length + (feed.hasMore ? 1 : 0);
    if (pageCount == 0) {
      // Everything was archived or deleted away.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
      return const Scaffold();
    }
    _sync(items, pageCount);
    _loadMoreIfNear(feed, items.length);
    final current = _index < items.length ? items[_index] : null;
    final content = current?.content;
    final link = content is LinkContent && hasMediaLink(content)
        ? content
        : null;
    final view = _reels
        ? _View.media
        : _viewOverride ??
              switch (mode) {
                ViewerMode.reader => _View.reader,
                ViewerMode.browser =>
                  link == null ? _View.browser : _View.media,
              };
    // PageView can build neighbours during a swipe. Only resolve and play
    // media for the active page, and release its player when we move away.
    final media = switch (content) {
      AssetContent(assetType: AssetKind.image, :final assetId) =>
        _pageMedia ??= AsyncData([MediaItem.imageAsset(assetId)]),
      _ when link != null && view == _View.media =>
        _pageMedia ?? ref.watch(bookmarkMediaProvider(link)),
      _ => null,
    };
    final resolved = media?.value;
    final hasMedia = resolved != null && resolved.isNotEmpty;
    final singleVideo =
        hasMedia &&
        resolved.length == 1 &&
        resolved.single.kind != MediaKind.photo;
    final fullscreen =
        _reels ||
        (hasMedia &&
            !_minimized &&
            (layout == MediaLayout.fullScreen ||
                (layout == MediaLayout.automatic && singleVideo)));
    final selection = _selection;
    final itemIndex = selection != null && hasMedia
        ? resolved.indexOf(selection.item)
        : -1;
    final item = itemIndex >= 0 ? selection?.item : resolved?.firstOrNull;
    final gallery = hasMedia && resolved.length > 1;
    final file = media == null
        ? documentDownload(content)
        : itemIndex >= 0
        ? selection?.file
        : item?.download;
    final download = current != null && (media != null || file != null)
        ? MediaDownloadButton(
            bookmark: current,
            item: item,
            inGallery: gallery,
            file: file,
            title: gallery
                ? '${current.displayTitle} - ${itemIndex < 0 ? 1 : itemIndex + 1}'
                : current.displayTitle,
            fullscreen: fullscreen,
          )
        : null;
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final rotate = IconButton(
      tooltip: portrait ? 'Rotate to landscape' : 'Rotate to portrait',
      icon: const Icon(Icons.screen_rotation_rounded),
      onPressed: () => _rotate(portrait),
    );
    final controls = MediaControls(
      layout: _reels
          ? MediaLayout.reels
          : fullscreen
          ? MediaLayout.fullScreen
          : MediaLayout.standard,
      onLayout: _chooseLayout,
    );

    void selectView(_View selection) {
      // Re-selecting Media keeps the same gallery and its current item.
      if (selection == _View.media && hasMedia) return;
      setState(() {
        _resetView(link == null ? null : selection);
        _reels = layout == MediaLayout.reels && selection == _View.media;
        _leavingId = _waitingForNextPage = null;
      });
      if (selection == _View.media) {
        // An empty result showed the original page. Selecting Media again
        // should request a fresh copy of the post.
        if (link != null && resolved?.isEmpty == true) {
          ref.invalidate(bookmarkMediaProvider(link));
        }
      } else {
        final next = selection == _View.reader
            ? ViewerMode.reader
            : ViewerMode.browser;
        if (next != mode) {
          ref.read(settingsViewModelProvider.notifier).setViewerMode(next);
        }
      }
    }

    // A YouTube frame has its own buttons at both edges. Keep the entire
    // frame tappable and use the full height for video in landscape.
    final frameInsets = !_reels || item?.usesFrame != true
        ? EdgeInsets.zero
        : portrait
        ? const EdgeInsets.only(top: 56, bottom: 176)
        : const EdgeInsets.only(right: 216);

    Widget page(int i) {
      if (i >= items.length) {
        return _MorePage(error: feed.error, onRetry: _host.loadMore);
      }
      final bookmark = items[i];
      if (i != _index) {
        if (_reels) {
          final preview = bookmark.previewImage;
          return Center(
            child: preview == null
                ? const Icon(
                    Icons.play_circle_outline_rounded,
                    size: 48,
                    color: AppColors.muted,
                  )
                : BookmarkImage(image: preview, fit: BoxFit.contain),
          );
        }
        if (bookmark.content case final LinkContent neighbour
            when hasMediaLink(neighbour)) {
          return const SizedBox.expand();
        }
        return pageBuilder(bookmark, mode);
      }
      final redditFallback =
          resolved?.isEmpty == true && link != null && isRedditPost(link.url);
      if (media != null &&
          (resolved?.isEmpty != true || (_reels && !redditFallback))) {
        return Padding(
          padding: frameInsets,
          child: BookmarkMediaView(
            media: media,
            singlePhotoPages: fullscreen ? null : _pages,
            reelPages: _reels ? _pages : null,
            onReady: () {
              if (mounted && _currentId == bookmark.id) _readyId = bookmark.id;
            },
            onSelection: (item, file) {
              if (mounted && _currentId == bookmark.id) {
                setState(() => _selection = (item: item, file: file));
              }
            },
            onRetry: () {
              setState(() {
                _pageMedia = null;
                _selection = null;
                _readyId = null;
              });
              if (link != null) ref.invalidate(bookmarkMediaProvider(link));
            },
            onOriginal: link == null ? null : () => selectView(_View.browser),
          ),
        );
      }
      final original = pageBuilder(
        bookmark,
        view == _View.reader ? ViewerMode.reader : ViewerMode.browser,
        onRedditMedia: redditFallback
            ? (items) {
                if (mounted && _currentId == bookmark.id) {
                  setState(() => _pageMedia = AsyncData(items));
                }
              }
            : null,
      );
      // The Reddit fallback inspects the original post. Keep its WebView
      // from swallowing the vertical swipe before the player appears.
      return _reels ? IgnorePointer(child: original) : original;
    }

    final bottomInset = (gallery ? 48.0 : 0.0) + (item?.controlsHeight ?? 0.0);
    final actions = current == null
        ? null
        : _toolbar(
            current,
            '${_index + 1} / ${items.length}${feed.hasMore ? '+' : ''}',
            onOriginal: link == null ? null : () => selectView(_View.browser),
            bottomInset: bottomInset,
            showSound: item != null && item.kind != MediaKind.photo,
            frameInsets: frameInsets,
          );

    final viewer = PopScope(
      canPop: _reels || !fullscreen,
      onPopInvokedWithResult: (didPop, _) {
        // Reels goes straight back to its feed. A standalone full-screen
        // player still reveals the toolbar on the first Back.
        if (!didPop && fullscreen && !_reels) {
          setState(() => _minimized = true);
        }
      },
      child: Scaffold(
        appBar: fullscreen
            ? null
            : AppBar(
                backgroundColor: AppColors.background,
                surfaceTintColor: Colors.transparent,
                titleSpacing: 0,
                title: current == null
                    ? const Text(
                        'Loading more…',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    : _TitleMenu(
                        bookmark: current,
                        view: resolved?.isEmpty == true ? _View.browser : view,
                        offerMedia: link != null,
                        onMode: selectView,
                      ),
                actions: [
                  ?download,
                  if (hasMedia || current?.url != null) rotate,
                  if (hasMedia) controls,
                ],
              ),
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: PageView.builder(
                  controller: _pages,
                  scrollDirection: _reels ? Axis.vertical : Axis.horizontal,
                  // An unzoomed photo forwards drags to the right pager.
                  physics:
                      (_reels
                          ? item?.kind == MediaKind.photo
                          : fullscreen || (hasMedia && !singleVideo))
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
                    key: ValueKey(i < items.length ? items[i].id : null),
                    child: page(i),
                  ),
                ),
              ),
              if (_reels) ?actions,
              if (fullscreen)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Material(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(26),
                    child: Row(children: [?download, rotate, controls]),
                  ),
                ),
            ],
          ),
        ),
        bottomNavigationBar: fullscreen ? null : actions,
      ),
    );
    // Keep feedback and Undo away from the active player's controls,
    // the gallery arrows and the Reels side buttons even after a swipe.
    final snackBar = SnackBarTheme.of(context);
    final size = MediaQuery.sizeOf(context);
    // Limit notices to 320 logical pixels so they stay to the side of
    // portrait video on a landscape phone.
    final rightInset = _reels ? math.max(72.0, size.width - 332) : 12.0;
    final captionHeight = frameInsets.bottom > 0
        ? frameInsets.bottom
        : (size.height < 350 ? 56.0 : 92.0) +
              (link?.description?.trim().isNotEmpty == true ? 20 : 0);
    return SnackBarTheme(
      data: media == null
          ? snackBar
          : snackBar.copyWith(
              insetPadding: EdgeInsets.fromLTRB(
                12,
                0,
                rightInset,
                bottomInset + (_reels ? captionHeight : 8),
              ),
            ),
      child: viewer,
    );
  }

  Widget _toolbar(
    Bookmark current,
    String position, {
    required VoidCallback? onOriginal,
    required double bottomInset,
    required bool showSound,
    required EdgeInsets frameInsets,
  }) {
    return ViewerActions(
      bookmark: current,
      position: position,
      reels: _reels,
      showSound: showSound,
      frameInsets: frameInsets,
      bottomInset: bottomInset,
      onOriginal: onOriginal,
      onLists: () => showListsSheet(context, host: _host, bookmark: current),
      onFavourite: () => favouriteWithUndo(context, ref, _host, current),
      onShare: () => _share(current),
      onBrowser: current.url == null ? null : () => _openExternally(current),
      onArchive: () => archiveWithUndo(
        context,
        ref,
        _host,
        current,
        onUndo: () => _showAgain(current),
      ),
      onDelete: () => deleteWithUndo(
        context,
        ref,
        _host,
        current,
        onUndo: () => _showAgain(current),
      ),
      onTags: () => showTagsSheet(context, host: _host, bookmark: current),
      onCopy: current.url == null
          ? null
          : () {
              Clipboard.setData(ClipboardData(text: current.url!));
              ScaffoldMessenger.of(context)
                ..removeCurrentSnackBar()
                ..showSnackBar(const SnackBar(content: Text('Link copied')));
            },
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

class _TitleMenu extends StatelessWidget {
  const _TitleMenu({
    required this.bookmark,
    required this.view,
    required this.offerMedia,
    required this.onMode,
  });

  final Bookmark bookmark;
  final _View view;
  final bool offerMedia;
  final ValueChanged<_View> onMode;

  @override
  Widget build(BuildContext context) {
    final title = Text(
      bookmark.displayTitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
    );
    if (bookmark.content is! LinkContent) return title;

    return PopupMenuButton<_View>(
      tooltip: 'View',
      color: AppColors.popover,
      initialValue: view,
      onSelected: onMode,
      itemBuilder: (_) => [
        if (offerMedia)
          const PopupMenuItem(
            value: _View.media,
            child: ListTile(
              leading: Icon(Icons.perm_media_outlined),
              title: Text('Media'),
              subtitle: Text('Video player or gallery'),
            ),
          ),
        const PopupMenuItem(
          value: _View.browser,
          child: ListTile(
            leading: Icon(Icons.public_rounded),
            title: Text('Browser'),
            subtitle: Text('The live page'),
          ),
        ),
        const PopupMenuItem(
          value: _View.reader,
          child: ListTile(
            leading: Icon(Icons.chrome_reader_mode_outlined),
            title: Text('Reader'),
            subtitle: Text('Karakeep’s saved article'),
          ),
        ),
      ],
      child: Row(
        children: [
          Flexible(child: title),
          const SizedBox(width: 4),
          const Icon(Icons.expand_more_rounded, color: AppColors.muted),
          const SizedBox(width: 12),
        ],
      ),
    );
  }
}
