import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../settings/domain/settings_repository.dart';
import '../../../settings/presentation/settings_view_model.dart';

/// The same split button is available in the app bar and over the media.
/// A tap toggles full screen. The arrow, or a long press, picks the layout.
class MediaControls extends ConsumerStatefulWidget {
  const MediaControls({
    super.key,
    required this.layout,
    required this.onLayout,
  });

  final MediaLayout layout;
  final ValueChanged<MediaLayout> onLayout;

  @override
  ConsumerState<MediaControls> createState() => _MediaControlsState();
}

class _MediaControlsState extends ConsumerState<MediaControls> {
  final _menu = GlobalKey<PopupMenuButtonState<MediaLayout>>();

  @override
  Widget build(BuildContext context) {
    final fullscreen = widget.layout != MediaLayout.standard;
    final rotation = ref.watch(
      settingsViewModelProvider.select((s) => s.orientation),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupMenuButton<OrientationMode>(
          tooltip: 'Device orientation',
          color: AppColors.popover,
          icon: Icon(switch (rotation) {
            OrientationMode.system => Icons.screen_rotation_rounded,
            OrientationMode.portrait => Icons.stay_current_portrait_rounded,
            OrientationMode.landscape => Icons.stay_current_landscape_rounded,
          }),
          onSelected: ref
              .read(settingsViewModelProvider.notifier)
              .setOrientation,
          itemBuilder: (_) => [
            for (final mode in OrientationMode.values)
              CheckedPopupMenuItem(
                value: mode,
                checked: mode == rotation,
                child: Text(switch (mode) {
                  OrientationMode.system => 'System',
                  OrientationMode.portrait => 'Portrait',
                  OrientationMode.landscape => 'Landscape',
                }),
              ),
          ],
        ),
        Material(
          color: fullscreen ? AppColors.popover : AppColors.card,
          borderRadius: BorderRadius.circular(24),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: fullscreen ? 'Exit full screen' : 'Full screen',
                icon: Icon(
                  fullscreen
                      ? Icons.fullscreen_exit_rounded
                      : Icons.fullscreen_rounded,
                ),
                onPressed: () => widget.onLayout(
                  fullscreen ? MediaLayout.standard : MediaLayout.fullScreen,
                ),
                onLongPress: () => _menu.currentState?.showButtonMenu(),
              ),
              Container(color: Colors.white24, width: 1, height: 18),
              PopupMenuButton<MediaLayout>(
                key: _menu,
                tooltip: 'Maximize options',
                color: AppColors.popover,
                icon: const Icon(Icons.expand_more_rounded),
                onSelected: widget.onLayout,
                itemBuilder: (_) => [
                  for (final layout in const [
                    MediaLayout.standard,
                    MediaLayout.fullScreen,
                    MediaLayout.reels,
                  ])
                    CheckedPopupMenuItem(
                      value: layout,
                      checked: layout == widget.layout,
                      child: Text(switch (layout) {
                        MediaLayout.standard => 'Standard view',
                        MediaLayout.fullScreen => 'Full screen',
                        MediaLayout.reels => 'Reels',
                        MediaLayout.automatic => 'Automatic',
                      }),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}
