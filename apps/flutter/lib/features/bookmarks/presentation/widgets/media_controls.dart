import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../settings/presentation/settings_view_model.dart';

class VideoSoundButton extends ConsumerWidget {
  const VideoSoundButton({super.key});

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
      iconSize: 28,
      color: Colors.white,
    );
    return Material(
      color: Colors.black87,
      shape: const CircleBorder(side: BorderSide(color: Colors.white38)),
      child: SizedBox.square(dimension: 52, child: button),
    );
  }
}
