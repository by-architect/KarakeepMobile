import '../../../core/downloads/download_preferences.dart';

/// How tapping a bookmark opens its link.
enum LinkOpenMode {
  /// The phone's default browser app.
  externalBrowser,

  /// The app's own viewer, with bookmark actions and swipe between items.
  /// (Name kept for saved preferences.)
  inAppBrowser,
}

/// What the in-app viewer shows for a link.
enum ViewerMode {
  /// The live page.
  browser,

  /// Karakeep's saved, cleaned-up article.
  reader,
}

/// New installs use Reels. Automatic opens single videos full screen and
/// photos and galleries with the toolbar.
enum MediaLayout { automatic, standard, fullScreen, reels }

enum OrientationMode { system, portrait, landscape }

/// What swiping a bookmark card does.
enum SwipeAction { none, favourite, archive, addToList, addTag, delete }

/// Places where the user has opted into checking for removed posts.
enum AutoRemoveScope { lists, tags, archived }

/// App preferences kept on this device.
abstract interface class SettingsRepository {
  LinkOpenMode get linkOpenMode;
  Future<void> setLinkOpenMode(LinkOpenMode mode);

  ViewerMode get viewerMode;
  Future<void> setViewerMode(ViewerMode mode);

  MediaLayout get mediaLayout;
  Future<void> setMediaLayout(MediaLayout layout);

  bool get videoMuted;
  Future<void> setVideoMuted(bool value);

  bool get autoArchiveReels;
  Future<void> setAutoArchiveReels(bool value);

  OrientationMode get orientation;
  Future<void> setOrientation(OrientationMode mode);

  /// Swipe to the right (start → end).
  SwipeAction get swipeRight;
  Future<void> setSwipeRight(SwipeAction action);

  /// Swipe to the left (end → start).
  SwipeAction get swipeLeft;
  Future<void> setSwipeLeft(SwipeAction action);

  /// Ask "Delete bookmark?" first. When off, deleting relies on Undo.
  bool get confirmDelete;
  Future<void> setConfirmDelete(bool value);

  Set<AutoRemoveScope> autoRemoveFor(String account);
  Future<void> setAutoRemoveFor(String account, Set<AutoRemoveScope> scopes);

  DownloadPreferences get downloads;
  Future<void> setDownloads(DownloadPreferences value);
}

/// Drops locally cached data: images, and anything else that is only a
/// cache of what the server has.
abstract interface class CacheCleaner {
  Future<void> clear();
}
