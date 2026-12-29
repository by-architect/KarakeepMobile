import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../domain/entities/bookmark.dart';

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
    return LayoutBuilder(
      builder: (_, size) {
        final available = size.maxHeight - bottomInset - 76;
        return Stack(
          children: [
            Positioned(
              left: 16,
              top: 16,
              child: IgnorePointer(
                child: Text('Reels', style: _overlay.copyWith(fontSize: 20)),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomInset,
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
                    padding: const EdgeInsets.fromLTRB(16, 28, 72, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          bookmark.displayTitle,
                          maxLines: available > 200 ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: _overlay,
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
            Positioned(
              bottom: bottomInset + 12,
              right: 8,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: buttons(available * 48 / 54),
              ),
            ),
          ],
        );
      },
    );
  }

  static const _overlay = TextStyle(
    color: Colors.white,
    fontWeight: FontWeight.w600,
    fontSize: 16,
    shadows: [Shadow(blurRadius: 6, color: Colors.black)],
  );
}
