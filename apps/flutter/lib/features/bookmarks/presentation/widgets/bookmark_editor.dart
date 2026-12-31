import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/error/failure.dart';
import '../../../../core/theme/app_colors.dart';
import '../../bookmarks_providers.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/media_link.dart';
import '../feed_host.dart';

class BookmarkEditor extends ConsumerStatefulWidget {
  const BookmarkEditor({super.key, required this.bookmark, required this.host});

  final Bookmark bookmark;
  final BookmarkFeedHost host;

  @override
  ConsumerState<BookmarkEditor> createState() => _BookmarkEditorState();
}

class _BookmarkEditorState extends ConsumerState<BookmarkEditor> {
  late final _title = TextEditingController(text: widget.bookmark.title);
  late final _note = TextEditingController(text: widget.bookmark.note);
  late final _body = TextEditingController(
    text: switch (widget.bookmark.content) {
      LinkContent(:final url) => url,
      TextContent(:final text) => text,
      _ => null,
    },
  );
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final b = widget.bookmark;
    final body = _body.text.trim();
    if (b.content is LinkContent &&
        (webUri(body) == null || RegExp(r'\s').hasMatch(body))) {
      setState(() => _error = 'Enter a complete web address.');
      return;
    }
    if (b.content is TextContent && body.isEmpty) {
      setState(() => _error = 'Enter some text.');
      return;
    }
    String? change(TextEditingController field, String? original) =>
        field.text == (original ?? '') ? null : field.text.trim();
    final title = change(_title, b.title);
    final note = change(_note, b.note);
    final url = b.content is LinkContent ? change(_body, b.url) : null;
    final text = b.content is TextContent
        ? change(_body, (b.content as TextContent).text)
        : null;
    if (title == null && note == null && url == null && text == null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() => _saving = true);
    try {
      final saved = await ref
          .read(bookmarksRepositoryProvider)
          .editBookmark(b.id, title: title, note: note, url: url, text: text);
      widget.host.applyChange(saved);
      if (mounted) Navigator.pop(context, true);
    } on Failure catch (failure) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = failure.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.bookmark.content is LinkContent;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        backgroundColor: AppColors.popover,
        title: const Text('Edit bookmark'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _title,
              enabled: !_saving,
              decoration: InputDecoration(
                labelText: 'Title',
                hintText: widget.bookmark.displayTitle,
              ),
            ),
            if (link || widget.bookmark.content is TextContent)
              TextField(
                controller: _body,
                enabled: !_saving,
                maxLines: link ? 2 : 6,
                minLines: 1,
                keyboardType: link
                    ? TextInputType.url
                    : TextInputType.multiline,
                decoration: InputDecoration(
                  labelText: link ? 'Web address' : 'Text',
                ),
              ),
            TextField(
              controller: _note,
              enabled: !_saving,
              minLines: 1,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Note'),
            ),
            if (_error != null)
              Text(
                _error!,
                style: const TextStyle(color: AppColors.destructive),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    );
  }
}
