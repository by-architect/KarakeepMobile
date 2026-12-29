import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/error/failure.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/inline_banner.dart';
import '../../../../core/widgets/primary_button.dart';
import '../../domain/entities/bookmark_list.dart';
import '../viewmodels/lists_nav_view_model.dart';

/// Returns the saved list, or null if the sheet was dismissed.
Future<BookmarkList?> showListEditor(
  BuildContext context, {
  BookmarkList? existing,
  String? parentId,
}) {
  return showModalBottomSheet<BookmarkList>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => _ListEditor(existing: existing, parentId: parentId),
  );
}

class _ListEditor extends ConsumerStatefulWidget {
  const _ListEditor({this.existing, this.parentId});

  final BookmarkList? existing;
  final String? parentId;

  @override
  ConsumerState<_ListEditor> createState() => _ListEditorState();
}

class _ListEditorState extends ConsumerState<_ListEditor> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _icon = TextEditingController(text: widget.existing?.icon ?? '📋');
  late final _query = TextEditingController(text: widget.existing?.query);
  late final _description = TextEditingController(
    text: widget.existing?.description,
  );
  late var _kind = widget.existing?.kind ?? ListKind.manual;
  late String? _parentId = widget.existing?.parentId ?? widget.parentId;
  var _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _icon.dispose();
    _query.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final icon = _icon.text.trim();
    final query = _query.text.trim();
    final description = _description.text.trim();
    final problem = switch (()) {
      _ when name.isEmpty => 'Give the list a name.',
      _ when name.length > 100 => 'Names can be at most 100 characters.',
      _ when description.length > 500 =>
        'Descriptions can be at most 500 characters.',
      _ when icon.isEmpty => 'Pick an emoji for the list.',
      _ when _kind == ListKind.smart && query.isEmpty =>
        'A smart list needs a search query.',
      _ => null,
    };
    if (problem != null) return setState(() => _error = problem);

    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final vm = ref.read(listsNavViewModelProvider.notifier);
      final existing = widget.existing;
      final list = existing == null
          ? await vm.createList(
              name: name,
              icon: icon,
              kind: _kind,
              query: _kind == ListKind.smart ? query : null,
              parentId: _parentId,
              description: description.isEmpty ? null : description,
            )
          : await vm.editList(
              BookmarkList(
                id: existing.id,
                name: name,
                icon: icon,
                kind: existing.kind,
                query: existing.kind == ListKind.smart ? query : null,
                parentId: _parentId,
                description: description.isEmpty ? null : description,
              ),
            );
      if (!mounted) return;
      navigator.pop(list);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${existing == null ? 'Created' : 'Saved'} ${list.icon} ${list.name}',
          ),
        ),
      );
    } on Failure catch (f) {
      if (mounted) setState(() => _error = f.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    final options = ref
        .watch(listsNavViewModelProvider)
        .possibleParents(widget.existing?.id);
    final missing =
        _parentId != null && !options.any((e) => e.list.id == _parentId);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              editing
                  ? 'Edit list'
                  : widget.parentId == null
                  ? 'New list'
                  : 'New sublist',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                SizedBox(
                  width: 64,
                  child: _Field(
                    controller: _icon,
                    hint: '📋',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 22),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _Field(
                    controller: _name,
                    hint: 'Name',
                    autofocus: !editing,
                    onSubmitted: (_) => _save(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _Field(controller: _description, hint: 'Description (optional)'),
            const SizedBox(height: 16),
            if (!editing)
              SegmentedButton<ListKind>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ListKind.manual, label: Text('Manual')),
                  ButtonSegment(
                    value: ListKind.smart,
                    label: Text('Smart'),
                    icon: Icon(Icons.bolt_rounded, size: 16),
                  ),
                ],
                selected: {_kind},
                onSelectionChanged: (s) => setState(() => _kind = s.single),
              ),
            if (!editing) const SizedBox(height: 8),
            Text(
              _kind == ListKind.manual
                  ? (editing
                        ? 'Manual list'
                        : 'You add bookmarks to it yourself.')
                  : (editing
                        ? 'Smart list query'
                        : 'Fills itself with everything matching a search.'),
              style: const TextStyle(fontSize: 13, color: AppColors.muted),
            ),
            if (_kind == ListKind.smart) ...[
              const SizedBox(height: 12),
              _Field(
                controller: _query,
                hint: 'e.g. #reading -is:archived',
                style: const TextStyle(fontFamily: 'monospace', fontSize: 15),
              ),
            ],
            if (options.isNotEmpty || _parentId != null) ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _parentId ?? '',
                isExpanded: true,
                dropdownColor: AppColors.popover,
                decoration: _decoration(null, label: 'Inside'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('Top level')),
                  if (missing)
                    DropdownMenuItem(
                      value: _parentId,
                      enabled: false,
                      child: const Text('Choose another parent'),
                    ),
                  for (final e in options)
                    DropdownMenuItem(
                      value: e.list.id,
                      child: Padding(
                        padding: EdgeInsets.only(left: e.indent),
                        child: Text(
                          '${e.level}${e.list.icon} ${e.list.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                ],
                onChanged: (v) =>
                    setState(() => _parentId = v == '' ? null : v),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              InlineBanner(message: _error!),
            ],
            const SizedBox(height: 20),
            PrimaryButton(
              label: editing ? 'Save changes' : 'Create list',
              loadingLabel: 'Saving…',
              loading: _saving,
              onPressed: _save,
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showCreateTagDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _CreateTagDialog(),
  );
}

class _CreateTagDialog extends ConsumerStatefulWidget {
  const _CreateTagDialog();

  @override
  ConsumerState<_CreateTagDialog> createState() => _CreateTagDialogState();
}

class _CreateTagDialogState extends ConsumerState<_CreateTagDialog> {
  final _name = TextEditingController();
  var _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim().replaceFirst(RegExp('^#'), '');
    if (name.isEmpty) return setState(() => _error = 'Type a tag name.');
    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final tag = await ref
          .read(listsNavViewModelProvider.notifier)
          .createTag(name);
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text('Created #${tag.name}')));
    } on Failure catch (f) {
      if (mounted) setState(() => _error = f.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.popover,
      title: const Text('New tag'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Field(
            controller: _name,
            hint: 'Tag name',
            autofocus: true,
            prefix: '#',
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            InlineBanner(message: _error!),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Create'),
        ),
      ],
    );
  }
}

InputDecoration _decoration(String? hint, {String? prefix, String? label}) =>
    InputDecoration(
      hintText: hint,
      labelText: label,
      prefixText: prefix,
      filled: true,
      fillColor: AppColors.input.withValues(alpha: 0.6),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
    );

class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.hint,
    this.autofocus = false,
    this.textAlign = TextAlign.start,
    this.style,
    this.prefix,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final bool autofocus;
  final TextAlign textAlign;
  final TextStyle? style;
  final String? prefix;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      autofocus: autofocus,
      textAlign: textAlign,
      style: style ?? const TextStyle(fontSize: 16),
      decoration: _decoration(hint, prefix: prefix),
      onSubmitted: onSubmitted,
    );
  }
}
