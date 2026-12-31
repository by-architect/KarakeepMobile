import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/error/failure.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../settings/presentation/settings_view_model.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/entities/bookmark_list.dart';
import '../bookmark_actions.dart';
import '../feed_host.dart';
import '../open_bookmark.dart';
import '../undo_snackbar.dart';
import '../viewmodels/lists_nav_view_model.dart';
import 'bookmark_card.dart';
import 'bookmark_editor.dart';
import 'bookmark_sheets.dart';
import 'create_list_tag.dart';
import 'swipeable_bookmark.dart';

/// Shared by list and search. Keep selection by ID, including across paging.
mixin BookmarkSelection<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  FeedSource get source;
  BookmarkFeedHost get _host => feedHost(ref, source);
  final _selected = <String>{};
  bool _busy = false;
  bool get selecting => _selected.isNotEmpty || _busy;

  void _toggle(Bookmark b) {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      if (!_selected.add(b.id)) _selected.remove(b.id);
    });
  }

  void _clear() {
    if (!_busy) setState(_selected.clear);
  }

  Widget selectionScope(Widget child) => PopScope(
    canPop: !selecting,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _clear();
    },
    child: child,
  );

  Widget selectableCard(Bookmark b) {
    final card = BookmarkCard(
      bookmark: b,
      selected: selecting ? _selected.contains(b.id) : null,
      onLongPress: () => _toggle(b),
      onTap: () => selecting
          ? _toggle(b)
          : openBookmark(context, ref, b, source: source),
    );
    return selecting
        ? Semantics(
            key: ValueKey(b.id),
            selected: _selected.contains(b.id),
            child: card,
          )
        : SwipeableBookmark(
            key: ValueKey(b.id),
            host: _host,
            bookmark: b,
            child: card,
          );
  }

  AppBar selectionBar() {
    final all = _host.items;
    return AppBar(
      leading: IconButton(
        tooltip: 'Cancel selection',
        icon: const Icon(Icons.close_rounded),
        onPressed: _busy ? null : _clear,
      ),
      titleSpacing: 0,
      title: Text(
        '${_selected.length} selected',
        style: const TextStyle(fontSize: 18),
      ),
      actions: [
        if (_selected.length == 1)
          IconButton(
            tooltip: 'Edit bookmark',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _busy ? null : _edit,
          ),
        IconButton(
          tooltip: 'Select all loaded',
          icon: const Icon(Icons.select_all_rounded),
          onPressed: _busy
              ? null
              : () => setState(() => _selected.addAll(all.map((b) => b.id))),
        ),
      ],
      bottom: _busy
          ? const PreferredSize(
              preferredSize: Size.fromHeight(2),
              child: LinearProgressIndicator(),
            )
          : null,
    );
  }

  List<Bookmark> get _chosen =>
      _host.items.where((b) => _selected.contains(b.id)).toList();

  Future<void> _edit() async {
    final bookmark = _chosen.firstOrNull;
    if (bookmark == null) return _clear();
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BookmarkEditor(bookmark: bookmark, host: _host),
    );
    if (mounted && saved == true) _clear();
  }

  Widget selectionActions() {
    final items = _chosen;
    final archive = items.any((b) => !b.archived);
    final favorite = items.any((b) => !b.favourited);
    Widget button(String label, IconData icon, VoidCallback run) => IconButton(
      tooltip: label,
      icon: Icon(icon),
      onPressed: _busy || items.isEmpty ? null : run,
    );
    return Material(
      color: AppColors.card,
      child: SafeArea(
        top: false,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            button(
              archive ? 'Archive' : 'Unarchive',
              archive ? Icons.archive_outlined : Icons.unarchive_outlined,
              () => _changeFlag(items, archive: archive),
            ),
            button(
              favorite ? 'Favorite' : 'Unfavorite',
              favorite ? Icons.star_outline_rounded : Icons.star_rounded,
              () => _changeFlag(items, favorite: favorite),
            ),
            button(
              'Add to list',
              Icons.playlist_add_rounded,
              () => _list(items),
            ),
            button('Add tag', Icons.tag_rounded, () => _tag(items)),
            button(
              'Delete',
              Icons.delete_outline_rounded,
              () => _delete(items),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _list(List<Bookmark> items) async {
    final list = await pickManualList(context);
    if (!mounted || list == null) return;
    await _apply(items, (actions, host, b) async {
      if (!(await actions.listIdsOf(b)).contains(list.id)) {
        await actions.setInList(host, b, list.id, member: true);
      }
    }, 'Added to ${list.name}');
  }

  Future<void> _tag(List<Bookmark> items) async {
    var input = '';
    final name = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Add tag'),
        content: TextField(
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Tag name'),
          onChanged: (s) => input = s,
          onSubmitted: (s) => Navigator.pop(dialog, s),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, input),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    final tag = name?.trim().replaceFirst(RegExp('^#'), '').trim();
    if (!mounted || tag == null || tag.isEmpty) return;
    await _apply(items, (actions, host, b) async {
      if (!b.tags.any((t) => t.name.toLowerCase() == tag.toLowerCase())) {
        await actions.attachTag(host, b, tag);
      }
    }, 'Added #$tag');
  }

  Future<void> _changeFlag(
    List<Bookmark> items, {
    bool? archive,
    bool? favorite,
  }) async {
    final targets = items
        .where(
          (b) => archive != null
              ? b.archived != archive
              : b.favourited != favorite,
        )
        .toList();
    final host = _host;
    final indices = <String, int>{};
    final actions = ref.read(bookmarkActionsProvider);
    final message = archive != null
        ? (archive ? 'Archived' : 'Unarchived')
        : (favorite! ? 'Added to favorites' : 'Removed from favorites');
    await _apply(
      targets,
      (actions, host, b) async {
        indices[b.id] = host.indexOf(b.id);
        if (archive != null) {
          await actions.toggleArchive(host, b);
        } else {
          await actions.toggleFavourite(host, b);
        }
      },
      message,
      undo: (b) async {
        if (archive != null) {
          await actions.undoArchive(host, b, indices[b.id]!);
        } else {
          await actions.undoFavourite(host, b, indices[b.id]!);
        }
      },
    );
  }

  /// Apply a single target state even when the selection was mixed. Preserve
  /// successful changes and leave just the failed rows selected for retry.
  Future<void> _apply(
    List<Bookmark> items,
    Future<void> Function(BookmarkActions, BookmarkFeedHost, Bookmark) change,
    String message, {
    Future<void> Function(Bookmark b)? undo,
  }) async {
    final host = _host;
    final actions = ref.read(bookmarkActionsProvider);
    final messenger = ScaffoldMessenger.of(context);
    final failed = <String>{};
    final changed = <Bookmark>[];
    String? error;
    setState(() => _busy = true);
    for (final b in items) {
      if (!mounted) return;
      try {
        await change(actions, host, b);
        changed.add(b);
      } on Failure catch (f) {
        failed.add(b.id);
        error ??= f.message;
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selected
        ..clear()
        ..addAll(failed);
    });
    final result = error == null
        ? '$message (${changed.length})'
        : '${failed.length} failed. $error';
    if (undo == null || changed.isEmpty) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(result)));
    } else {
      showUndoSnackBar(
        messenger,
        result,
        onUndo: () => _finishBatch(messenger, changed.reversed, undo),
      );
    }
  }

  Future<void> _delete(List<Bookmark> items) async {
    if (ref.read(settingsViewModelProvider).confirmDelete &&
        !await confirmDelete(context, items.first, count: items.length)) {
      return;
    }
    if (!mounted) return;
    final actions = ref.read(bookmarkActionsProvider);
    final host = _host;
    final messenger = ScaffoldMessenger.of(context);
    // Removing backwards leaves the original indexes valid when Undo
    // restores the whole selection from the start of the feed.
    final indices = {
      for (final b in items.reversed) b.id: actions.stageDelete(host, b),
    };
    _clear();
    showUndoSnackBar(
      messenger,
      'Deleted ${items.length}',
      onUndo: () {
        for (final b in items) {
          actions.undoDelete(host, b, indices[b.id]!);
        }
      },
      onCommit: () => _finishBatch(
        messenger,
        items,
        (b) => actions.commitDelete(host, b, indices[b.id]!),
      ),
    );
  }
}

