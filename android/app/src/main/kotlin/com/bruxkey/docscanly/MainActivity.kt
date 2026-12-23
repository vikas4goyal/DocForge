package com.bruxkey.docscanly

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The application's only activity.
 *
 * A [FlutterFragmentActivity] rather than a plain `FlutterActivity` because the
 * application lock depends on it: `local_auth` shows the system prompt through
 * `androidx.biometric`, which needs a `FragmentActivity`, and refuses every
 * attempt to authenticate without one.
 */
class MainActivity : FlutterFragmentActivity() {

    private var mediaStore: MediaStorePlugin? = null
    private var imageProcessing: ImageProcessingPlugin? = null
    private var appLock: MethodChannel? = null

    /**
     * Forgets the launch intent when this is not the first time it is seen.
     *
     * Android hands a recreated activity the intent it was first started with.
     * When that was a share, the sharing plugin would read it again and import
     * the same file a second time: after the process was killed in the
     * background and the user came back, or after they reopened the app from
     * Recents. Both cases are told apart from a real share here, before the
     * plugins are attached, and given a plain launcher intent instead.
     */
    override fun onCreate(savedInstanceState: Bundle?) {
        val current: Intent? = intent
        val launchedFromHistory = current != null &&
            (current.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0

        if (savedInstanceState != null || launchedFromHistory) {
            intent = Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .setClass(this, MainActivity::class.java)
        }

        super.onCreate(savedInstanceState)
    }

    /**
     * Registers the MediaStore bridge alongside the generated plugins.
     *
     * Hosted here rather than published as a plugin package: it exists only to
     * reach `Documents/DocScanly`, and every candidate plugin either needs the
     * folder-picker prompt this application deliberately avoids or cannot
     * create and enumerate nested folders — see `design.md` D3.
     */
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        mediaStore = MediaStorePlugin(applicationContext).also {
            it.attach(flutterEngine.dartExecutor.binaryMessenger)
        }
        imageProcessing = ImageProcessingPlugin(applicationContext).also {
            it.attach(flutterEngine.dartExecutor.binaryMessenger)
        }

        // Dart draws the lock screen but cannot keep the open document out of
        // the Recents preview: Android takes that picture after Flutter has
        // stopped drawing. Dart says here whether the lock is on. Nothing is
        // applied until it does.
        appLock = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_LOCK_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "setLockEnabled") {
                    // A message that does not say clearly is read as "enabled":
                    // hiding a preview that did not need it costs nothing, and
                    // the reverse shows a document.
                    val enabled =
                        (call.arguments as? Map<*, *>)?.get("enabled") as? Boolean ?: true
                    applyLockEnabled(enabled)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    /**
     * Keeps the open document out of the Recents preview while the lock is on.
     *
     * Android 13 and later can hide just the preview. Earlier versions can only
     * mark the whole window secure, which also stops screenshots.
     */
    private fun applyLockEnabled(enabled: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(!enabled)
        } else if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    override fun onDestroy() {
        mediaStore?.detach()
        mediaStore = null
        imageProcessing?.detach()
        imageProcessing = null
        appLock?.setMethodCallHandler(null)
        appLock = null
        super.onDestroy()
    }

    override fun onTrimMemory(level: Int) {
        imageProcessing?.releaseResources()
        super.onTrimMemory(level)
    }

    private companion object {
        const val APP_LOCK_CHANNEL = "com.bruxkey.docscanly/app_lock"
    }
}
