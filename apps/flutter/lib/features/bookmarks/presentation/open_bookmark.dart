import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/router/app_router.dart';
import '../../settings/domain/settings_repository.dart';
import '../../settings/presentation/settings_view_model.dart';
import '../domain/entities/bookmark.dart';
import '../domain/media_link.dart';
import 'feed_host.dart';

const linkChannel = MethodChannel('com.byarchitect.linkstow/links');

Future<void> manageLinkDefaults(BuildContext context) async {
  try {
    await linkChannel.invokeMethod<void>('settings');
  } on Exception {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Open Linkstow in Android’s app settings to choose supported links.',
          ),
        ),
      );
    }
  }
}

/// Use the phone's preferred handler, excluding Linkstow itself on Android.
Future<void> openExternalLink(BuildContext context, String url) async {
  final uri = webUri(url);
  try {
    if (uri != null) {
      if (Platform.isAndroid) {
        await linkChannel.invokeMethod<void>('open', uri.toString());
        return;
      }
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    }
  } on Exception {
    // Android may have no handler for this link.
  }
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Couldn’t open this link.')));
  }
}

Future<void> openBookmark(
  BuildContext context,
  WidgetRef ref,
  Bookmark bookmark, {
  required FeedSource source,
}) async {
  if (bookmark.content case LinkContent(:final url)
      when ref.read(settingsViewModelProvider).modeFor(url) ==
          LinkOpenMode.externalBrowser) {
    return openExternalLink(context, url);
  }
  await context.push(Routes.viewer(bookmark.id, from: source.name));
}
