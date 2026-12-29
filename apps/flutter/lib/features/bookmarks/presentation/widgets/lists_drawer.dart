import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/error/failure.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../auth/auth_providers.dart';
import '../../domain/entities/bookmark_list.dart';
import '../../domain/entities/bookmark_scope.dart';
import '../state/lists_nav_state.dart';
import '../viewmodels/lists_nav_view_model.dart';
import 'create_list_tag.dart';
import 'delete_list_tag.dart';
import 'group_editor.dart';

/// Left drawer: pick what the feed shows. Every row carries
/// `unarchived / total`. Press and hold a list or tag for actions.
class ListsDrawer extends ConsumerWidget {
  const ListsDrawer({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.onScopeDeleted,
    required this.onOpenSettings,
  });

  /// Tags shown before "Show all".
  static const topTags = ListsNavViewModel.topTags;

  final BookmarkScope selected;
  final ValueChanged<BookmarkScope> onSelect;

  /// A list or tag is gone from the server; the feed may be showing it.
  final ValueChanged<BookmarkScope> onScopeDeleted;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(listsNavViewModelProvider);
    final vm = ref.read(listsNavViewModelProvider.notifier);

    Future<void> editGroup([GroupScope? group]) async {
      final saved = await showGroupEditor(
        context,
        group: group,
        onDeleted: onScopeDeleted,
      );
      if (context.mounted && saved != null) onSelect(saved);
    }

    Widget scopeRow(
      BookmarkScope scope, {
      required Widget leading,
      required String label,
      bool totalOnly = false,
      ValueChanged<Offset>? onLongPress,
    }) {
      return _ScopeRow(
        leading: leading,
        label: label,
        count: state.counts[scope.key],
        totalOnly: totalOnly,
        selected: scope == selected,
        onTap: () => onSelect(scope),
        onLongPress: onLongPress,
      );
    }

    /// Delete [scope] on the server via [delete], then tell the feed.
    Future<void> deleteScope(
      BookmarkScope scope,
      Future<void> Function() delete,
      String done,
    ) async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await delete();
        onScopeDeleted(scope);
        messenger.showSnackBar(SnackBar(content: Text(done)));
      } on Failure catch (f) {
        messenger.showSnackBar(SnackBar(content: Text(f.message)));
      }
    }

    Future<void> deleteList(BookmarkList list) async {
      final hasSublists = state.lists.any((e) => e.list.parentId == list.id);
      if (!await confirmDeleteList(context, list, hasSublists: hasSublists)) {
        return;
      }
      if (!context.mounted) return;
      await deleteScope(
        ListScope(id: list.id, name: list.name, icon: list.icon),
        () => vm.deleteList(list),
        'Deleted ${list.icon} ${list.name}',
      );
    }

    Future<void> deleteTag(TagSummary tag, Offset at) async {
      if (!await showDeleteMenu(context, at: at, label: 'Delete tag')) return;
      if (!context.mounted) return;
      if (!await confirmDeleteTag(context, tag)) return;
      if (!context.mounted) return;
      await deleteScope(
        TagScope(id: tag.id, name: tag.name),
        () => vm.deleteTag(tag),
        'Deleted #${tag.name}',
      );
    }

    return Drawer(
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(),
      width: 312,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _AccountHeader(),
            const Divider(),
            Expanded(
              child: RefreshIndicator(
                onRefresh: vm.refresh,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
                  children: [
                    scopeRow(
                      const AllScope(),
                      leading: const _RowIcon(Icons.inbox_rounded),
                      label: 'All bookmarks',
                    ),
                    scopeRow(
                      const FavouritesScope(),
                      leading: const _RowIcon(Icons.star_rounded),
                      label: 'Favorites',
                    ),
                    scopeRow(
                      const ArchivedScope(),
                      leading: const _RowIcon(Icons.archive_rounded),
                      label: 'Archived',
                      totalOnly: true,
                    ),
                    const _SectionHeader(title: 'GROUPS', legend: ''),
                    for (final group in state.groups)
                      Row(
                        children: [
                          Expanded(
                            child: scopeRow(
                              group,
                              leading: const _RowIcon(
                                Icons.folder_copy_outlined,
                              ),
                              label: group.name,
                              onLongPress: (_) => editGroup(group),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Edit ${group.name}',
                            icon: const _RowIcon(Icons.edit_outlined),
                            onPressed: () => editGroup(group),
                          ),
                        ],
                      ),
                    _AddRow(label: 'Add group', onTap: editGroup),
                    _SectionHeader(
                      title: 'LISTS',
                      legend: 'unarchived / total',
                      busy: state.counting,
                    ),
                    ..._lists(state, vm, deleteList),
                    _AddRow(
                      label: 'Add list',
                      onTap: () => showListEditor(context),
                    ),
                    const _SectionHeader(
                      title: 'TAGS',
                      legend: 'unarchived / total',
                    ),
                    if (!state.tagsLoaded)
                      const _Loading()
                    else if (state.tagsError != null)
                      _ErrorRetry(
                        message: state.tagsError!,
                        onRetry: vm.loadTags,
                      )
                    else if (state.tags.isEmpty)
                      const _Hint('No tags yet.')
                    else ...[
                      for (final tag
                          in state.showAllTags
                              ? state.tags
                              : state.tags.take(topTags))
                        scopeRow(
                          TagScope(id: tag.id, name: tag.name),
                          leading: const _RowIcon(Icons.tag_rounded),
                          label: tag.name,
                          onLongPress: (at) => deleteTag(tag, at),
                        ),
                      if (state.tags.length > topTags)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: vm.toggleAllTags,
                            child: Text(
                              state.showAllTags
                                  ? 'Show fewer'
                                  : 'Show all ${state.tags.length} tags',
                            ),
                          ),
                        ),
                    ],
                    _AddRow(
                      label: 'Add tag',
                      onTap: () => showCreateTagDialog(context),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(
                Icons.settings_outlined,
                color: AppColors.mutedForeground,
                size: 20,
              ),
              title: const Text('Settings', style: TextStyle(fontSize: 15)),
              onTap: onOpenSettings,
            ),
          ],
        ),
      ),
    );
  }

  Iterable<Widget> _lists(
    ListsNavState state,
    ListsNavViewModel vm,
    ValueChanged<BookmarkList> onDelete,
  ) sync* {
    if (state.error != null) {
      yield _ErrorRetry(message: state.error!, onRetry: vm.refresh);
    }
    if (state.lists.isEmpty) {
      if (state.status == ListsStatus.loading) yield const _Loading();
      if (state.status == ListsStatus.ready) yield const _Hint('No lists yet.');
      return;
    }
    for (final entry in state.visibleLists) {
      final list = entry.list;
      final scope = ListScope(id: list.id, name: list.name, icon: list.icon);
      yield _ListRow(
        key: ValueKey(scope.key),
        entry: entry,
        count: state.counts[scope.key],
        selected: scope == selected,
        collapsed: state.collapsed.contains(list.id),
        onToggle: () => vm.toggleList(list.id),
        onTap: () => onSelect(scope),
        onDelete: () => onDelete(list),
      );
    }
  }
}

