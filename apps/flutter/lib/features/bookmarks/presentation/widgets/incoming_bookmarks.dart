import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/error/failure.dart';
import '../../../../core/theme/app_colors.dart';
import '../../domain/entities/bookmark.dart';
import '../../domain/entities/bookmark_list.dart';
import '../../domain/entities/bookmark_scope.dart';
import '../../domain/media_link.dart';
import '../../domain/social_post.dart';
import '../bookmark_actions.dart';
import '../open_bookmark.dart';
import '../screens/bookmark_viewer_screen.dart';
import '../viewmodels/home_feed_view_model.dart';
import 'bookmark_selection.dart';

/// Android sends plain text, a URL embedded in a caption, or one or more
/// content grants. The review dialog also offers to keep the entire note.
List<String> sharedLinks(String text) {
  final matches = RegExp(
    r'''https?://[^\s<>"\u201d]+''',
    caseSensitive: false,
  ).allMatches(text);
  final links = <String>{};
  for (final match in matches) {
    var url = match.group(0)!;
    if (text.trim() != url) {
      url = url.replaceFirst(RegExp(r'[.,!?;:]+$'), '');
      if (url.endsWith(')') &&
          ')'.allMatches(url).length > '('.allMatches(url).length) {
        url = url.substring(0, url.length - 1);
      }
    }
    if (webUri(url) != null) links.add(url);
  }
  return links.toList();
}

/// Installed only while signed in. The native queue also covers cold starts,
/// a login in progress, and another share arriving during a confirmation.
class IncomingBookmarks extends ConsumerStatefulWidget {
  const IncomingBookmarks({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<IncomingBookmarks> createState() => _IncomingBookmarksState();
}

class _IncomingBookmarksState extends ConsumerState<IncomingBookmarks> {
  bool _busy = false;
  bool _again = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      linkChannel.setMethodCallHandler((call) async {
        if (call.method == 'pending') _drain();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _drain());
    }
  }

  @override
  void dispose() {
    if (Platform.isAndroid) linkChannel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _drain() async {
    if (!mounted) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      while (mounted) {
        final item = await linkChannel.invokeMapMethod<String, Object?>('next');
        if (item == null || !mounted) break;
        if (item['view'] case final String address) {
          if (SocialSite.fromUrl(address) == null) continue;
          final bookmark = Bookmark(
            id: 'preview',
            createdAt: DateTime.now(),
            content: LinkContent(url: address),
          );
          final save = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (route) => BookmarkViewerScreen.preview(
                link: bookmark,
                onSave: () => Navigator.pop(route, true),
              ),
            ),
          );
          if (save == true && mounted) await _review(address, const []);
        } else {
          final text = (item['text'] as String? ?? '').trim();
          final files = (item['files'] as List? ?? const [])
              .whereType<String>()
              .toList();
          if (files.isEmpty && text.isEmpty) {
            _message('This share doesn’t contain a link, text, image or PDF.');
            continue;
          }
          await _review(text, files);
        }
      }
    } on PlatformException {
      if (mounted) _message('Couldn’t read the shared item.');
    } finally {
      _busy = false;
      if (_again) {
        _again = false;
        _drain();
      }
    }
  }

  void _message(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _review(String text, List<String> files) async {
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ShareReview(text: text, files: files),
    );
    if (!mounted || result == null) return;
    _message(result);
    await ref.read(homeFeedViewModelProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class ShareReview extends ConsumerStatefulWidget {
  const ShareReview({super.key, required this.text, required this.files});
  final String text;
  final List<String> files;

  @override
  ConsumerState<ShareReview> createState() => _ShareReviewState();
}

class _ShareReviewState extends ConsumerState<ShareReview> {
  late final _links = sharedLinks(widget.text);
  late bool _note = _links.isEmpty;
  late bool _includeText = widget.files.isEmpty;
  BookmarkList? _list;
  bool _busy = false;

  Future<void> _saveFile(
    BookmarkActions actions,
    String uri,
    BookmarkScope scope,
  ) async {
    final file = await linkChannel.invokeMapMethod<String, Object?>(
      'copy',
      uri,
    );
    if (file == null) throw const UnknownFailure('Couldn’t open the file.');
    final path = file['path']! as String;
    try {
      if (!mounted) return;
      await actions.create(
        (repo) => repo.createAsset(
          path,
          file['name']! as String,
          file['pdf'] == true ? AssetKind.pdf : AssetKind.image,
        ),
        scope: scope,
        manualList: scope is ListScope,
      );
    } finally {
      try {
        await File(path).delete();
      } on FileSystemException {
        // Android can also reclaim a cache file.
      }
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    final actions = ref.read(bookmarkActionsProvider);
    final list = _list;
    final scope = list == null
        ? const AllScope()
        : ListScope(id: list.id, name: list.name, icon: list.icon);
    var saved = 0;
    var failures = 0;
    String? message;
    Future<void> attempt(Future<void> Function() run) async {
      if (!mounted) return;
      try {
        await run();
        saved++;
      } on Exception catch (e) {
        failures++;
        message ??= switch (e) {
          Failure(:final message) => message,
          PlatformException(code: 'too_large', :final message) => message,
          _ => 'Couldn’t read the shared image or PDF.',
        };
      }
    }

    if (_includeText) {
      if (_note) {
        await attempt(
          () => actions.create(
            (repo) => repo.createNote(widget.text),
            scope: scope,
            manualList: list != null,
          ),
        );
      } else {
        for (final url in _links) {
          await attempt(
            () =>
                actions.createLink(url, scope: scope, manualList: list != null),
          );
        }
      }
    }
    for (final file in widget.files) {
      await attempt(() => _saveFile(actions, file, scope));
    }
    if (!mounted) return;
    Navigator.pop(
      context,
      failures == 0
          ? 'Saved $saved ${saved == 1 ? 'bookmark' : 'bookmarks'}'
          : 'Saved $saved. $failures failed. $message',
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      backgroundColor: AppColors.popover,
      title: const Text('Save to Linkstow'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.files.isNotEmpty)
            Text(
              '${widget.files.length} shared ${widget.files.length == 1 ? 'file' : 'files'}',
            ),
          if (widget.files.isNotEmpty && widget.text.isNotEmpty)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _includeText,
              title: const Text('Also save shared text'),
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _includeText = v!),
            ),
          if (_includeText) ...[
            Text(
              _note ? widget.text : _links.join('\n'),
              maxLines: 8,
              overflow: TextOverflow.ellipsis,
            ),
            if (_links.isNotEmpty &&
                (_links.length > 1 || _links.first != widget.text))
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Save entire text as a note'),
                value: _note,
                onChanged: _busy ? null : (v) => setState(() => _note = v),
              ),
          ],
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_list?.name ?? 'All bookmarks'),
            leading: const Icon(Icons.playlist_add_rounded),
            trailing: _list == null
                ? const Icon(Icons.chevron_right_rounded)
                : IconButton(
                    tooltip: 'Remove list',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _busy
                        ? null
                        : () => setState(() => _list = null),
                  ),
            onTap: _busy
                ? null
                : () async {
                    final list = await pickManualList(context);
                    if (mounted && list != null) setState(() => _list = list);
                  },
          ),
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Saving…' : 'Save'),
        ),
      ],
    ),
  );
}
