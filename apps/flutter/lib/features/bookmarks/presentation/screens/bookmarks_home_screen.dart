import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/inline_banner.dart';
import '../../../settings/presentation/settings_view_model.dart';
import '../../bookmarks_providers.dart';
import '../../domain/entities/bookmark_scope.dart';
import '../../domain/entities/sort_order.dart';
import '../feed_host.dart';
import '../state/home_feed_state.dart';
import '../viewmodels/home_feed_view_model.dart';
import '../viewmodels/lists_nav_view_model.dart';
import '../widgets/add_bookmark.dart';
import '../widgets/bookmark_selection.dart';
import '../widgets/lists_drawer.dart';
import '../widgets/post_cleanup_bar.dart';

/// Home: the bookmark feed for the scope picked in the drawer.
class BookmarksHomeScreen extends ConsumerStatefulWidget {
  const BookmarksHomeScreen({super.key});

  @override
  ConsumerState<BookmarksHomeScreen> createState() =>
      _BookmarksHomeScreenState();
}

class _BookmarksHomeScreenState extends ConsumerState<BookmarksHomeScreen>
    with BookmarkSelection<BookmarksHomeScreen> {
  @override
  FeedSource get source => FeedSource.home;

  final _scrollController = ScrollController();
  bool _drawerOpen = false;

  HomeFeedViewModel get _vm => ref.read(homeFeedViewModelProvider.notifier);

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _select(BookmarkScope scope) {
    Navigator.of(context).pop(); // close the drawer
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _vm.selectScope(scope);
  }

  /// A list or tag was deleted from the drawer.
  void _scopeDeleted(BookmarkScope scope) {
    if (!mounted) return;
    if (scope is TagScope) _vm.forgetTag(scope.id);
    final current = ref.read(homeFeedViewModelProvider).scope;
    if (current == scope) {
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
      _vm.selectScope(const AllScope());
    } else if (current is GroupScope) {
      final updated = ref
          .read(listsNavViewModelProvider)
          .groups
          .where((group) => group == current)
          .firstOrNull;
      if (updated != null) _vm.selectScope(updated);
    }
  }

  Future<void> _refresh() => Future.wait([
    _vm.refresh(),
    ref.read(listsNavViewModelProvider.notifier).refresh(),
  ]);

  void _openSettings() {
    Navigator.of(context).pop(); // close the drawer
    context.push(Routes.settings);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(homeFeedViewModelProvider);
    final autoRemove = ref.watch(autoRemoveSettingsProvider);
    // Keep the drawer's data alive (and counting) while home is shown.
    ref.listen(
      listsNavViewModelProvider.select((s) => s.lists),
      (previous, next) => _vm.syncLists(previous ?? const [], next),
    );

    return selectionScope(
      Scaffold(
        onDrawerChanged: (open) {
          setState(() => _drawerOpen = open);
          if (open) {
            ref.read(listsNavViewModelProvider.notifier).refreshIfStale();
          }
        },
        drawer: selecting
            ? null
            : ListsDrawer(
                selected: state.scope,
                onSelect: _select,
                onScopeDeleted: _scopeDeleted,
                onOpenSettings: _openSettings,
              ),
        appBar: selecting
            ? selectionBar()
            : AppBar(
                backgroundColor: AppColors.background,
                surfaceTintColor: Colors.transparent,
                leading: Builder(
                  builder: (context) => IconButton(
                    tooltip: 'Lists',
                    icon: const Icon(Icons.menu_rounded),
                    onPressed: () => Scaffold.of(context).openDrawer(),
                  ),
                ),
                titleSpacing: 0,
                title: _ScopeTitle(scope: state.scope),
                actions: [
                  IconButton(
                    tooltip: 'Search',
                    icon: const Icon(Icons.search_rounded),
                    onPressed: () => context.push(Routes.search),
                  ),
                  _SortMenu(
                    sort: state.sort,
                    onChanged: (sort) {
                      if (_scrollController.hasClients) {
                        _scrollController.jumpTo(0);
                      }
                      _vm.setSort(sort);
                    },
                  ),
                  _FilterMenu(
                    showArchived: state.showArchived,
                    enabled: state.archivedFilterApplies,
                    onChanged: _vm.setShowArchived,
                    preventDuplicates: state.scope is ListScope
                        ? state.preventDuplicates
                        : null,
                    onDuplicatesChanged: _vm.setPreventDuplicates,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
        body: selecting
            ? _body(state)
            : RefreshIndicator(onRefresh: _refresh, child: _body(state)),
        bottomNavigationBar: selecting
            ? selectionActions()
            : autoRemove.isEmpty
            ? null
            : PostCleanupBar(
                key: ValueKey((ref.watch(accountKeyProvider), autoRemove)),
                feed: state,
                enabled: autoRemove,
                drawerOpen: _drawerOpen,
              ),
        floatingActionButton: selecting
            ? null
            : FloatingActionButton(
                tooltip: 'Add',
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.foreground,
                onPressed: () =>
                    showAddBookmarkSheet(context, ref, scope: state.scope),
                child: const Icon(Icons.add_rounded),
              ),
      ),
    );
  }

  Widget _body(HomeFeedState state) {
    switch (state.status) {
      case FeedStatus.loading:
        return const Center(
          child: SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      case FeedStatus.error:
        return _Message(
          icon: Icons.cloud_off_rounded,
          title: 'Couldn’t load bookmarks',
          body: state.error,
          action: TextButton(onPressed: _vm.retry, child: const Text('Retry')),
        );
      case FeedStatus.ready when state.bookmarks.isEmpty:
        return _Message(
          icon: Icons.bookmark_border_rounded,
          title: _emptyTitle(state.scope),
          body: state.archivedFilterApplies && !state.showArchived
              ? 'Archived items are hidden. Turn on “Show archived” to see them.'
              : null,
        );
      case FeedStatus.ready:
        return NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.extentAfter < 800) _vm.loadMore();
            return false;
          },
          child: ListView.separated(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            // Room at the end so the Add button never covers the last card.
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
            itemCount: state.bookmarks.length + 1,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, i) {
              if (i == state.bookmarks.length) return _footer(state);
              return selectableCard(state.bookmarks[i]);
            },
          ),
        );
    }
  }

  Widget _footer(HomeFeedState state) {
    if (state.loadMoreError != null) {
      return Column(
        children: [
          InlineBanner(message: state.loadMoreError!),
          TextButton(onPressed: _vm.loadMore, child: const Text('Try again')),
        ],
      );
    }
    if (state.hasMore) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return const SizedBox(height: 8);
  }

  static String _emptyTitle(BookmarkScope scope) => switch (scope) {
    AllScope() => 'No bookmarks yet',
    FavouritesScope() => 'No favorites yet',
    ArchivedScope() => 'Nothing archived',
    ListScope() => 'This list is empty',
    GroupScope() => 'This group is empty',
    TagScope(:final name) => 'Nothing tagged #$name',
  };
}