enum _ListAction { add, edit, delete }

class _ListRow extends StatefulWidget {
  const _ListRow({
    super.key,
    required this.entry,
    required this.count,
    required this.selected,
    required this.collapsed,
    required this.onToggle,
    required this.onTap,
    required this.onDelete,
  });

  final ListEntry entry;
  final ItemCount? count;
  final bool selected;
  final bool collapsed;
  final VoidCallback onToggle;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  State<_ListRow> createState() => _ListRowState();
}

class _ListRowState extends State<_ListRow> {
  final _menu = GlobalKey<PopupMenuButtonState<_ListAction>>();

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final list = entry.list;
    final collapsed = widget.collapsed;
    return Padding(
      padding: EdgeInsets.only(left: entry.indent),
      child: Row(
        children: [
          SizedBox(
            width: 40,
            child: entry.hasChildren
                ? IconButton(
                    tooltip:
                        '${collapsed ? 'Expand' : 'Collapse'} ${list.name}',
                    onPressed: widget.onToggle,
                    icon: Icon(
                      collapsed
                          ? Icons.chevron_right_rounded
                          : Icons.expand_more_rounded,
                      color: AppColors.mutedForeground,
                      size: 20,
                    ),
                  )
                : entry.depth == 0
                ? null
                : const Icon(
                    Icons.subdirectory_arrow_right_rounded,
                    size: 16,
                    color: AppColors.muted,
                  ),
          ),
          Expanded(
            child: _ScopeRow(
              leading: _Emoji(list.icon),
              label: list.name,
              depth: entry.depth,
              smart: list.kind == ListKind.smart,
              count: widget.count,
              selected: widget.selected,
              onTap: widget.onTap,
              onLongPress: list.canManage
                  ? (_) => _menu.currentState?.showButtonMenu()
                  : null,
            ),
          ),
          SizedBox(
            width: 40,
            child: list.canManage
                ? PopupMenuButton<_ListAction>(
                    key: _menu,
                    tooltip: 'Manage ${list.name}',
                    color: AppColors.popover,
                    icon: const _RowIcon(Icons.more_vert_rounded),
                    onSelected: (action) {
                      switch (action) {
                        case _ListAction.add:
                          showListEditor(context, parentId: list.id);
                        case _ListAction.edit:
                          showListEditor(context, existing: list);
                        case _ListAction.delete:
                          widget.onDelete();
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: _ListAction.add,
                        child: ListTile(
                          leading: Icon(Icons.create_new_folder_outlined),
                          title: Text('Add sublist'),
                        ),
                      ),
                      PopupMenuItem(
                        value: _ListAction.edit,
                        child: ListTile(
                          leading: Icon(Icons.edit_outlined),
                          title: Text('Edit list'),
                        ),
                      ),
                      PopupMenuItem(
                        value: _ListAction.delete,
                        child: ListTile(
                          textColor: AppColors.destructive,
                          iconColor: AppColors.destructive,
                          leading: Icon(Icons.delete_outline_rounded),
                          title: Text('Delete list'),
                        ),
                      ),
                    ],
                  )
                : const Tooltip(
                    message: 'Shared list',
                    child: _RowIcon(Icons.people_outline_rounded),
                  ),
          ),
        ],
      ),
    );
  }
}

