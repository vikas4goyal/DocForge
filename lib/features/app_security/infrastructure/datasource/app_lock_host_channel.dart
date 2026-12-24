/// Flutter channel that tells the host whether the application lock is on.
library;

import 'package:flutter/services.dart';

/// Tells the Android and iOS hosts whether the lock is enabled.
///
/// The host needs to know because one part of the lock cannot be done from
/// Dart. The system pictures the application for its app switcher after the
/// last frame has been drawn, so no widget can get in front of the document on
/// screen in time. Each host covers it natively instead — and only while the
/// lock is enabled, which is the one thing it has to be told.
class AppLockHostChannel {
  /// Creates the channel wrapper over [channel].
  const AppLockHostChannel([this.channel = const MethodChannel(channelName)]);

  /// The channel name shared with the Android and iOS hosts.
  static const channelName = 'com.bruxkey.docscanly/app_lock';

  /// The method that carries the setting.
  static const setLockEnabledMethod = 'setLockEnabled';

  /// The argument holding the setting, a boolean.
  static const enabledArgument = 'enabled';

  /// The method that says the application has drawn itself again.
  static const foregroundFrameDrawnMethod = 'foregroundFrameDrawn';

  /// The platform channel the setting is sent on.
  final MethodChannel channel;

  /// Reports that the lock is now [enabled].
  ///
  /// Never throws. A host with nothing listening — a test, or a platform that
  /// has no cover to raise — must not stop the lock itself from working, and
  /// the lock screen does not depend on this message having arrived.
  Future<void> setLockEnabled({required bool enabled}) async {
    try {
      await channel.invokeMethod<void>(setLockEnabledMethod, {
        enabledArgument: enabled,
      });
    } on MissingPluginException {
      // Nothing is listening on this host.
    } on PlatformException {
      // The host refused. The lock screen still stands in front of the app.
    }
  }

  /// Reports that the application has drawn itself since it came back.
  ///
  /// The iOS host keeps its cover up until it hears this. Until Flutter has
  /// drawn again, the window still holds the screen the user left, and a cover
  /// lifted on a timer can show it. Android has no cover to lift and does not
  /// listen.
  ///
  /// Never throws, for the same reasons as [setLockEnabled]. The host lifts
  /// its cover by itself if this never arrives.
  Future<void> foregroundFrameDrawn() async {
    try {
      await channel.invokeMethod<void>(foregroundFrameDrawnMethod);
    } on MissingPluginException {
      // Nothing is listening on this host.
    } on PlatformException {
      // The host refused. It lifts the cover by itself after a wait.
    }
  }
}
