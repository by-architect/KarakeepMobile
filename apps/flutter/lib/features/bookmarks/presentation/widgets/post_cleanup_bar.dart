import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/error/failure.dart';
import '../../../auth/presentation/viewmodels/session_controller.dart';
import '../../../settings/domain/settings_repository.dart';
import '../../../settings/presentation/settings_view_model.dart';
import '../../bookmarks_providers.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/post_cleanup.dart';
import '../bookmark_actions.dart';
import '../state/home_feed_state.dart';
import '../viewmodels/home_feed_view_model.dart';

/// Check loaded bookmarks one at a time while the feed is on screen.
/// A dedicated Undo bar keeps other snackbars from committing a deletion.
class PostCleanupBar extends ConsumerStatefulWidget {
  const PostCleanupBar({
    super.key,
    required this.feed,
    required this.enabled,
    required this.drawerOpen,
  });

  final HomeFeedState feed;
  final Set<AutoRemoveScope> enabled;
  final bool drawerOpen;

  @override
  ConsumerState<PostCleanupBar> createState() => _PostCleanupBarState();
}

class _PostCleanupBarState extends ConsumerState<PostCleanupBar>
    with WidgetsBindingObserver {
  final _checked = <(String, String?)>{};
  Timer? _timer;
  Bookmark? _pending;
  bool _currentRoute = false;
  bool _busy = false;
  int _generation = 0;
  int _next = 0;

  bool get _active =>
      _currentRoute &&
      !widget.drawerOpen &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _currentRoute = ModalRoute.isCurrentOf(context) == true;
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(_schedule);
  }

  @override
  void didUpdateWidget(PostCleanupBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.feed.bookmarks != oldWidget.feed.bookmarks) _next = 0;
    if (widget.feed.scope != oldWidget.feed.scope ||
        (_pending != null && !widget.feed.bookmarks.contains(_pending))) {
      _cancel();
    }
    _schedule();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancel();
    super.dispose();
  }

  void _cancel() {
    _generation++;
    _next = 0;
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }

  void _schedule() {
    if (!_active) return _cancel();
    if (_busy ||
        _timer != null ||
        _pending != null ||
        widget.feed.status != FeedStatus.ready) {
      return;
    }
    final cleanup = PostCleanup(
      ref.read(bookmarksRepositoryProvider),
      widget.enabled,
    );
    while (_next < widget.feed.bookmarks.length) {
      final b = widget.feed.bookmarks[_next++];
      if (_checked.contains((b.id, b.url))) continue;
      final post = cleanup.candidate(b, widget.feed.scope);
      if (post == null) continue;
      final generation = _generation;
      _timer = Timer(const Duration(seconds: 1), () async {
        _timer = null;
        if (!_current(b, generation)) return _schedule();
        _busy = true;
        _checked.add((b.id, b.url));
        try {
          if (await cleanup.allows(b, widget.feed.scope) &&
              _current(b, generation) &&
              await ref.read(postRemovalCheckProvider)(post) &&
              _current(b, generation)) {
            setState(() => _pending = b);
            // Start counting only after the user can actually see Undo.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_pending != b || !_current(b, generation)) return;
              _timer = Timer(
                const Duration(seconds: 8),
                () => _commit(b, cleanup, generation),
              );
            });
          }
        } on Failure {
          // Unknown list membership protects this bookmark.
        } finally {
          _busy = false;
          if (mounted) _schedule();
        }
      });
      return;
    }
  }

  bool _current(Bookmark b, int generation) =>
      mounted &&
      _active &&
      generation == _generation &&
      ref.read(sessionControllerProvider).value != null &&
      identical(ref.read(autoRemoveSettingsProvider), widget.enabled) &&
      ref.read(homeFeedViewModelProvider).bookmarks.contains(b) &&
      !ref.read(bookmarkActionsProvider).isBeingDeleted(b.id);

  Future<void> _commit(Bookmark b, PostCleanup cleanup, int generation) async {
    _timer = null;
    _busy = true;
    setState(() => _pending = null);
    try {
      if (_current(b, generation) &&
          await cleanup.stillAllows(b, widget.feed.scope) &&
          _current(b, generation)) {
        final host = ref.read(homeFeedViewModelProvider.notifier);
        await ref.read(bookmarkActionsProvider).delete(host, b);
        if (mounted &&
            host.isActive &&
            host.items.isEmpty &&
            host.canLoadMore) {
          await host.loadMore();
        }
      }
    } on Failure catch (failure) {
      if (mounted && _active) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Couldn’t auto-remove bookmark. ${failure.message}'),
          ),
        );
      }
    } finally {
      _busy = false;
      if (mounted) _schedule();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(postRemovalCheckProvider);
    final bookmark = _pending;
    if (bookmark == null) return const SizedBox.shrink();
    return SafeArea(
      top: false,
      child: ListTile(
        title: const Text('Post removed. Deleting bookmark everywhere…'),
        subtitle: Text(
          bookmark.displayTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: TextButton(
          onPressed: () {
            setState(_cancel);
            _schedule();
          },
          child: const Text('Undo'),
        ),
      ),
    );
  }
}