class _ScopeTitle extends StatelessWidget {
  const _ScopeTitle({required this.scope});

  final BookmarkScope scope;

  @override
  Widget build(BuildContext context) {
    final (String? emoji, String label) = switch (scope) {
      AllScope() => (null, 'All bookmarks'),
      FavouritesScope() => (null, 'Favorites'),
      ArchivedScope() => (null, 'Archived'),
      ListScope(:final icon, :final name) => (icon, name),
      GroupScope(:final name) => (null, name),
      TagScope(:final name) => (null, '#$name'),
    };
    return Row(
      children: [
        if (emoji != null) ...[
          Text(emoji, style: const TextStyle(fontSize: 20)),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// Sort by date added, title or website; "Reverse order" turns it around.
/// A dot on the icon when it isn't newest first.
class _SortMenu extends StatelessWidget {
  const _SortMenu({required this.sort, required this.onChanged});

  final FeedSort sort;
  final ValueChanged<FeedSort> onChanged;

  static String label(SortField field) => switch (field) {
    SortField.dateAdded => 'Date added',
    SortField.title => 'Title',
    SortField.website => 'Website',
  };

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<FeedSort>(
      tooltip: 'Sort',
      color: AppColors.popover,
      icon: Badge(
        isLabelVisible: !sort.isDefault,
        smallSize: 7,
        backgroundColor: AppColors.primary,
        child: const Icon(Icons.sort_rounded),
      ),
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final field in SortField.values)
          CheckedPopupMenuItem(
            value: sort.copyWith(field: field),
            checked: sort.field == field,
            child: Text(label(field)),
          ),
        const PopupMenuDivider(),
        CheckedPopupMenuItem(
          value: sort.copyWith(reversed: !sort.reversed),
          checked: sort.reversed,
          child: const Text('Reverse order'),
        ),
      ],
    );
  }
}

enum _Filter { archived, duplicates }

class _FilterMenu extends StatelessWidget {
  const _FilterMenu({
    required this.showArchived,
    required this.enabled,
    required this.onChanged,
    required this.preventDuplicates,
    required this.onDuplicatesChanged,
  });

  final bool showArchived;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final bool? preventDuplicates;
  final ValueChanged<bool> onDuplicatesChanged;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<_Filter>(
      tooltip: 'Filter',
      color: AppColors.popover,
      icon: Badge(
        isLabelVisible: enabled && showArchived,
        smallSize: 7,
        backgroundColor: AppColors.primary,
        child: const Icon(Icons.filter_list_rounded),
      ),
      onSelected: (choice) {
        switch (choice) {
          case _Filter.archived:
            onChanged(!showArchived);
          case _Filter.duplicates:
            onDuplicatesChanged(preventDuplicates == false);
        }
      },
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: _Filter.archived,
          checked: showArchived,
          enabled: enabled,
          child: const Text('Show archived'),
        ),
        if (preventDuplicates != null)
          CheckedPopupMenuItem(
            value: _Filter.duplicates,
            checked: preventDuplicates!,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Prevent duplicate links'),
                  SizedBox(height: 4),
                  Text(
                    'Block and hide links with the same address and tags in this list.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    // Scrollable so pull-to-refresh works on empty and error states too.
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 40, color: AppColors.muted),
                  const SizedBox(height: 12),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (body != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      body!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.4,
                        color: AppColors.mutedForeground,
                      ),
                    ),
                  ],
                  if (action != null) ...[const SizedBox(height: 8), action!],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
