import Flutter
import UIKit

/// The window scene's delegate, and the host half of the application lock.
///
/// Dart draws the lock screen, but it cannot keep the open document out of the
/// app switcher: iOS takes its snapshot of the app after Flutter has stopped
/// drawing frames, so the snapshot is always of the last screen the user saw.
/// While the lock is enabled, this delegate therefore puts a cover over the
/// window whenever the scene stops being active, and takes it off once the
/// scene is active again and Dart has said that it has drawn itself.
class SceneDelegate: FlutterSceneDelegate {
  /// Shared with Dart's `AppLockHostChannel`.
  private static let lockChannelName = "com.bruxkey.docscanly/app_lock"
  private static let setLockEnabledMethod = "setLockEnabled"
  private static let enabledArgument = "enabled"
  private static let foregroundFrameDrawnMethod = "foregroundFrameDrawn"

  /// How long the cover waits to hear that Flutter has drawn again.
  ///
  /// Only a backstop for a message that never comes, which would otherwise
  /// leave the app covered for good. Flutter draws within a frame or two of
  /// the scene becoming active, so this is long enough never to be what lifts
  /// the cover while Flutter is working.
  private static let coverBackstopDelay: TimeInterval = 3

  private var lockChannel: FlutterMethodChannel?

  /// Whether Dart has said the lock is on.
  ///
  /// False until it has: an app that never hears from Dart behaves exactly as it
  /// did before this cover existed, rather than blanking itself for users who
  /// have no lock.
  private var lockEnabled = false

  private var privacyCover: UIView?

  /// Whether the scene is active. The cover only comes off while it is.
  private var sceneIsActive = false

  /// Lifts the cover if Dart never reports. Cancelled when it does.
  private var coverBackstop: DispatchWorkItem?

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
    sceneIsActive = false
    coverBackstop?.cancel()
    coverBackstop = nil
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
    sceneIsActive = true
    waitToHidePrivacyCover()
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
      switch call.method {
      case Self.setLockEnabledMethod:
        let arguments = call.arguments as? [String: Any]
        // A message that does not say clearly is read as "enabled": covering
        // an app that did not need it costs nothing, and the reverse shows a
        // document.
        self?.lockEnabled = (arguments?[Self.enabledArgument] as? Bool) ?? true
        result(nil)
      case Self.foregroundFrameDrawnMethod:
        // Ignored unless the scene is active: a report that arrives after the
        // app has left again says nothing about what the window holds now.
        if self?.sceneIsActive == true {
          self?.hidePrivacyCover()
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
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

  /// Leaves the cover up until Dart reports that Flutter has drawn again.
  ///
  /// The scene becomes active a moment before Flutter draws its first frame
  /// back in the foreground. Until it has, the view underneath still holds the
  /// screen the user left, the very thing the cover is hiding. A fixed wait
  /// only made that unlikely to be seen; a slow frame still showed it.
  private func waitToHidePrivacyCover() {
    guard privacyCover != nil else { return }

    coverBackstop?.cancel()
    let backstop = DispatchWorkItem { [weak self] in
      guard let self = self, self.sceneIsActive else { return }
      self.hidePrivacyCover()
    }
    coverBackstop = backstop
    DispatchQueue.main.asyncAfter(
      deadline: .now() + Self.coverBackstopDelay,
      execute: backstop
    )
  }

  private func hidePrivacyCover() {
    coverBackstop?.cancel()
    coverBackstop = nil

    guard let cover = privacyCover else { return }
    privacyCover = nil
    // Out of the way of touches while it fades.
    cover.isUserInteractionEnabled = false

    UIView.animate(
      withDuration: 0.2,
      delay: 0,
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
