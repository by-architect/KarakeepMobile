import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/downloads/download_preferences.dart';
import '../../../core/downloads/download_storage.dart';
import '../../auth/presentation/viewmodels/session_controller.dart';
import '../../bookmarks/bookmarks_providers.dart';
import '../../bookmarks/domain/social_post.dart';
import '../domain/settings_repository.dart';
import '../settings_providers.dart';

class SettingsState {
  const SettingsState({
    required this.linkOpenMode,
    required this.siteDefaults,
    required this.videoMuted,
    required this.autoArchiveReels,
    required this.orientation,
    required this.swipeRight,
    required this.swipeLeft,
    required this.confirmDelete,
    required this.downloads,
    this.clearingCache = false,
  });

  final LinkOpenMode linkOpenMode;
  final Map<SocialSite, LinkOpenMode> siteDefaults;

  LinkOpenMode modeFor(String url) =>
      siteDefaults[SocialSite.fromUrl(url)] ?? linkOpenMode;
  final bool videoMuted;
  final bool autoArchiveReels;
  final OrientationMode orientation;
  final SwipeAction swipeRight;
  final SwipeAction swipeLeft;
  final bool confirmDelete;
  final DownloadPreferences downloads;
  final bool clearingCache;

  SettingsState copyWith({
    LinkOpenMode? linkOpenMode,
    Map<SocialSite, LinkOpenMode>? siteDefaults,
    bool? videoMuted,
    bool? autoArchiveReels,
    OrientationMode? orientation,
    SwipeAction? swipeRight,
    SwipeAction? swipeLeft,
    bool? confirmDelete,
    DownloadPreferences? downloads,
    bool? clearingCache,
  }) => SettingsState(
    linkOpenMode: linkOpenMode ?? this.linkOpenMode,
    siteDefaults: siteDefaults ?? this.siteDefaults,
    videoMuted: videoMuted ?? this.videoMuted,
    autoArchiveReels: autoArchiveReels ?? this.autoArchiveReels,
    orientation: orientation ?? this.orientation,
    swipeRight: swipeRight ?? this.swipeRight,
    swipeLeft: swipeLeft ?? this.swipeLeft,
    confirmDelete: confirmDelete ?? this.confirmDelete,
    downloads: downloads ?? this.downloads,
    clearingCache: clearingCache ?? this.clearingCache,
  );
}

/// Device settings. "Show archived" isn't here: it belongs to the home feed
/// view model, which the settings screen drives directly so both stay in sync.
///
/// Kept alive: the feed (swipe actions) and viewer read it all the time.
class SettingsViewModel extends Notifier<SettingsState> {
  SettingsRepository get _repo => ref.read(settingsRepositoryProvider);

  @override
  SettingsState build() {
    final repo = ref.watch(settingsRepositoryProvider);
    return SettingsState(
      linkOpenMode: repo.linkOpenMode,
      siteDefaults: repo.siteDefaults,
      videoMuted: repo.videoMuted,
      autoArchiveReels: repo.autoArchiveReels,
      orientation: repo.orientation,
      swipeRight: repo.swipeRight,
      swipeLeft: repo.swipeLeft,
      confirmDelete: repo.confirmDelete,
      downloads: repo.downloads,
    );
  }

  Future<void> setLinkOpenMode(LinkOpenMode mode) async {
    state = state.copyWith(linkOpenMode: mode);
    await _repo.setLinkOpenMode(mode);
  }

  Future<void> setSiteDefault(SocialSite site, LinkOpenMode? value) async {
    final next = {...state.siteDefaults};
    if (value == null) {
      next.remove(site);
    } else {
      next[site] = value;
    }
    state = state.copyWith(siteDefaults: next);
    await _repo.setSiteDefaults(next);
  }

  Future<void> setVideoMuted(bool value) async {
    state = state.copyWith(videoMuted: value);
    await _repo.setVideoMuted(value);
  }

  Future<void> setAutoArchiveReels(bool value) async {
    state = state.copyWith(autoArchiveReels: value);
    await _repo.setAutoArchiveReels(value);
  }

  Future<void> setOrientation(OrientationMode mode) async {
    state = state.copyWith(orientation: mode);
    await _repo.setOrientation(mode);
  }

  Future<void> setSwipeRight(SwipeAction action) async {
    state = state.copyWith(swipeRight: action);
    await _repo.setSwipeRight(action);
  }

  Future<void> setSwipeLeft(SwipeAction action) async {
    state = state.copyWith(swipeLeft: action);
    await _repo.setSwipeLeft(action);
  }

  Future<void> setConfirmDelete(bool value) async {
    state = state.copyWith(confirmDelete: value);
    await _repo.setConfirmDelete(value);
  }

  Future<void> chooseDownloadFolder() async {
    final folder = await DownloadStorage.pickFolder(state.downloads.folder?.id);
    if (folder == null || !ref.mounted) return;
    await _setDownloads(
      DownloadPreferences(folder: folder, askEveryTime: false),
    );
  }

  Future<void> setAskEveryTime(bool ask) async {
    final folder = state.downloads.folder;
    if (!ask && folder == null) return chooseDownloadFolder();
    await _setDownloads(DownloadPreferences(folder: folder, askEveryTime: ask));
  }

  Future<void> forgetDownloadFolder() =>
      _setDownloads(const DownloadPreferences());

  Future<void> _setDownloads(DownloadPreferences value) async {
    final previous = state.downloads.folder;
    await _repo.setDownloads(value);
    if (ref.mounted) state = state.copyWith(downloads: value);
    if (previous != null && previous.id != value.folder?.id) {
      await DownloadStorage.releaseFolder(previous.id);
    }
  }

  /// Completes when done, so the screen can confirm with a snackbar.
  Future<void> clearCache() async {
    if (state.clearingCache) return;
    state = state.copyWith(clearingCache: true);
    try {
      await ref.read(cacheCleanerProvider).clear();
    } finally {
      if (ref.mounted) state = state.copyWith(clearingCache: false);
    }
  }

  Future<void> signOut() =>
      ref.read(sessionControllerProvider.notifier).signOut();
}

final settingsViewModelProvider =
    NotifierProvider<SettingsViewModel, SettingsState>(SettingsViewModel.new);

/// Unlike device-wide playback preferences, permission to change a library
/// belongs to the signed-in account on this server.
class AutoRemoveSettings extends Notifier<Set<AutoRemoveScope>> {
  @override
  Set<AutoRemoveScope> build() => ref
      .watch(settingsRepositoryProvider)
      .autoRemoveFor(ref.watch(accountKeyProvider));

  Future<void> setEnabled(AutoRemoveScope scope, bool enabled) async {
    final next = {...state};
    if (enabled) {
      next.add(scope);
    } else {
      next.remove(scope);
    }
    state = next;
    await ref
        .read(settingsRepositoryProvider)
        .setAutoRemoveFor(ref.read(accountKeyProvider), next);
  }
}

final autoRemoveSettingsProvider =
    NotifierProvider.autoDispose<AutoRemoveSettings, Set<AutoRemoveScope>>(
      AutoRemoveSettings.new,
    );