Future<void> _finishBatch(
  ScaffoldMessengerState messenger,
  Iterable<Bookmark> items,
  Future<void> Function(Bookmark) change,
) async {
  var failed = 0;
  for (final b in items) {
    try {
      await change(b);
    } on Failure {
      failed++;
    }
  }
  if (failed > 0 && messenger.mounted) {
    messenger.showSnackBar(
      SnackBar(content: Text('Couldn’t update $failed bookmarks.')),
    );
  }
}

Future<BookmarkList?> pickManualList(BuildContext context) async {
  return showModalBottomSheet<BookmarkList>(
    context: context,
    useSafeArea: true,
    backgroundColor: AppColors.card,
    builder: (sheet) => Consumer(
      builder: (_, ref, _) {
        final lists = ref.watch(listsNavViewModelProvider).lists;
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('Add to list')),
              ListTile(
                leading: const Icon(Icons.add_rounded),
                title: const Text('New list'),
                onTap: () async {
                  final list = await showListEditor(sheet);
                  if (sheet.mounted && list?.canAddBookmarks == true) {
                    Navigator.pop(sheet, list);
                  }
                },
              ),
              for (final entry in lists)
                if (entry.list.canAddBookmarks)
                  ListTile(
                    contentPadding: EdgeInsets.only(
                      left: 16 + entry.indent,
                      right: 12,
                    ),
                    title: Text(
                      '${entry.level}${entry.list.icon}  ${entry.list.name}',
                    ),
                    onTap: () => Navigator.pop(sheet, entry.list),
                  ),
            ],
          ),
        );
      },
    ),
  );
}
