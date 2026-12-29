import 'package:flutter/services.dart';

import 'download_preferences.dart';

abstract final class DownloadStorage {
  static const _channel = MethodChannel('com.byarchitect.linkstow/downloads');

  static Future<DownloadFolder?> pickFolder(String? previous) async {
    final result = await _channel.invokeMapMethod<String, String>(
      'pickFolder',
      {'previous': previous},
    );
    return result == null ? null : (id: result['id']!, name: result['name']!);
  }

  static Future<void> releaseFolder(String id) =>
      _channel.invokeMethod<void>('releaseFolder', {'folder': id});

  /// Combine compatible local tracks into an MP4 without re-encoding.
  static Future<void> combineTracks({
    required String video,
    required String audio,
    required String output,
  }) => _channel.invokeMethod<void>('combineTracks', {
    'video': video,
    'audio': audio,
    'output': output,
  });

  /// With no folder the system asks where to save. Cancel returns null.
  static Future<String?> save({
    required String path,
    required String mimeType,
    required String? folder,
  }) async {
    Future<String?> write(String? destination) => _channel.invokeMethod<String>(
      'save',
      {'path': path, 'mimeType': mimeType, 'folder': destination},
    );

    try {
      return await write(folder);
    } on PlatformException catch (error) {
      // The folder may have moved or lost its grant. Offer Save As without
      // making the user download the whole file a second time.
      if (folder == null || error.code != 'folder_unavailable') rethrow;
      return write(null);
    }
  }
}
