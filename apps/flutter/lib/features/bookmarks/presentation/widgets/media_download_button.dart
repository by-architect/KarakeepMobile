import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/error/failure.dart';
import '../../../settings/presentation/settings_view_model.dart';
import '../../bookmarks_providers.dart';
import '../../domain/media_link.dart';

class MediaDownloadButton extends StatelessWidget {
  const MediaDownloadButton({
    super.key,
    required this.file,
    required this.title,
    required this.fullscreen,
  });

  final MediaFile file;
  final String? title;
  final bool fullscreen;

  @override
  Widget build(BuildContext context) {
    Future<void> start() async {
      final message = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _DownloadDialog(file: file, title: title),
      );
      if (message == null || !context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          // Leave the gallery arrows and the player controls tappable.
          margin: EdgeInsets.fromLTRB(16, 0, 16, file.video ? 104 : 56),
        ),
      );
    }

    const icon = Icon(Icons.download_rounded);
    return fullscreen
        ? IconButton.filledTonal(
            tooltip: 'Download',
            icon: icon,
            onPressed: start,
          )
        : IconButton(tooltip: 'Download', icon: icon, onPressed: start);
  }
}

class _DownloadDialog extends ConsumerStatefulWidget {
  const _DownloadDialog({required this.file, required this.title});

  final MediaFile file;
  final String? title;

  @override
  ConsumerState<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends ConsumerState<_DownloadDialog> {
  final _cancel = Completer<void>();
  int? _percent;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final preferences = ref.read(settingsViewModelProvider).downloads;
    String? message;
    try {
      final name = await ref
          .read(mediaDownloaderProvider)
          .download(
            widget.file,
            title: widget.title,
            folder: preferences.destination,
            cancel: _cancel.future,
            onProgress: (received, total) {
              final percent = total > 0
                  ? (received * 100 ~/ total).clamp(0, 100)
                  : null;
              if (mounted && percent != _percent) {
                setState(() => _percent = percent);
              }
            },
            onSaving: () {
              if (mounted) setState(() => _saving = true);
            },
          );
      if (name != null) message = 'Saved $name';
    } on Failure catch (error) {
      message = error.message;
    }
    if (mounted && !_cancel.isCompleted) Navigator.pop(context, message);
  }

  void _stop() {
    if (_saving || _cancel.isCompleted) return;
    _cancel.complete();
    Navigator.pop(context);
  }

  @override
  void dispose() {
    if (!_saving && !_cancel.isCompleted) _cancel.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = _saving ? null : _percent;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stop();
      },
      child: AlertDialog(
        title: Text(
          _saving
              ? 'Saving…'
              : widget.file.video
              ? 'Downloading video'
              : 'Downloading photo',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(
              value: progress == null ? null : progress / 100,
            ),
            if (progress != null) ...[
              const SizedBox(height: 12),
              Text('$progress%'),
            ],
          ],
        ),
        actions: [
          if (!_saving)
            TextButton(onPressed: _stop, child: const Text('Cancel')),
        ],
      ),
    );
  }
}
