package com.kasem.receive_sharing_intent

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Parcelable
import android.os.Build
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

private const val MESSAGES_CHANNEL = "receive_sharing_intent/messages"
private const val EVENTS_CHANNEL_MEDIA = "receive_sharing_intent/events-media"
private const val EVENTS_CHANNEL_TEXT = "receive_sharing_intent/events-text"
private const val TAG = "ReceiveSharingIntent"

class ReceiveSharingIntentPlugin : FlutterPlugin, ActivityAware, MethodCallHandler,
        EventChannel.StreamHandler, NewIntentListener {

    private var initialMedia: JSONArray? = null
    private var latestMedia: JSONArray? = null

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
        setupCallbackChannels(binding.binaryMessenger)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        eventSinkMedia = events
    }

    override fun onCancel(arguments: Any?) {
        eventSinkMedia = null
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "getInitialMedia" -> result.success(initialMedia?.toString())
            "reset" -> {
                initialMedia = null
                latestMedia = null
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    // LOCAL PATCH: this function and the two below it replace upstream's
    // handleIntent, getMediaUris, toJsonObject and getThumbnailAndDuration.
    // See LOCAL_PATCH.md at the root of this package.
    private fun handleIntent(intent: Intent, initial: Boolean) {
        val action = intent.action
        if (action != Intent.ACTION_VIEW
                && action != Intent.ACTION_SEND
                && action != Intent.ACTION_SEND_MULTIPLE) return

        val value = try {
            collectItems(intent)
        } catch (error: RuntimeException) {
            // The intent comes from another application and this runs while
            // the activity is starting. Extras that cannot be unpacked, or a
            // list holding something other than URIs, must not crash it.
            Log.w(TAG, "Ignored a shared intent that could not be read", error)
            return
        }

        // Nothing usable is not an event. Upstream reported a share with no
        // path, which the Dart side could not decode.
        if (value.length() == 0) return

        if (initial) initialMedia = value
        latestMedia = value
        eventSinkMedia?.success(latestMedia?.toString())
    }

    /**
     * Copies every item [intent] carries into the inbox and describes the
     * copies.
     *
     * ACTION_VIEW is read the same way whether or not the intent has a type:
     * a file manager that opens a document with only a data URI is asking for
     * the same thing as one that also names the type. Upstream reported the
     * untyped case as a "url" whose path was the content URI itself.
     */
    private fun collectItems(intent: Intent): JSONArray {
        val items = JSONArray()

        when (intent.action) {
            Intent.ACTION_VIEW -> addItem(items, intent.data, intent.type)

            Intent.ACTION_SEND ->
                addItem(items, intent.parcelable<Uri>(Intent.EXTRA_STREAM), intent.type)

            Intent.ACTION_SEND_MULTIPLE -> {
                // Read as a list of anything: before Android 13 the platform
                // does not check what the sender put in it.
                val streams: List<*>? = intent.parcelableArrayList<Uri>(Intent.EXTRA_STREAM)
                val mimeTypes = intent.getStringArrayExtra(Intent.EXTRA_MIME_TYPES)

                streams?.forEachIndexed { index, stream ->
                    addItem(items, stream as? Uri, mimeTypes?.getOrNull(index) ?: intent.type)
                }
            }
        }

        return items
    }

    /**
     * Copies [uri] into the inbox and appends its description to [items].
     *
     * An item that is missing, is not a content URI or cannot be read is left
     * out; the others in the same share still arrive. The path reported is
     * always the copy, never a path worked out from the URI.
     */
    private fun addItem(items: JSONArray, uri: Uri?, declaredType: String?) {
        if (uri == null) return
        val copy = SharedInbox.copy(applicationContext, uri, declaredType) ?: return

        items.put(JSONObject()
                .put("path", copy.file.path)
                .put("type", MediaType.fromMimeType(copy.mimeType).value)
                .put("mimeType", copy.mimeType))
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
