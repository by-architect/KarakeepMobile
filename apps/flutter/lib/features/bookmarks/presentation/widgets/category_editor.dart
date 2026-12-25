import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/error/failure.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/inline_banner.dart';
import '../../../../core/widgets/primary_button.dart';
import '../../domain/entities/bookmark_scope.dart';
import '../state/lists_nav_state.dart';
import '../viewmodels/lists_nav_view_model.dart';

Future<CategoryScope?> showCategoryEditor(
  BuildContext context, {
  CategoryScope? category,
  required ValueChanged<BookmarkScope> onDeleted,
}) => showModalBottomSheet<CategoryScope>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: AppColors.card,
  builder: (_) => _CategoryEditor(category: category, onDeleted: onDeleted),
);

class _CategoryEditor extends ConsumerStatefulWidget {
  const _CategoryEditor({required this.category, required this.onDeleted});

  final CategoryScope? category;
  final ValueChanged<BookmarkScope> onDeleted;

  @override
  ConsumerState<_CategoryEditor> createState() => _CategoryEditorState();
}

class _CategoryEditorState extends ConsumerState<_CategoryEditor> {
  late final _name = TextEditingController(text: widget.category?.name);
  late final _lists = <String>{...?widget.category?.lists.keys};
  late final _tags = <String>{...?widget.category?.tags.keys};
  var _filter = '';
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final category = await ref
          .read(listsNavViewModelProvider.notifier)
          .saveCategory(
            id: widget.category?.id,
            name: _name.text,
            listIds: _lists,
            tagIds: _tags,
          );
      if (mounted) Navigator.pop(context, category);
    } on Failure catch (f) {
      _showError(f);
    }
  }

  Future<void> _delete(CategoryScope category) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.popover,
        title: Text('Delete ${category.name}?'),
        content: const Text('Your lists, tags and bookmarks will stay.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.destructive),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(listsNavViewModelProvider.notifier)
          .deleteCategory(category);
      if (!mounted) return;
      Navigator.pop(context);
      widget.onDeleted(category);
    } on Failure catch (f) {
      _showError(f);
    }
  }

  void _showError(Failure failure) {
    if (!mounted) return;
    setState(() {
      _error = failure.message;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(listsNavViewModelProvider);
    final category = widget.category;
    final problem = state.error ?? state.tagsError;
    final ready =
        state.status == ListsStatus.ready &&
        state.tagsLoaded &&
        problem == null;
    final lists = state.lists
        .where((e) => e.list.name.toLowerCase().contains(_filter))
        .toList();
    final tags = state.tags
        .where((t) => t.name.toLowerCase().contains(_filter))
        .toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: FractionallySizedBox(
          heightFactor: .9,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        category == null ? 'New category' : 'Edit category',
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (category != null)
                      IconButton(
                        tooltip: 'Delete category',
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          color: AppColors.destructive,
                        ),
                        onPressed: _busy ? null : () => _delete(category),
                      ),
                    IconButton(
                      tooltip: 'Close',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  children: [
                    const Text(
                      'Combine bookmarks from any selected list or tag. Categories are saved on this device.',
                      style: TextStyle(
                        fontSize: 14,
                        color: AppColors.mutedForeground,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _name,
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        labelText: 'Category name',
                      ),
                    ),
                    if (state.lists.length + state.tags.length > 8)
                      TextField(
                        onChanged: (text) =>
                            setState(() => _filter = text.trim().toLowerCase()),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search_rounded),
                          hintText: 'Find a list or tag',
                        ),
                      ),
                    if (problem != null) ...[
                      InlineBanner(message: problem),
                      TextButton(
                        onPressed: ref
                            .read(listsNavViewModelProvider.notifier)
                            .refresh,
                        child: const Text('Retry'),
                      ),
                    ] else if (!ready)
                      const LinearProgressIndicator()
                    else if (lists.isEmpty && tags.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          _filter.isEmpty
                              ? 'Create a list or tag in the drawer first.'
                              : 'No matching lists or tags.',
                        ),
                      )
                    else ...[
                      if (lists.isNotEmpty) _heading('Lists'),
                      for (final entry in lists)
                        _choice(
                          _lists,
                          entry.list.id,
                          '${entry.list.icon}  ${entry.list.name}',
                          depth: _filter.isEmpty ? entry.depth : 0,
                        ),
                      if (tags.isNotEmpty) _heading('Tags'),
                      for (final tag in tags)
                        _choice(_tags, tag.id, '#${tag.name}'),
                    ],
                  ],
                ),
              ),
              if (_error != null) InlineBanner(message: _error!),
              Padding(
                padding: const EdgeInsets.all(16),
                child: PrimaryButton(
                  label: category == null ? 'Create category' : 'Save changes',
                  loadingLabel: 'Saving…',
                  loading: _busy,
                  onPressed: ready ? _save : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(String name) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 4),
    child: Text(
      name,
      style: const TextStyle(
        color: AppColors.mutedForeground,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _choice(
    Set<String> selected,
    String id,
    String label, {
    int depth = 0,
  }) => CheckboxListTile(
    contentPadding: EdgeInsets.only(left: depth * 16.0),
    title: Text(label),
    value: selected.contains(id),
    activeColor: AppColors.primary,
    onChanged: (value) => setState(() {
      _error = null;
      value == true ? selected.add(id) : selected.remove(id);
    }),
  );
}
