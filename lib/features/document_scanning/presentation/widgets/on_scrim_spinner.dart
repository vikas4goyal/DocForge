/// The progress spinner shown over the camera and crop scrim.
library;

import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:material_ui/material_ui.dart';

/// A progress spinner drawn in the on-scrim colour, for the camera chrome.
///
/// The adaptive indicator takes its colour from
/// [ProgressIndicator.valueColor] on Android, where `backgroundColor` would
/// paint a track, but colours its ticks from `backgroundColor` on iOS. So each
/// platform is given the property it actually reads.
class OnScrimSpinner extends StatelessWidget {
  /// Creates the spinner.
  const OnScrimSpinner({super.key});

  @override
  Widget build(BuildContext context) {
    final onScrim = context.tokens.cameraOnScrim;
    final cupertino = switch (Theme.of(context).platform) {
      TargetPlatform.iOS || TargetPlatform.macOS => true,
      _ => false,
    };

    return CircularProgressIndicator.adaptive(
      valueColor: AlwaysStoppedAnimation(onScrim),
      backgroundColor: cupertino ? onScrim : null,
    );
  }
}
