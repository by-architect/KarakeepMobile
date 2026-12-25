import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/error/failure.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/inline_banner.dart';
import '../../../../core/widgets/primary_button.dart';
import '../../domain/entities/bookmark_scope.dart';
import '../viewmodels/home_feed_view_model.dart';
import '../viewmodels/lists_nav_view_model.dart';

Future<void> showAddRssFeedSheet(BuildContext context, WidgetRef ref) async {
  final result = await showModalBottomSheet<RssSubscription>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.card,
    builder: (_) => const _AddRssFeed(),
  );
  if (!context.mounted || result == null) return;
  final list = result.list;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(result.message),
        duration: const Duration(seconds: 6),
        action: list == null
            ? null
            : SnackBarAction(
                label: 'Open list',
                onPressed: () {
                  if (!context.mounted) return;
                  ref
                      .read(homeFeedViewModelProvider.notifier)
                      .selectScope(
                        ListScope(
                          id: list.id,
                          name: list.name,
                          icon: list.icon,
                        ),
                      );
                },
              ),
      ),
    );
}

class _AddRssFeed extends ConsumerStatefulWidget {
  const _AddRssFeed();

  @override
  ConsumerState<_AddRssFeed> createState() => _AddRssFeedState();
}

class _AddRssFeedState extends ConsumerState<_AddRssFeed> {
  final _name = TextEditingController();
  final _url = TextEditingController();
  bool _createList = true;
  bool _importTags = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  void _showError(String message) => setState(() {
    _error = message;
    _busy = false;
  });

  Future<void> _subscribe() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final name = _name.text.trim();
    if (name.isEmpty) return _showError('Give the feed a name.');
    if (name.length > 100) {
      return _showError('Use at most 100 characters for the feed name.');
    }
    final input = _url.text.trim();
    final address = input.contains('://') ? input : 'https://$input';
    final uri = Uri.tryParse(address);
    if (uri == null ||
        !(uri.isScheme('https') || uri.isScheme('http')) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (!input.contains('://') && !uri.host.contains('.')) ||
        RegExp(r'\s').hasMatch(address)) {
      return _showError('Enter a valid RSS or Atom feed address.');
    }
    if (address.length > 2000) {
      return _showError('Use at most 2,000 characters for the feed address.');
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(listsNavViewModelProvider.notifier)
          .subscribeToFeed(
            name: name,
            url: address,
            createSmartList: _createList,
            importTags: _importTags,
          );
      if (mounted) Navigator.pop(context, result);
    } on Failure catch (failure) {
      if (mounted) _showError(failure.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.rss_feed_rounded,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Add RSS feed',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  'Karakeep saves new posts as bookmarks and checks for updates every hour.',
                  style: TextStyle(
                    color: AppColors.mutedForeground,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _name,
                  enabled: !_busy,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Feed name'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _url,
                  enabled: !_busy,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'Feed address',
                    hintText: 'https://example.org/feed.xml',
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Create a smart list'),
                  subtitle: const Text(
                    'Group posts in a list with the feed’s name.',
                  ),
                  value: _createList,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _createList = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Import categories as tags'),
                  subtitle: const Text(
                    'Use the publisher’s categories on each bookmark.',
                  ),
                  value: _importTags,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _importTags = v),
                ),
                if (_error case final message?) ...[
                  const SizedBox(height: 12),
                  InlineBanner(message: message),
                ],
                const SizedBox(height: 16),
                PrimaryButton(
                  label: 'Subscribe',
                  loading: _busy,
                  loadingLabel: 'Subscribing…',
                  onPressed: _subscribe,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
