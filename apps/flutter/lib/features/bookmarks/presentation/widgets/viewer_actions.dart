import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../domain/entities/bookmark.dart';
import 'media_controls.dart';

typedef _Action = ({
  IconData icon,
  String label,
  VoidCallback run,
  Color? color,
});

/// The bottom toolbar and the Reels side buttons share the same actions.
/// On a short or narrow screen, move the remaining actions into More.
class ViewerActions extends StatelessWidget {
  const ViewerActions({
    super.key,
    required this.bookmark,
    required this.position,
    required this.reels,
    required this.showSound,
    required this.frameInsets,
    required this.bottomInset,
    required this.onLists,
    required this.onFavourite,
    required this.onShare,
    required this.onBrowser,
    required this.onOriginal,
    required this.onArchive,
    required this.onDelete,
    required this.onTags,
    required this.onCopy,
  });

  final Bookmark bookmark;
  final String position;
  final bool reels;
  final bool showSound;
  final EdgeInsets frameInsets;
  final double bottomInset;
  final VoidCallback onLists;
  final VoidCallback onFavourite;
  final VoidCallback onShare;
  final VoidCallback? onBrowser;
  final VoidCallback? onOriginal;
  final VoidCallback onArchive;
  final VoidCallback onDelete;
  final VoidCallback onTags;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final favourite = (
      icon: bookmark.favourited
          ? Icons.star_rounded
          : Icons.star_outline_rounded,
      label: bookmark.favourited ? 'Unfavorite' : 'Favorite',
      run: onFavourite,
      color: bookmark.favourited ? AppColors.favourite : null,
    );
    final archive = (
      icon: bookmark.archived
          ? Icons.unarchive_outlined
          : Icons.archive_outlined,
      label: bookmark.archived ? 'Unarchive' : 'Archive',
      run: onArchive,
      color: bookmark.archived ? AppColors.primary : null,
    );
    final share = (
      icon: Icons.ios_share_rounded,
      label: 'Share',
      run: onShare,
      color: null,
    );
    final canShare = bookmark.url != null || bookmark.content is TextContent;
    final tags = (
      icon: Icons.tag_rounded,
      label: 'Tags',
      run: onTags,
      color: null,
    );
    final actions = <_Action>[
      (
        icon: Icons.playlist_add_rounded,
        label: reels ? 'Add to list' : 'Lists',
        run: onLists,
        color: null,
      ),
      favourite,
      if (reels) ...[archive, tags],
      if (canShare) share,
      if (reels && onOriginal != null)
        (
          icon: Icons.open_in_new_rounded,
          label: 'View original',
          run: onOriginal!,
          color: null,
        ),
      if (onBrowser != null)
        (
          icon: Icons.public_rounded,
          label: 'Open in browser',
          run: onBrowser!,
          color: null,
        ),
      if (!reels) archive,
      (
        icon: Icons.delete_outline_rounded,
        label: 'Delete',
        run: onDelete,
        color: null,
      ),
      if (!reels) tags,
      if (onCopy != null)
        (
          icon: Icons.link_rounded,
          label: 'Copy link',
          run: onCopy!,
          color: null,
        ),
    ];
    final maxButtons = reels ? (canShare ? 5 : 4) : actions.indexOf(tags);

    List<Widget> buttons(double available) {
      final count = (available ~/ 48 - 1).clamp(0, maxButtons);
      Widget button(Widget child) => reels
          ? Material(
              color: Colors.black54,
              shape: const CircleBorder(),
              child: child,
            )
          : child;
      return [
        for (final action in actions.take(count))
          button(
            IconButton(
              tooltip: action.label,
              onPressed: action.run,
              icon: Icon(
                action.icon,
                color: action.color ?? (reels ? Colors.white : null),
              ),
            ),
          ),
        button(
          PopupMenuButton<VoidCallback>(
            tooltip: 'More',
            color: AppColors.popover,
            icon: const Icon(Icons.more_horiz_rounded),
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              for (final action in actions.skip(count))
                PopupMenuItem(
                  value: action.run,
                  child: ListTile(
                    leading: Icon(action.icon, color: action.color),
                    title: Text(action.label),
                  ),
                ),
              if (!reels)
                PopupMenuItem(
                  enabled: false,
                  child: Text(
                    position,
                    style: const TextStyle(color: AppColors.muted),
                  ),
                ),
            ],
          ),
        ),
      ];
    }

    if (!reels) {
      return Material(
        color: AppColors.background,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Divider(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: LayoutBuilder(
                  builder: (_, size) => Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: buttons(size.maxWidth),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final description = switch (bookmark.content) {
      LinkContent(:final description) => description?.trim() ?? '',
      _ => '',
    };
    return LayoutBuilder(
      builder: (_, size) {
        final available = size.maxHeight - bottomInset - 76;
        final below = frameInsets.bottom > 0;
        final side = frameInsets.right > 0;
        final left = side ? size.maxWidth - frameInsets.right : 0.0;
        final actionSpace =
            (below ? size.maxWidth - 16 : available) - (showSound ? 58 : 0);
        return Stack(
          children: [
            Positioned(
              left: left + 16,
              top: side ? 72 : 16,
              child: IgnorePointer(
                child: Text('Reels', style: _overlay.copyWith(fontSize: 20)),
              ),
            ),
            Positioned(
              left: left,
              right: 0,
              bottom: bottomInset + (below ? 64 : 0),
              // A tap opens the caption. Let drags through to the gallery
              // and reel pagers underneath the gradient.
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: description.isEmpty
                    ? null
                    : () => _readDescription(context, description),
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black87],
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(16, 28, below ? 16 : 72, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            bookmark.displayTitle,
                            maxLines: available > 200 ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: _overlay,
                          ),
                          if (description.isNotEmpty)
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    description,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: _overlay.copyWith(
                                      fontSize: 14,
                                      fontWeight: FontWeight.normal,
                                    ),
                                  ),
                                ),
                                const Icon(
                                  Icons.expand_less_rounded,
                                  size: 20,
                                  semanticLabel: 'Expand description',
                                ),
                              ],
                            ),
                          const SizedBox(height: 4),
                          Text(
                            position,
                            style: _overlay.copyWith(
                              fontSize: 13,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: bottomInset + 12,
              left: below ? 8 : null,
              right: 8,
              child: Flex(
                direction: below ? Axis.horizontal : Axis.vertical,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  ...buttons(actionSpace * 48 / 54),
                  if (showSound) const VideoSoundButton(overlay: true),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  void _readDescription(BuildContext context, String text) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                bookmark.displayTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(text, style: const TextStyle(fontSize: 16, height: 1.4)),
            ],
          ),
        ),
      ),
    );
  }

  static const _overlay = TextStyle(
    color: Colors.white,
    fontWeight: FontWeight.w600,
    fontSize: 16,
    shadows: [Shadow(blurRadius: 6, color: Colors.black)],
  );
}
