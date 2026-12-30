import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../settings/domain/settings_repository.dart';
import '../../../settings/presentation/settings_view_model.dart';

class VideoSoundButton extends ConsumerWidget {
  const VideoSoundButton({super.key, this.overlay = false});

  final bool overlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final muted = ref.watch(
      settingsViewModelProvider.select((s) => s.videoMuted),
    );
    final button = IconButton(
      tooltip: muted ? 'Unmute' : 'Mute',
      onPressed: () =>
          ref.read(settingsViewModelProvider.notifier).setVideoMuted(!muted),
      icon: Icon(muted ? Icons.volume_off_rounded : Icons.volume_up_rounded),
      iconSize: overlay ? 28 : 24,
      color: overlay ? Colors.white : null,
    );
    if (!overlay) return button;
    return Material(
      color: Colors.black87,
      shape: const CircleBorder(side: BorderSide(color: Colors.white38)),
      child: SizedBox.square(dimension: 52, child: button),
    );
  }
}

/// The same split button is available in the app bar and over the media.
/// A tap toggles full screen. The arrow, or a long press, picks the layout.
class MediaControls extends StatefulWidget {
  const MediaControls({
    super.key,
    required this.layout,
    required this.onLayout,
  });

  final MediaLayout layout;
  final ValueChanged<MediaLayout> onLayout;

  @override
  State<MediaControls> createState() => _MediaControlsState();
}

class _MediaControlsState extends State<MediaControls> {
  final _menu = GlobalKey<PopupMenuButtonState<MediaLayout>>();

  @override
  Widget build(BuildContext context) {
    final fullscreen = widget.layout != MediaLayout.standard;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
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
