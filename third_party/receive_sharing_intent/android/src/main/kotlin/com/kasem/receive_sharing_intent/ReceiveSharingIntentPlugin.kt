package com.kasem.receive_sharing_intent

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Parcelable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry.NewIntentListener
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

private const val MESSAGES_CHANNEL = "receive_sharing_intent/messages"
private const val EVENTS_CHANNEL_MEDIA = "receive_sharing_intent/events-media"
private const val EVENTS_CHANNEL_TEXT = "receive_sharing_intent/events-text"
private const val TAG = "ReceiveSharingIntent"

class ReceiveSharingIntentPlugin : FlutterPlugin, ActivityAware, MethodCallHandler,
        EventChannel.StreamHandler, NewIntentListener {

    private var initialMedia: JSONArray? = null
    private var latestMedia: JSONArray? = null

    // LOCAL PATCH: the fields from here to `mainThread` exist because shared
    // items are copied on a worker thread. Everything except the copying
    // itself still happens on the main thread, these fields included.

    /** Whether the share that started the application is still being copied. */
    private var initialCopyRunning = false

    /** Whether `reset` was called while that copy was running. */
    private var initialDiscarded = false

    /** Calls to `getInitialMedia` that are waiting for that copy to finish. */
    private val initialWaiters = mutableListOf<Result>()

    /**
     * Copies shared items, one share at a time and in the order they arrived.
     *
     * A single thread, so two shares in quick succession cannot overtake each
     * other and the items of one share keep their order.
     */
    private var copier: ExecutorService? = null

    private val mainThread = Handler(Looper.getMainLooper())

    private var eventSinkMedia: EventChannel.EventSink? = null

    private var binding: ActivityPluginBinding? = null
    private lateinit var applicationContext: Context

    private fun setupCallbackChannels(binaryMessenger: BinaryMessenger) {
        val mChannel = MethodChannel(binaryMessenger, MESSAGES_CHANNEL)
        mChannel.setMethodCallHandler(this)

        val eChannelMedia = EventChannel(binaryMessenger, EVENTS_CHANNEL_MEDIA)
        eChannelMedia.setStreamHandler(this)

        val eChannelText = EventChannel(binaryMessenger, EVENTS_CHANNEL_TEXT)
        eChannelText.setStreamHandler(this)
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        copier = Executors.newSingleThreadExecutor()
        setupCallbackChannels(binding.binaryMessenger)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // Lets a copy that is under way finish. Nobody is left to be told
        // about it, and the application clears old inbox copies at startup.
        copier?.shutdown()
        copier = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        eventSinkMedia = events
    }

    override fun onCancel(arguments: Any?) {
        eventSinkMedia = null
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "getInitialMedia" -> {
                // Answered once the launch share has been copied. Answering
                // "nothing" while the copy is still running would lose the
                // share: the Dart side asks only once.
                if (initialCopyRunning) {
                    initialWaiters.add(result)
                } else {
                    result.success(initialMedia?.toString())
                }
            }

            "reset" -> {
                initialMedia = null
                latestMedia = null
                if (initialCopyRunning) initialDiscarded = true
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    // LOCAL PATCH: this function and the four below it replace upstream's
    // handleIntent, getMediaUris, toJsonObject and getThumbnailAndDuration.
    // See LOCAL_PATCH.md at the root of this package.
    private fun handleIntent(intent: Intent, initial: Boolean) {
        val action = intent.action
        if (action != Intent.ACTION_VIEW
                && action != Intent.ACTION_SEND
                && action != Intent.ACTION_SEND_MULTIPLE) return

        val shared = try {
            sharedItems(intent)
        } catch (error: RuntimeException) {
            // The intent comes from another application and this runs while
            // the activity is starting. Extras that cannot be unpacked, or a
            // list holding something other than URIs, must not crash it.
            Log.w(TAG, "Ignored a shared intent that could not be read", error)
            return
        }
        if (shared.isEmpty()) return

        val worker = copier ?: return

        // Decided now, not when the copy finishes. A launch share is handed
        // over through getInitialMedia; sending it as an event too, because
        // the Dart side began listening while it was being copied, would
        // import it twice.
        val reportAsEvent = !initial || eventSinkMedia != null
        if (initial) {
            initialCopyRunning = true
            initialDiscarded = false
        }

        // Copying is the slow part: a large PDF or a batch of scans takes long
        // enough on the main thread to delay the first frame or freeze the
        // running application.
        worker.execute {
            val copied = try {
                copyItems(shared)
            } catch (error: RuntimeException) {
                // SharedInbox.copy reports its own failures by returning null.
                // Caught all the same, so a waiting getInitialMedia is always
                // answered.
                Log.w(TAG, "Could not copy a shared item", error)
                JSONArray()
            }
            mainThread.post { deliver(copied, initial, reportAsEvent) }
        }
    }

    /** One shared item: where it is, and what the intent said it is. */
    private class SharedItem(val uri: Uri, val declaredType: String?)

    /**
     * Lists what [intent] carries, without reading any of it.
     *
     * ACTION_VIEW is read the same way whether or not the intent has a type:
     * a file manager that opens a document with only a data URI is asking for
     * the same thing as one that also names the type. Upstream reported the
     * untyped case as a "url" whose path was the content URI itself.
     */
    private fun sharedItems(intent: Intent): List<SharedItem> {
        val items = mutableListOf<SharedItem>()
        val type = intent.type

        when (intent.action) {
            Intent.ACTION_VIEW -> intent.data?.let { items.add(SharedItem(it, type)) }

            Intent.ACTION_SEND ->
                intent.parcelable<Uri>(Intent.EXTRA_STREAM)?.let { items.add(SharedItem(it, type)) }

            Intent.ACTION_SEND_MULTIPLE -> {
                // Read as a list of anything: before Android 13 the platform
                // does not check what the sender put in it.
                val streams: List<*>? = intent.parcelableArrayList<Uri>(Intent.EXTRA_STREAM)

                // The intent's own type is the only one that applies to every
                // item. EXTRA_MIME_TYPES is the set of types present, in no
                // particular order, so it cannot be matched to the streams by
                // position: that gave a PDF the extension of the image shared
                // with it.
                streams?.forEach { stream ->
                    (stream as? Uri)?.let { items.add(SharedItem(it, type)) }
                }
            }
        }

        return items
    }

    /**
     * Copies each of [shared] into the inbox and describes the copies.
     *
     * Runs on the copying thread. An item that is not a content URI or cannot
     * be read is left out; the others in the same share still arrive. The path
     * reported is always the copy, never a path worked out from the URI.
     */
    private fun copyItems(shared: List<SharedItem>): JSONArray {
        val items = JSONArray()
        for (item in shared) {
            val copy = SharedInbox.copy(applicationContext, item.uri, item.declaredType)
                    ?: continue

            items.put(JSONObject()
                    .put("path", copy.file.path)
                    .put("type", MediaType.fromMimeType(copy.mimeType).value)
                    .put("mimeType", copy.mimeType))
        }
        return items
    }

    /** Hands a finished share to the Dart side. Runs on the main thread. */
    private fun deliver(value: JSONArray, initial: Boolean, reportAsEvent: Boolean) {
        // Nothing usable is not an event. Upstream reported a share with no
        // path, which the Dart side could not decode.
        val usable = value.length() > 0

        if (initial) {
            initialCopyRunning = false
            if (usable && !initialDiscarded) initialMedia = value
            initialDiscarded = false

            val answer = initialMedia?.toString()
            for (waiter in initialWaiters) waiter.success(answer)
            initialWaiters.clear()
        }

        if (!usable) return
        latestMedia = value
        if (reportAsEvent) eventSinkMedia?.success(value.toString())
    }

    enum class MediaType(val value: String) {
        IMAGE("image"), VIDEO("video"), TEXT("text"), FILE("file"), URL("url");

        companion object {
            fun fromMimeType(mimeType: String?): MediaType {
                return when {
                    mimeType?.startsWith("image") == true -> IMAGE
                    mimeType?.startsWith("video") == true -> VIDEO
                    mimeType?.startsWith("text") == true -> TEXT
                    else -> FILE
                }
            }
        }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addOnNewIntentListener(this)
        // LOCAL PATCH: an activity is not guaranteed to have an intent.
        binding.activity.intent?.let { handleIntent(it, true) }
    }

    override fun onDetachedFromActivityForConfigChanges() {
        binding?.removeOnNewIntentListener(this)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addOnNewIntentListener(this)
    }

    override fun onDetachedFromActivity() {
        binding?.removeOnNewIntentListener(this)
    }

    override fun onNewIntent(intent: Intent): Boolean {
        handleIntent(intent, false)
        return false
    }

    inline fun <reified T : Parcelable> Intent.parcelable(key: String): T? = when {
        Build.VERSION.SDK_INT >= 33 -> getParcelableExtra(key, T::class.java)
        else -> @Suppress("DEPRECATION") getParcelableExtra(key) as? T
    }

    inline fun <reified T : Parcelable> Intent.parcelableArrayList(key: String): ArrayList<T>? = when {
        Build.VERSION.SDK_INT >= 33 -> getParcelableArrayListExtra(key, T::class.java)
        else -> @Suppress("DEPRECATION") getParcelableArrayListExtra(key)
    }
}
