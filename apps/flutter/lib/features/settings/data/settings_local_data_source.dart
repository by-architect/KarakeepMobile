import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/downloads/download_preferences.dart';
import '../../bookmarks/domain/social_post.dart';
import '../domain/settings_repository.dart';

class SettingsLocalDataSource implements SettingsRepository {
  const SettingsLocalDataSource(this._prefs);

  static const _linkOpenModeKey = 'settings.linkOpenMode';
  static const _videoMutedKey = 'settings.videoMuted';
  static const _autoArchiveReelsKey = 'settings.autoArchiveReels';
  static const _orientationKey = 'settings.orientation';
  static const _swipeRightKey = 'settings.swipeRight';
  static const _swipeLeftKey = 'settings.swipeLeft';
  static const _confirmDeleteKey = 'settings.confirmDelete';
  static const _downloadsKey = 'settings.downloads';

  final SharedPreferencesWithCache _prefs;

  @override
  LinkOpenMode get linkOpenMode {
    final name = _prefs.getString(_linkOpenModeKey);
    return LinkOpenMode.values.asNameMap()[name] ??
        LinkOpenMode.inAppBrowser;
  }

  @override
  Future<void> setLinkOpenMode(LinkOpenMode mode) =>
      _prefs.setString(_linkOpenModeKey, mode.name);

  @override
  Map<SocialSite, LinkOpenMode> get siteDefaults {
    final saved = _prefs.getStringList('settings.siteDefaults') ?? const [];
    return {
      for (final site in SocialSite.values)
        for (final mode in LinkOpenMode.values)
          if (saved.contains('${site.name}.${mode.name}')) site: mode,
    };
  }

  @override
  Future<void> setSiteDefaults(Map<SocialSite, LinkOpenMode> defaults) =>
      _prefs.setStringList('settings.siteDefaults', [
        for (final entry in defaults.entries)
          '${entry.key.name}.${entry.value.name}',
      ]);

  @override
  bool get videoMuted => _prefs.getBool(_videoMutedKey) ?? false;

  @override
  Future<void> setVideoMuted(bool value) =>
      _prefs.setBool(_videoMutedKey, value);

  @override
  bool get autoArchiveReels => _prefs.getBool(_autoArchiveReelsKey) ?? false;

  @override
  Future<void> setAutoArchiveReels(bool value) =>
      _prefs.setBool(_autoArchiveReelsKey, value);

  @override
  OrientationMode get orientation =>
      _read(_orientationKey, OrientationMode.values, OrientationMode.system);

  @override
  Future<void> setOrientation(OrientationMode mode) =>
      _prefs.setString(_orientationKey, mode.name);

  @override
  SwipeAction get swipeRight =>
      _read(_swipeRightKey, SwipeAction.values, SwipeAction.archive);

  @override
  Future<void> setSwipeRight(SwipeAction action) =>
      _prefs.setString(_swipeRightKey, action.name);

  @override
  SwipeAction get swipeLeft =>
      _read(_swipeLeftKey, SwipeAction.values, SwipeAction.favourite);

  @override
  Future<void> setSwipeLeft(SwipeAction action) =>
      _prefs.setString(_swipeLeftKey, action.name);

  @override
  bool get confirmDelete => _prefs.getBool(_confirmDeleteKey) ?? true;

  @override
  Future<void> setConfirmDelete(bool value) =>
      _prefs.setBool(_confirmDeleteKey, value);

  @override
  Set<AutoRemoveScope> autoRemoveFor(String account) {
    final names = _prefs.getStringList('settings.autoRemove.$account');
    return {
      for (final scope in AutoRemoveScope.values)
        if (names?.contains(scope.name) == true) scope,
    };
  }

  @override
  Future<void> setAutoRemoveFor(String account, Set<AutoRemoveScope> scopes) =>
      _prefs.setStringList('settings.autoRemove.$account', [
        for (final scope in scopes) scope.name,
      ]);

  @override
  DownloadPreferences get downloads {
    final values = _prefs.getStringList(_downloadsKey);
    if (values case [final id, final name, final mode]
        when id.isNotEmpty && name.isNotEmpty) {
      return DownloadPreferences(
        folder: (id: id, name: name),
        askEveryTime: mode != 'automatic',
      );
    }
    return const DownloadPreferences();
  }

  @override
  Future<void> setDownloads(DownloadPreferences value) {
    final folder = value.folder;
    if (folder == null) return _prefs.remove(_downloadsKey);
    return _prefs.setStringList(_downloadsKey, [
      folder.id,
      folder.name,
      value.askEveryTime ? 'ask' : 'automatic',
    ]);
  }

  T _read<T extends Enum>(String key, List<T> values, T fallback) =>
      values.asNameMap()[_prefs.getString(key)] ?? fallback;
}
