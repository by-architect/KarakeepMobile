import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/core/downloads/download_preferences.dart';
import 'package:linkstow/features/settings/data/settings_local_data_source.dart';
import 'package:linkstow/features/settings/domain/settings_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  Future<SettingsLocalDataSource> launch() async {
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = SettingsLocalDataSource(prefs);
    await settings.initializeMediaLayout();
    return settings;
  }

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test(
    'defaults: in-app viewer, browser view, archive → / favorite ←',
    () async {
      final s = await launch();
      expect(s.linkOpenMode, LinkOpenMode.inAppBrowser);
      expect(s.viewerMode, ViewerMode.browser);
      expect(s.mediaLayout, MediaLayout.reels);
      expect(s.videoMuted, isFalse);
      expect(s.autoArchiveReels, isFalse);
      expect(s.orientation, OrientationMode.system);
      expect(s.swipeRight, SwipeAction.archive);
      expect(s.swipeLeft, SwipeAction.favourite);
    },
  );

  test('upgrades keep the old default and every explicit layout', () async {
    await SharedPreferencesAsync().setString('home.sort', 'title');
    final settings = await launch();
    expect(settings.mediaLayout, MediaLayout.automatic);
    for (final layout in MediaLayout.values) {
      await settings.setMediaLayout(layout);
      expect((await launch()).mediaLayout, layout);
    }
  });

  test('choices survive a relaunch', () async {
    final first = await launch();
    await first.setLinkOpenMode(LinkOpenMode.externalBrowser);
    await first.setViewerMode(ViewerMode.reader);
    await first.setMediaLayout(MediaLayout.reels);
    await first.setVideoMuted(true);
    await first.setAutoArchiveReels(true);
    await first.setOrientation(OrientationMode.landscape);
    await first.setSwipeRight(SwipeAction.delete);
    await first.setSwipeLeft(SwipeAction.none);

    final second = await launch();
    expect(second.linkOpenMode, LinkOpenMode.externalBrowser);
    expect(second.viewerMode, ViewerMode.reader);
    expect(second.mediaLayout, MediaLayout.reels);
    expect(second.videoMuted, isTrue);
    await second.setVideoMuted(false);
    expect((await launch()).videoMuted, isFalse);
    expect(second.autoArchiveReels, isTrue);
    expect(second.orientation, OrientationMode.landscape);
    expect(second.swipeRight, SwipeAction.delete);
    expect(second.swipeLeft, SwipeAction.none);
  });

  test('auto-remove is opt-in and remembered separately per account', () async {
    final first = await launch();
    expect(first.autoRemoveFor('a'), isEmpty);
    const choices = {AutoRemoveScope.lists, AutoRemoveScope.archived};
    await first.setAutoRemoveFor('a', choices);
    final second = await launch();
    expect(second.autoRemoveFor('a'), choices);
    expect(second.autoRemoveFor('b'), isEmpty);
    await second.setAutoRemoveFor('a', {AutoRemoveScope.tags});
    expect((await launch()).autoRemoveFor('a'), {AutoRemoveScope.tags});
    await second.setAutoRemoveFor('a', {});
    expect((await launch()).autoRemoveFor('a'), isEmpty);
  });

  test('downloads ask by default and remember the folder across launches', () async {
    final settings = await launch();
    expect(settings.downloads.askEveryTime, isTrue);
    expect(settings.downloads.destination, isNull);
    const folder = (id: 'content://files/tree/1', name: 'Downloads/Photos');
    await settings.setDownloads(const DownloadPreferences(folder: folder, askEveryTime: false));
    expect((await launch()).downloads.destination, folder.id);

    await settings.setDownloads(const DownloadPreferences(folder: folder));
    final ask = (await launch()).downloads;
    expect(ask.folder, folder);
    expect(ask.destination, isNull);
    await settings.setDownloads(const DownloadPreferences());
    expect((await launch()).downloads.folder, isNull);
  });
}
