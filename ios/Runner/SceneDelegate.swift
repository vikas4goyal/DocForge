import Flutter
import UIKit

/// The window scene's delegate, and the host half of the application lock.
///
/// Dart draws the lock screen, but it cannot keep the open document out of the
/// app switcher: iOS takes its snapshot of the app after Flutter has stopped
/// drawing frames, so the snapshot is always of the last screen the user saw.
/// While the lock is enabled, this delegate therefore puts a cover over the
/// window whenever the scene stops being active and takes it off once the scene
/// is active again.
class SceneDelegate: FlutterSceneDelegate {
  /// Shared with Dart's `AppLockHostChannel`.
  private static let lockChannelName = "com.bruxkey.docscanly/app_lock"
  private static let setLockEnabledMethod = "setLockEnabled"
  private static let enabledArgument = "enabled"

  private var lockChannel: FlutterMethodChannel?

  /// Whether Dart has said the lock is on.
  ///
  /// False until it has: an app that never hears from Dart behaves exactly as it
  /// did before this cover existed, rather than blanking itself for users who
  /// have no lock.
  private var lockEnabled = false

  private var privacyCover: UIView?

  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    attachLockChannelIfNeeded()
  }

  override func sceneWillResignActive(_ scene: UIScene) {
    // Before `super`, and before this method returns: the snapshot is taken
    // from whatever is in the window once the app has left the foreground.
    if lockEnabled {
      showPrivacyCover()
    }
    super.sceneWillResignActive(scene)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    // Again here in case the root view controller was not in place when the
    // scene connected. Dart repeats the setting each time the app resumes, so a
    // channel attached late still learns it.
    attachLockChannelIfNeeded()
    hidePrivacyCover()
  }

  /// Listens for Dart's report of whether the lock is enabled.
  private func attachLockChannelIfNeeded() {
    guard lockChannel == nil,
      let controller = window?.rootViewController as? FlutterViewController
    else { return }

    let channel = FlutterMethodChannel(
      name: Self.lockChannelName,
      binaryMessenger: controller.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == Self.setLockEnabledMethod else {
        result(FlutterMethodNotImplemented)
        return
      }
      let arguments = call.arguments as? [String: Any]
      // A message that does not say clearly is read as "enabled": covering an
      // app that did not need it costs nothing, and the reverse shows a
      // document.
      self?.lockEnabled = (arguments?[Self.enabledArgument] as? Bool) ?? true
      result(nil)
    }
    lockChannel = channel
  }

  private func showPrivacyCover() {
    guard privacyCover == nil, let window = window else { return }

    let cover = makePrivacyCover()
    cover.frame = window.bounds
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    // On the window rather than on the root view, so it is also above a sheet
    // or picker the app has presented.
    window.addSubview(cover)
    privacyCover = cover
  }

  private func hidePrivacyCover() {
    guard let cover = privacyCover else { return }
    privacyCover = nil
    // Out of the way of touches while it fades.
    cover.isUserInteractionEnabled = false

    // Not removed at once. The scene becomes active a moment before Flutter has
    // drawn its first frame back in the foreground, and until it has, the view
    // underneath still holds the screen the user left — the very thing the
    // cover is hiding. The short wait lets the lock screen be drawn first.
    UIView.animate(
      withDuration: 0.2,
      delay: 0.15,
      options: [.beginFromCurrentState],
      animations: { cover.alpha = 0 },
      completion: { _ in cover.removeFromSuperview() }
    )
  }

  /// The launch screen, so the app switcher shows what a cold start shows.
  private func makePrivacyCover() -> UIView {
    if Bundle.main.path(forResource: "LaunchScreen", ofType: "storyboardc") != nil,
      let launch = UIStoryboard(name: "LaunchScreen", bundle: nil)
        .instantiateInitialViewController()?.view
    {
      return launch
    }

    let plain = UIView()
    plain.backgroundColor = .systemBackground
    return plain
  }
}