class _AccountHeader extends ConsumerWidget {
  const _AccountHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(currentSessionProvider);
    final host = Uri.tryParse(session.server.baseUrl)?.host ?? '';
    final name = session.user.displayName;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            AppConfig.appName,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: AppColors.popover,
                child: Text(
                  name.isEmpty ? '?' : name.characters.first.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.foreground,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14),
                    ),
                    Text(
                      host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.legend,
    this.busy = false,
  });

  final String title;

  /// What the numbers on the right mean.
  final String legend;

  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 20, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 12,
                letterSpacing: 0.4,
                color: AppColors.muted,
              ),
            ),
          ),
          if (busy)
            const Tooltip(
              message: 'Updating counts',
              child: SizedBox.square(
                dimension: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: AppColors.muted,
                ),
              ),
            ),
          const SizedBox(width: 8),
          Text(
            legend,
            maxLines: 1,
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}

class _ScopeRow extends StatefulWidget {
  const _ScopeRow({
    required this.leading,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.depth,
    this.smart = false,
    this.totalOnly = false,
  });

  final Widget leading;
  final String label;
  final ItemCount? count;
  final bool selected;
  final VoidCallback onTap;

  /// Gets where the finger is, to open a menu there.
  final ValueChanged<Offset>? onLongPress;
  final int? depth;
  final bool smart;

  /// Only the total shows: Archived (its unarchived count is always 0).
  final bool totalOnly;

  @override
  State<_ScopeRow> createState() => _ScopeRowState();
}

class _ScopeRowState extends State<_ScopeRow> {
  /// Where the current press went down; a long press opens its menu there.
  Offset? _pressedAt;

  Offset _center() {
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero));
  }

  @override
  Widget build(BuildContext context) {
    final countText = _countText();
    final onLongPress = widget.onLongPress;
    final selected = widget.selected;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Material(
        color: selected ? AppColors.card : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: widget.onTap,
          onTapDown: (d) => _pressedAt = d.globalPosition,
          onLongPress: onLongPress == null
              ? null
              : () => onLongPress(_pressedAt ?? _center()),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: widget.depth == null ? 12 : 4,
              vertical: 11,
            ),
            child: Row(
              children: [
                SizedBox(width: 22, child: Center(child: widget.leading)),
                SizedBox(width: widget.depth == null ? 12 : 6),
                // Label (+ smart badge) takes the free space so counts
                // line up on the right edge.
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              widget.label,
                              maxLines: widget.depth == null ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: selected
                                    ? AppColors.foreground
                                    : AppColors.mutedForeground,
                              ),
                            ),
                          ),
                          if (widget.smart)
                            const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: Icon(
                                Icons.bolt_rounded,
                                size: 14,
                                color: AppColors.muted,
                                semanticLabel: 'Smart list',
                              ),
                            ),
                        ],
                      ),
                      if ((widget.depth ?? 0) > 3)
                        Text(
                          'Level ${widget.depth! + 1}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.muted,
                          ),
                        ),
                    ],
                  ),
                ),
                if (countText != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 74),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          countText,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.muted,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String? _countText() {
    final count = widget.count;
    if (count == null) return null;
    if (widget.totalOnly) return '${count.total}';
    return '${count.unarchived ?? '…'} / ${count.total}';
  }
}

class _RowIcon extends StatelessWidget {
  const _RowIcon(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) =>
      Icon(icon, size: 20, color: AppColors.mutedForeground);
}

class _Emoji extends StatelessWidget {
  const _Emoji(this.emoji);

  final String emoji;

  @override
  Widget build(BuildContext context) =>
      Text(emoji, style: const TextStyle(fontSize: 17));
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(20),
      child: Center(
        child: SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Text(
        text,
        style: const TextStyle(fontSize: 13, color: AppColors.muted),
      ),
    );
  }
}

class _ErrorRetry extends StatelessWidget {
  const _ErrorRetry({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style: const TextStyle(fontSize: 13, color: AppColors.destructive),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

class _AddRow extends StatelessWidget {
  const _AddRow({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
        child: Row(
          children: [
            const SizedBox(
              width: 22,
              child: Center(
                child: Icon(
                  Icons.add_rounded,
                  size: 20,
                  color: AppColors.primary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              label,
              style: const TextStyle(fontSize: 15, color: AppColors.primary),
            ),
          ],
        ),
      ),
    );
  }
}
