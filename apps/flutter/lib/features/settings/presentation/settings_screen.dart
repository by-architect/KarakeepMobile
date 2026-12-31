import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/app_config.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/grouped_section.dart';
import '../../auth/auth_providers.dart';
import '../../bookmarks/domain/entities/sort_order.dart';
import '../../bookmarks/domain/social_post.dart';
import '../../bookmarks/presentation/open_bookmark.dart';
import '../../bookmarks/presentation/viewmodels/home_feed_view_model.dart';
import '../domain/settings_repository.dart';
import '../settings_providers.dart';
import 'settings_view_model.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static final _karakeepRepo = Uri.parse(
    'https://github.com/karakeep-app/karakeep',
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(settingsViewModelProvider);
    final vm = ref.read(settingsViewModelProvider.notifier);
    final autoRemove = ref.watch(autoRemoveSettingsProvider);
    final session = ref.watch(currentSessionProvider);
    final showArchived = ref.watch(
      homeFeedViewModelProvider.select((s) => s.showArchived),
    );
    final sort = ref.watch(homeFeedViewModelProvider.select((s) => s.sort));
    final homeFeed = ref.read(homeFeedViewModelProvider.notifier);
    final appVersion = ref.watch(appVersionProvider).value;
    final downloads = state.downloads;

    Future<void> updateDownloads(Future<void> Function() change) async {
      try {
        await change();
      } on Exception {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t change the download folder. Try again.'),
          ),
        );
      }
    }

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          GroupedSection(
            label: 'Account',
            children: [
              _AccountRow(
                name: session.user.displayName,
                email: session.user.email,
              ),
              _ValueRow('Server', session.server.baseUrl),
              if (session.serverVersion != null)
                _ValueRow('Server version', session.serverVersion!),
              if (session.server.headers.isNotEmpty)
                _ValueRow('Custom headers', '${session.server.headers.length}'),
            ],
          ),
          const SizedBox(height: 24),
          GroupedSection(
            label: 'Bookmarks',
            footer: const Text(
              'Karakeep treats archived as read: hiding them turns your '
              'lists into an inbox.',
            ),
            children: [
              SwitchListTile(
                title: const Text('Show archived'),
                value: showArchived,
                activeThumbColor: AppColors.foreground,
                activeTrackColor: AppColors.primary,
                onChanged: ref
                    .read(homeFeedViewModelProvider.notifier)
                    .setShowArchived,
              ),
              _Segmented<SortField>(
                label: 'Sort by',
                value: sort.field,
                options: const {
                  SortField.dateAdded: 'Date added',
                  SortField.title: 'Title',
                  SortField.website: 'Website',
                },
                onChanged: (field) =>
                    homeFeed.setSort(sort.copyWith(field: field)),
              ),
              SwitchListTile(
                title: const Text('Reverse order'),
                subtitle: Text(
                  switch ((sort.field, sort.reversed)) {
                    (SortField.dateAdded, false) => 'Newest first',
                    (SortField.dateAdded, true) => 'Oldest first',
                    (_, false) => 'A to Z',
                    (_, true) => 'Z to A',
                  },
                  style: const TextStyle(fontSize: 13, color: AppColors.muted),
                ),
                value: sort.reversed,
                activeThumbColor: AppColors.foreground,
                activeTrackColor: AppColors.primary,
                onChanged: (reversed) =>
                    homeFeed.setSort(sort.copyWith(reversed: reversed)),
              ),
              SwitchListTile(
                title: const Text('Ask before deleting'),
                subtitle: const Text(
                  'Applies to manual deletes. You still get Undo.',
                  style: TextStyle(fontSize: 13, color: AppColors.muted),
                ),
                value: state.confirmDelete,
                activeThumbColor: AppColors.foreground,
                activeTrackColor: AppColors.primary,
                onChanged: vm.setConfirmDelete,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Open links in'),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<LinkOpenMode>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: LinkOpenMode.externalBrowser,
                            label: Text('Default app'),
                          ),
                          ButtonSegment(
                            value: LinkOpenMode.inAppBrowser,
                            label: Text('Reels'),
                          ),
                        ],
                        selected: {state.linkOpenMode},
                        onSelectionChanged: (s) => vm.setLinkOpenMode(s.single),
                      ),
                    ),
                  ],
                ),
              ),
              ExpansionTile(
                title: const Text('App defaults by website'),
                children: [
                  for (final site in SocialSite.values)
                    ListTile(
                      title: Text(site.label),
                      subtitle: DropdownButton<LinkOpenMode?>(
                        isExpanded: true,
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        value: state.siteDefaults[site],
                        items: const [
                          DropdownMenuItem(
                            value: null,
                            child: Text('Use general setting'),
                          ),
                          DropdownMenuItem(
                            value: LinkOpenMode.inAppBrowser,
                            child: Text('Reels'),
                          ),
                          DropdownMenuItem(
                            value: LinkOpenMode.externalBrowser,
                            child: Text('Default app'),
                          ),
                        ],
                        onChanged: (mode) => vm.setSiteDefault(site, mode),
                      ),
                    ),
                  if (Platform.isAndroid)
                    ListTile(
                      title: const Text('Open supported links in Linkstow'),
                      subtitle: const Text(
                        'Choose which links open here from other apps in Android settings.',
                      ),
                      trailing: const Icon(Icons.open_in_new_rounded),
                      onTap: () => manageLinkDefaults(context),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 24),
          GroupedSection(
            label: 'Auto-remove deleted posts',
            footer: const Text(
              'While you browse, Linkstow checks posts with Reddit, Facebook, '
              'Instagram and YouTube. If the site confirms removal, Linkstow '
              'deletes the bookmark everywhere after a chance to undo. '
              'Every category the bookmark belongs to must be on. '
              'Favorites are always kept.',
            ),
            children: [
              for (final scope in AutoRemoveScope.values)
                SwitchListTile(
                  title: Text(switch (scope) {
                    AutoRemoveScope.lists => 'Lists',
                    AutoRemoveScope.tags => 'Tags',
                    AutoRemoveScope.archived => 'Archived',
                  }),
                  value: autoRemove.contains(scope),
                  activeThumbColor: AppColors.foreground,
                  activeTrackColor: AppColors.primary,
                  onChanged: (value) => ref
                      .read(autoRemoveSettingsProvider.notifier)
                      .setEnabled(scope, value),
                ),
            ],
          ),
          const SizedBox(height: 24),
          GroupedSection(
            label: 'Media and rotation',
            children: [
              SwitchListTile(
                title: const Text('Auto-archive seen reels'),
                subtitle: const Text(
                  'Silently archive a loaded bookmark when you swipe past it. The arrow buttons skip it without archiving.',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.mutedForeground,
                  ),
                ),
                value: state.autoArchiveReels,
                activeThumbColor: AppColors.foreground,
                activeTrackColor: AppColors.primary,
                onChanged: vm.setAutoArchiveReels,
              ),
              _Segmented<OrientationMode>(
                label: 'Device orientation',
                value: state.orientation,
                options: const {
                  OrientationMode.system: 'System',
                  OrientationMode.portrait: 'Portrait',
                  OrientationMode.landscape: 'Landscape',
                },
                onChanged: vm.setOrientation,
              ),
            ],
          ),
          const SizedBox(height: 24),
          GroupedSection(
            label: 'Swipe actions',
            footer: const Text(
              'Swipe a bookmark card sideways on the home and search '
              'screens.',
            ),
            children: [
              _SwipeRow(
                label: 'Swipe right',
                icon: Icons.east_rounded,
                value: state.swipeRight,
                onChanged: vm.setSwipeRight,
              ),
              _SwipeRow(
                label: 'Swipe left',
                icon: Icons.west_rounded,
                value: state.swipeLeft,
                onChanged: vm.setSwipeLeft,
              ),
            ],
          ),
          const SizedBox(height: 24),
          GroupedSection(
            label: 'Downloads',
            footer: Text(switch ((downloads.askEveryTime, downloads.folder)) {
              (true, null) =>
                'Choose where to save each file, or select a folder to save automatically.',
              (true, _) =>
                'Turn off Ask every time to use your selected folder.',
              (false, _) =>
                'Photos and videos save to this folder without asking.',
            }),
            children: [
              ListTile(
                title: const Text('Download folder'),
                subtitle: Text(
                  downloads.folder?.name ?? 'Choose a folder',
                  style: const TextStyle(fontSize: 13, color: AppColors.muted),
                ),
                trailing: downloads.folder == null
                    ? const Icon(Icons.folder_open_rounded)
                    : IconButton(
                        tooltip: 'Forget folder',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () =>
                            updateDownloads(vm.forgetDownloadFolder),
                      ),
                onTap: () => updateDownloads(vm.chooseDownloadFolder),
              ),
              SwitchListTile(
                title: const Text('Ask every time'),
                value: downloads.askEveryTime,
                activeThumbColor: AppColors.foreground,
                activeTrackColor: AppColors.primary,
                onChanged: (value) =>
                    updateDownloads(() => vm.setAskEveryTime(value)),
              ),
            ],
          ),
          const SizedBox(height: 24),
          GroupedSection(
            label: 'Storage',
            footer: const Text(
              'Clearing the cache removes previews and saved list counts. '
              'It keeps your downloads and bookmarks.',
            ),
            children: [
              ListTile(
                title: const Text('Clear cache'),
                trailing: state.clearingCache
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  await vm.clearCache();
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Cache cleared')),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 24),
          GroupedSection(
            label: 'About',
            children: [
              const _AuthorRow(),
              _ValueRow('${AppConfig.appName} version', appVersion ?? '…'),
              _ValueRow('License', AppConfig.license),
              ListTile(
                title: const Text('Karakeep project'),
                trailing: const Icon(
                  Icons.open_in_new_rounded,
                  size: 18,
                  color: AppColors.muted,
                ),
                onTap: () => launchUrl(
                  _karakeepRepo,
                  mode: LaunchMode.externalApplication,
                ),
              ),
              ListTile(
                title: const Text('Open-source licenses'),
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.muted,
                ),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: AppConfig.appName,
                  applicationVersion: appVersion,
                  applicationLegalese:
                      '${AppConfig.license}. An unofficial client for Karakeep, '
                      'not affiliated with Karakeep or Localhost Labs Ltd.',
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          GroupedSection(
            footer: const Text(
              'Signing out removes the API key from this device. To revoke '
              'it, open Settings → API Keys on the web.',
            ),
            children: [
              ListTile(
                title: const Text(
                  'Sign out',
                  style: TextStyle(color: AppColors.destructive),
                ),
                onTap: () async {
                  if (await _confirmSignOut(context)) await vm.signOut();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<bool> _confirmSignOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.popover,
        title: const Text('Sign out?'),
        content: const Text(
          'You can sign in again any time. Downloaded images stay cached.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.destructive),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({required this.name, this.email});

  final String name;
  final String? email;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: AppColors.popover,
            child: Text(
              name.isEmpty ? '?' : name.characters.first.toUpperCase(),
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: AppColors.foreground,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontSize: 16)),
                if (email != null)
                  Text(
                    email!,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.mutedForeground,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthorRow extends StatelessWidget {
  const _AuthorRow();

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => launchUrl(
        Uri.parse(AppConfig.sourceCodeUrl),
        mode: LaunchMode.externalApplication,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            const CircleAvatar(
              radius: 20,
              backgroundColor: AppColors.popover,
              backgroundImage: AssetImage(AppConfig.authorAvatarAsset),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Created by ${AppConfig.authorName}',
                    style: TextStyle(fontSize: 16),
                  ),
                  Text(
                    'Source code',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.open_in_new_rounded,
              size: 18,
              color: AppColors.muted,
            ),
          ],
        ),
      ),
    );
  }
}

class _ValueRow extends StatelessWidget {
  const _ValueRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Text(label),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.mutedForeground),
            ),
          ),
        ],
      ),
    );
  }
}

