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

/// Put actions beside media and below reading pages, outside their scroll area.
/// Delete has its own fixed button in the header, even on small screens.
class ViewerActions extends StatelessWidget {
  const ViewerActions({
    super.key,
    required this.bookmark,
    required this.position,
    required this.media,
    required this.showSound,
    required this.horizontal,
    required this.bottomInset,
    required this.onPrevious,
    required this.onNext,
    required this.onLists,
    required this.onFavourite,
    required this.onShare,
    required this.onBrowser,
    required this.onArchive,
    required this.onTags,
    required this.onCopy,
  });

  final Bookmark bookmark;
  final String position;
  final bool media;
  final bool showSound;
  final bool horizontal;
  final double bottomInset;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onLists;
  final VoidCallback onFavourite;
  final VoidCallback onShare;
  final VoidCallback? onBrowser;
  final VoidCallback onArchive;
  final VoidCallback onTags;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final actions = <_Action>[
      (
        icon: Icons.playlist_add_rounded,
        label: 'Add to list',
        run: onLists,
        color: null,
      ),
      (
        icon: bookmark.favourited
            ? Icons.star_rounded
            : Icons.star_outline_rounded,
        label: bookmark.favourited ? 'Unfavorite' : 'Favorite',
        run: onFavourite,
        color: bookmark.favourited ? AppColors.favourite : null,
      ),
      (
        icon: bookmark.archived
            ? Icons.unarchive_outlined
            : Icons.archive_outlined,
        label: bookmark.archived ? 'Unarchive' : 'Archive',
        run: onArchive,
        color: bookmark.archived ? AppColors.primary : null,
      ),
      (icon: Icons.tag_rounded, label: 'Tags', run: onTags, color: null),
      if (bookmark.url != null || bookmark.content is TextContent)
        (
          icon: Icons.ios_share_rounded,
          label: 'Share',
          run: onShare,
          color: null,
        ),
      if (onBrowser != null)
        (
          icon: Icons.open_in_new_rounded,
          label: 'Open in default app',
          run: onBrowser!,
          color: null,
        ),
      if (onCopy != null)
        (
          icon: Icons.link_rounded,
          label: 'Copy link',
          run: onCopy!,
          color: null,
        ),
    ];
    final description = switch (bookmark.content) {
      LinkContent(:final description) => description?.trim() ?? '',
      _ => '',
    };
    return LayoutBuilder(
      builder: (_, size) {
        final space =
            (horizontal
                ? size.maxWidth - 12
                : size.maxHeight - bottomInset - 80) -
            (showSound ? 56 : 0);
        final slots = (space ~/ 48 - 2).clamp(1, 6);
        final count = actions.length <= slots ? actions.length : slots - 1;
        Widget button(Widget child) => Material(
          color: horizontal ? Colors.transparent : Colors.black54,
          shape: const CircleBorder(),
          child: child,
        );
        final buttons = <Widget>[
          button(
            IconButton(
              tooltip: 'Previous bookmark',
              onPressed: onPrevious,
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
            ),
          ),
          button(
            IconButton(
              tooltip: 'Next bookmark',
              onPressed: onNext,
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
            ),
          ),
          for (final action in actions.take(count))
            button(
              IconButton(
                tooltip: action.label,
                onPressed: action.run,
                icon: Icon(action.icon, color: action.color ?? Colors.white),
              ),
            ),
          if (count < actions.length)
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
                ],
              ),
            ),
          if (showSound) const VideoSoundButton(),
        ];
        return Stack(
          children: [
            if (media)
              Positioned(
                left: 0,
                right: horizontal ? 0 : 64,
                bottom: bottomInset + (horizontal ? 56 : 0),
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
                        padding: const EdgeInsets.fromLTRB(16, 18, 8, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              bookmark.displayTitle,
                              maxLines: size.maxHeight > 400 ? 2 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: _overlay,
                            ),
                            if (description.isNotEmpty && size.maxHeight > 360)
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
            if (horizontal)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: 56,
                child: ColoredBox(
                  color: Colors.black87,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: buttons,
                  ),
                ),
              )
            else
              Positioned(
                right: 8,
                bottom: bottomInset + 8,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: buttons,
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
