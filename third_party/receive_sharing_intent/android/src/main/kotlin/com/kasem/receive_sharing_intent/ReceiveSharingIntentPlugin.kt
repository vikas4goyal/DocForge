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

    /** Where in the launch share each copy came from, keyed by its path. */
    private val launchPositions = mutableMapOf<String, Int>()

    /**
     * Where in the share that started the application the copy at [path] came
     * from, or null when it is not a copy from that share.
     */
    fun launchPositionOf(path: String): Int? = launchPositions[path]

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
            val items = sharedItems(intent)
            if (initial) items.filter { it.position !in finishedLaunchPositions } else items
        } catch (error: RuntimeException) {
            // The intent comes from another application and this runs while
            // the activity is starting. Extras that cannot be unpacked, or a
            // list holding something other than URIs, must not crash it.
            Log.w(TAG, "Ignored a shared intent that could not be read", error)
            return
        }
        if (shared.isEmpty()) return

        val worker = copier ?: return
        val launch = launchName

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
                emptyList()
            }
            // The launch share needs no keeping: Android hands it back itself.
            if (!initial && launch != null) {
                KeptShares.add(applicationContext, launch, copied.map { it.copy })
            }
            mainThread.post { deliver(copied, initial, reportAsEvent) }
        }
    }

    /**
     * One shared item: where it is, what the intent said it is, and its place
     * in the intent.
     *
     * The place is what tells one item from another when the same intent is
     * read again. The path of the copy cannot: it is new every time.
     */
    private class SharedItem(val uri: Uri, val declaredType: String?, val position: Int)

    /** The copy made of the item at [position]. */
    private class CopiedItem(val position: Int, val copy: SharedInbox.Copy)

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
            Intent.ACTION_VIEW -> intent.data?.let { items.add(SharedItem(it, type, 0)) }

            Intent.ACTION_SEND ->
                intent.parcelable<Uri>(Intent.EXTRA_STREAM)?.let { items.add(SharedItem(it, type, 0)) }

            Intent.ACTION_SEND_MULTIPLE -> {
                // Read as a list of anything: before Android 13 the platform
                // does not check what the sender put in it.
                val streams: List<*>? = intent.parcelableArrayList<Uri>(Intent.EXTRA_STREAM)

                // The intent's own type is the only one that applies to every
                // item. EXTRA_MIME_TYPES is the set of types present, in no
                // particular order, so it cannot be matched to the streams by
                // position: that gave a PDF the extension of the image shared
                // with it.
                streams?.forEachIndexed { position, stream ->
                    (stream as? Uri)?.let { items.add(SharedItem(it, type, position)) }
                }
            }
        }

        return items
    }

    /**
     * Copies each of [shared] into the inbox.
     *
     * Runs on the copying thread. An item that is not a content URI or cannot
     * be read is left out; the others in the same share still arrive. The path
     * reported is always the copy, never a path worked out from the URI.
     */
    private fun copyItems(shared: List<SharedItem>): List<CopiedItem> =
            shared.mapNotNull { item ->
                SharedInbox.copy(applicationContext, item.uri, item.declaredType)
                        ?.let { CopiedItem(item.position, it) }
            }

    /** Describes [copied] the way the Dart side reads it. */
    private fun describe(copied: List<SharedInbox.Copy>): JSONArray {
        val items = JSONArray()
        for (copy in copied) {
            items.put(JSONObject()
                    .put("path", copy.file.path)
                    .put("type", MediaType.fromMimeType(copy.mimeType).value)
                    .put("mimeType", copy.mimeType))
        }
        return items
    }

    /** Adds [items] to what the next `getInitialMedia` answers with. */
    private fun addToInitialMedia(items: JSONArray) {
        val waiting = initialMedia ?: JSONArray()
        for (index in 0 until items.length()) waiting.put(items.get(index))
        if (waiting.length() > 0) initialMedia = waiting
    }

    /** Hands a finished share to the Dart side. Runs on the main thread. */
    private fun deliver(copied: List<CopiedItem>, initial: Boolean, reportAsEvent: Boolean) {
        val value = describe(copied.map { it.copy })

        // Nothing usable is not an event. Upstream reported a share with no
        // path, which the Dart side could not decode.
        val usable = value.length() > 0

        if (initial) {
            for (item in copied) launchPositions[item.copy.file.path] = item.position

            initialCopyRunning = false
            if (usable && !initialDiscarded) addToInitialMedia(value)
            initialDiscarded = false

            val answer = initialMedia?.toString()
            for (waiter in initialWaiters) waiter.success(answer)
            initialWaiters.clear()
        }

        if (!usable) return
        latestMedia = value
        if (!reportAsEvent) return

        val sink = eventSinkMedia
        if (sink != null) {
            sink.success(value.toString())
        } else if (!initial) {
            // Dart is not listening yet: the share brought back an activity
            // whose process had been killed, and arrived right behind the
            // intent that activity was first started with. Dart starts
            // listening before it asks for the initial media, so it has still
            // to ask.
            addToInitialMedia(value)
        }
    }

    companion object {
        /**
         * The places in the launch share whose items are finished with.
         *
         * Android hands an activity it rebuilds the intent it was first
         * started with, whole. Items at these places are left out when that
         * intent is read, so they do not arrive a second time.
         *
         * Set by the activity before the plugin is attached to it, every time
         * it is created. Held here, and not put in the intent, because adding
         * to an intent unpacks extras another application wrote, which can
         * throw.
         */
        @JvmStatic
        var finishedLaunchPositions: Set<Int> = emptySet()

        /**
         * What the activity calls this launch, the same across every rebuild
         * of it. Null until the activity has said so, and then nothing shared
         * while the application is open is kept.
         *
         * Set at the same moment as [finishedLaunchPositions].
         */
        @JvmStatic
        var launchName: String? = null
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
        // LOCAL PATCH: what an earlier process of this launch was given while
        // it was open, and was killed before it could import.
        launchName?.let { addToInitialMedia(describe(KeptShares.of(applicationContext, it))) }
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