class _Segmented<T> extends StatelessWidget {
  const _Segmented({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<T>(
              showSelectedIcon: false,
              segments: [
                for (final MapEntry(:key, :value) in options.entries)
                  ButtonSegment(value: key, label: Text(value)),
              ],
              selected: {value},
              onSelectionChanged: (s) => onChanged(s.single),
            ),
          ),
        ],
      ),
    );
  }
}

String swipeActionLabel(SwipeAction action) => switch (action) {
  SwipeAction.none => 'Nothing',
  SwipeAction.favourite => 'Favorite',
  SwipeAction.archive => 'Archive',
  SwipeAction.addToList => 'Add to list',
  SwipeAction.addTag => 'Add tag',
  SwipeAction.delete => 'Delete',
};

class _SwipeRow extends StatelessWidget {
  const _SwipeRow({
    required this.label,
    required this.icon,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final IconData icon;
  final SwipeAction value;
  final ValueChanged<SwipeAction> onChanged;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, size: 20, color: AppColors.mutedForeground),
      title: Text(label),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            swipeActionLabel(value),
            style: const TextStyle(color: AppColors.mutedForeground),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
        ],
      ),
      onTap: () async {
        final picked = await showModalBottomSheet<SwipeAction>(
          context: context,
          backgroundColor: AppColors.card,
          builder: (context) => SafeArea(
            child: RadioGroup<SwipeAction>(
              groupValue: value,
              onChanged: (a) => Navigator.pop(context, a),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      label,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  for (final action in SwipeAction.values)
                    RadioListTile<SwipeAction>(
                      value: action,
                      activeColor: AppColors.primary,
                      title: Text(swipeActionLabel(action)),
                    ),
                ],
              ),
            ),
          ),
        );
        if (picked != null) onChanged(picked);
      },
    );
  }
}
