import 'package:flutter/services.dart';

import '../domain/settings_repository.dart';

/// Apply a rotation lock without changing the saved app preference.
Future<void> applyOrientation(OrientationMode mode) =>
    SystemChrome.setPreferredOrientations(switch (mode) {
      OrientationMode.system => const [],
      OrientationMode.portrait => const [DeviceOrientation.portraitUp],
      OrientationMode.landscape => const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ],
    });
