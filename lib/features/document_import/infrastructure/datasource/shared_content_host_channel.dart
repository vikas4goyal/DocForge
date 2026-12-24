/// Flutter channel that tells the host how far a launch share has got.
library;

import 'package:flutter/services.dart';

/// Tells the Android host that the share which started the app is finished with.
///
/// Android gives a recreated activity the intent it was first started with.
/// The host has to know whether that share was already dealt with: read again,
/// it is imported twice; thrown away too early, it is lost. Only this side
/// knows when its import has ended, so it says so.
///
/// iOS hands a share over once and has nothing to be told.
class SharedContentHostChannel {
  /// Creates the channel wrapper over [channel].
  const SharedContentHostChannel([
    this.channel = const MethodChannel(channelName),
  ]);

  /// The channel name shared with the Android host.
  static const channelName = 'com.bruxkey.docscanly/shared_content';

  /// The method that reports the launch share as taken.
  static const launchShareTakenMethod = 'launchShareTaken';

  /// The method that reports one file of the launch share as finished.
  static const launchFileFinishedMethod = 'launchFileFinished';

  /// The platform channel the report is sent on.
  final MethodChannel channel;

  /// Reports that whatever the app was started with has been dealt with:
  /// imported, refused, or found to hold nothing.
  ///
  /// Never throws. With nothing listening — iOS, or a test — there is nobody
  /// who needed to know.
  Future<void> launchShareTaken() => _report(launchShareTakenMethod);

  /// Reports that the file at [path] has been dealt with, while others of the
  /// launch share have not.
  ///
  /// [path] is the copy the host handed over, which is how the host knows
  /// which file of the share is meant. Never throws, for the same reason.
  Future<void> launchFileFinished(String path) =>
      _report(launchFileFinishedMethod, path);

  Future<void> _report(String method, [String? path]) async {
    try {
      await channel.invokeMethod<void>(method, path);
    } on MissingPluginException {
      // Nothing is listening on this host.
    } on PlatformException {
      // The host refused. The worst that follows is a file imported twice.
    }
  }
}
