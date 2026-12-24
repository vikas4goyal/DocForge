package com.bruxkey.docscanly

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import com.kasem.receive_sharing_intent.ReceiveSharingIntentPlugin
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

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
    private var sharedContent: MethodChannel? = null

    /**
     * Whether Dart has finished with what this activity was started with.
     *
     * Dart says so itself, and it is kept across a rebuild of the activity.
     * It cannot be worked out here: with the app lock on, a share that starts
     * the app waits behind the lock screen until the user has unlocked, and a
     * protected PDF then waits for its password.
     */
    private var launchShareTaken = false

    /**
     * Names this launch, across every rebuild of the activity.
     *
     * An import can finish while the app is in the background, after Android
     * has already saved this activity's state. What that state says is then
     * out of date, so the answer is also written to disk under this name.
     */
    private var launchId: String = UUID.randomUUID().toString()

    /**
     * Which files of the launch share Dart has finished with, by their place
     * in it, while it is still busy with the others.
     */
    private var finishedPositions = emptySet<Int>()

    /**
     * Forgets the launch intent once Dart has finished with the share in it.
     *
     * Android hands a recreated activity the intent it was first started with.
     * When that was a share, the sharing plugin would read it again and import
     * the same file a second time: after the process was killed in the
     * background and the user came back, or after they reopened the app from
     * Recents. Both cases are told apart from a real share here, before the
     * plugins are attached, and given a plain launcher intent instead.
     *
     * A share that Dart had not finished with is kept, also when the user
     * comes back through Recents. The process can be killed while the share
     * waits behind the lock screen or for a password, and the user still
     * expects the file they shared. Coming from Recents only decides when
     * there is no saved state to ask: the activity was closed, not killed.
     *
     * Of a share that Dart was part of the way through, only the files it had
     * not finished with are read again.
     */
    override fun onCreate(savedInstanceState: Bundle?) {
        val current: Intent? = intent
        val launchedFromHistory = current != null &&
            (current.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0

        val taken = if (savedInstanceState == null) {
            launchedFromHistory
        } else {
            savedInstanceState.getString(STATE_LAUNCH_ID)?.let { launchId = it }
            // State saved without the answer, by an older version, is read as
            // "taken": that version may well have imported the file already.
            savedInstanceState.getBoolean(STATE_LAUNCH_SHARE_TAKEN, true) ||
                launchPreferences().getString(PREFERENCE_TAKEN_LAUNCH_ID, null) == launchId
        }

        if (taken) {
            launchShareTaken = true
            intent = Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .setClass(this, MainActivity::class.java)
        }

        finishedPositions = savedFinishedPositions()
        ReceiveSharingIntentPlugin.finishedLaunchPositions = finishedPositions
        ReceiveSharingIntentPlugin.launchName = launchId

        super.onCreate(savedInstanceState)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean(STATE_LAUNCH_SHARE_TAKEN, launchShareTaken)
        outState.putString(STATE_LAUNCH_ID, launchId)
    }

    /**
     * Records that Dart has finished with the launch share.
     *
     * Written before returning, with `commit`: in the background the process
     * can be killed at any moment, and it happens once per launch. Only the
     * latest launch is kept, because the task holds one of this activity.
     */
    private fun markLaunchShareTaken() {
        if (launchShareTaken) return
        launchShareTaken = true
        launchPreferences().edit().putString(PREFERENCE_TAKEN_LAUNCH_ID, launchId).commit()
    }

    /**
     * Records that Dart has finished with one file of the launch share.
     *
     * Written with `commit` for the same reason. [path] is the copy Dart was
     * given; one that did not come from the launch share is ignored.
     */
    private fun markLaunchFileFinished(engine: FlutterEngine, path: String) {
        val plugin = engine.plugins.get(ReceiveSharingIntentPlugin::class.java)
            as? ReceiveSharingIntentPlugin
        val position = plugin?.launchPositionOf(path) ?: return

        finishedPositions = finishedPositions + position
        launchPreferences().edit()
            .putString(PREFERENCE_PARTIAL_LAUNCH_ID, launchId)
            .putString(PREFERENCE_FINISHED_POSITIONS, finishedPositions.joinToString(","))
            .commit()
    }

    /** What [markLaunchFileFinished] recorded for this launch. */
    private fun savedFinishedPositions(): Set<Int> {
        val preferences = launchPreferences()
        if (preferences.getString(PREFERENCE_PARTIAL_LAUNCH_ID, null) != launchId) {
            return emptySet()
        }
        return preferences.getString(PREFERENCE_FINISHED_POSITIONS, null)
            .orEmpty()
            .split(",")
            .mapNotNull { it.toIntOrNull() }
            .toSet()
    }

    private fun launchPreferences() =
        applicationContext.getSharedPreferences(LAUNCH_PREFERENCES, Context.MODE_PRIVATE)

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

        sharedContent = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SHARED_CONTENT_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "launchShareTaken" -> {
                        markLaunchShareTaken()
                        result.success(null)
                    }

                    "launchFileFinished" -> {
                        (call.arguments as? String)?.let {
                            markLaunchFileFinished(flutterEngine, it)
                        }
                        result.success(null)
                    }

                    else -> result.notImplemented()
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
        sharedContent?.setMethodCallHandler(null)
        sharedContent = null
        super.onDestroy()
    }

    override fun onTrimMemory(level: Int) {
        imageProcessing?.releaseResources()
        super.onTrimMemory(level)
    }

    private companion object {
        const val APP_LOCK_CHANNEL = "com.bruxkey.docscanly/app_lock"
        const val SHARED_CONTENT_CHANNEL = "com.bruxkey.docscanly/shared_content"
        const val STATE_LAUNCH_SHARE_TAKEN = "com.bruxkey.docscanly.launchShareTaken"
        const val STATE_LAUNCH_ID = "com.bruxkey.docscanly.launchId"
        const val LAUNCH_PREFERENCES = "com.bruxkey.docscanly.launch"
        const val PREFERENCE_TAKEN_LAUNCH_ID = "takenLaunchId"
        const val PREFERENCE_PARTIAL_LAUNCH_ID = "partialLaunchId"
        const val PREFERENCE_FINISHED_POSITIONS = "finishedPositions"
    }
}
