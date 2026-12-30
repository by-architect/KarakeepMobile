import 'package:flutter_riverpod/misc.dart';
import 'package:linkstow/core/downloads/download_preferences.dart';
import 'package:linkstow/features/settings/domain/settings_repository.dart';
import 'package:linkstow/features/settings/settings_providers.dart';

class InMemorySettings implements SettingsRepository {
  @override
  LinkOpenMode linkOpenMode = LinkOpenMode.inAppBrowser;
  @override
  ViewerMode viewerMode = ViewerMode.browser;
  @override
  MediaLayout mediaLayout = MediaLayout.reels;
  @override
  bool videoMuted = false;
  @override
  bool autoArchiveReels = false;
  @override
  OrientationMode orientation = OrientationMode.system;
  @override
  SwipeAction swipeRight = SwipeAction.archive;
  @override
  SwipeAction swipeLeft = SwipeAction.favourite;
  @override
  bool confirmDelete = true;
  final autoRemove = <String, Set<AutoRemoveScope>>{};
  @override
  Set<AutoRemoveScope> autoRemoveFor(String account) =>
      autoRemove[account] ?? const {};
  @override
  Future<void> setAutoRemoveFor(
    String account,
    Set<AutoRemoveScope> scopes,
  ) async => autoRemove[account] = scopes;
  @override
  DownloadPreferences downloads = const DownloadPreferences();

  @override
  Future<void> setLinkOpenMode(LinkOpenMode mode) async => linkOpenMode = mode;
  @override
  Future<void> setViewerMode(ViewerMode mode) async => viewerMode = mode;
  @override
  Future<void> setMediaLayout(MediaLayout layout) async => mediaLayout = layout;
  @override
  Future<void> setVideoMuted(bool value) async => videoMuted = value;
  @override
  Future<void> setAutoArchiveReels(bool value) async =>
      autoArchiveReels = value;
  @override
  Future<void> setOrientation(OrientationMode mode) async => orientation = mode;
  @override
  Future<void> setSwipeRight(SwipeAction action) async => swipeRight = action;
  @override
  Future<void> setSwipeLeft(SwipeAction action) async => swipeLeft = action;
  @override
  Future<void> setConfirmDelete(bool value) async => confirmDelete = value;
  @override
  Future<void> setDownloads(DownloadPreferences value) async => downloads = value;
}

class FakeCacheCleaner implements CacheCleaner {
  var cleared = 0;

  @override
  Future<void> clear() async => cleared++;
}

/// Overrides every settings provider that would touch the platform.
List<Override> settingsOverrides({
  InMemorySettings? settings,
  FakeCacheCleaner? cleaner,
}) =>
    [
      settingsRepositoryProvider.overrideWithValue(
        settings ?? InMemorySettings(),
      ),
      cacheCleanerProvider.overrideWithValue(cleaner ?? FakeCacheCleaner()),
      appVersionProvider.overrideWith((ref) async => '1.0.0 (1)'),
    ];
