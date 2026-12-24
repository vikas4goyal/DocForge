package com.kasem.receive_sharing_intent

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Log
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.Locale
import java.util.UUID

/**
 * Copies content another application shared into this application's cache.
 *
 * LOCAL PATCH: replaces upstream's `FileDirectory`, which tried to turn a
 * content URI into a file path. That had two faults this file exists to remove:
 *
 * * For a file on internal storage it built a `/storage/emulated/0/...` path
 *   by hand and copied nothing. This application has no storage permission,
 *   so the path could be seen but not read and the import failed.
 * * Otherwise it copied the stream to `cacheDir/<display name>`, where the
 *   display name is whatever the sending application said. A name such as
 *   `../shared_prefs/x.xml` wrote outside the cache.
 *
 * Here the only thing ever returned is a file this class wrote itself, inside
 * a new directory of its own, under a name with no directory part.
 */
internal object SharedInbox {

    private const val TAG = "SharedInbox"

    /** The folder, inside the cache, that holds one sub-folder per shared item. */
    const val DIRECTORY = "shared_inbox"

    /**
     * How many characters of the sender's name are kept, before the extension.
     *
     * A file name may be 255 bytes long and a character can take three, so
     * this leaves room for the longest extension added below.
     */
    private const val MAX_STEM_LENGTH = 80

    /** The extensions the application can import. Mirrors `ImportRules` in Dart. */
    private val SUPPORTED_EXTENSIONS = setOf(
            "pdf", "jpg", "jpeg", "png", "heic", "heif", "webp", "bmp", "tif", "tiff"
    )

    /** A finished copy, and what the sender said it is. */
    class Copy(val file: File, val mimeType: String?)

    /**
     * Copies [uri] into a new directory of its own and returns the copy.
     *
     * Returns null when the item cannot be used, having left nothing behind.
     * Never throws: one unreadable item must not take the application down
     * with it, or cost the other items of the same share.
     *
     * Reads the whole item, so it is called on a worker thread and never on
     * the main one.
     *
     * [declaredType] is the type the intent carried. It is used only when the
     * provider itself does not report one.
     */
    fun copy(context: Context, uri: Uri, declaredType: String?): Copy? {
        // Only content URIs. A file URI would let the sender point the import
        // at one of this application's own private files.
        if (!ContentResolver.SCHEME_CONTENT.equals(uri.scheme, ignoreCase = true)) {
            Log.w(TAG, "Refused a shared item that is not a content URI")
            return null
        }

        var directory: File? = null
        try {
            // Not our own providers either. The sender cannot read what they
            // serve, but this application can, so a URI naming one of them
            // would have it import a file of its own on the sender's say-so.
            if (isOwnProvider(context, uri)) {
                Log.w(TAG, "Refused a shared item served by this application")
                return null
            }

            val resolver = context.contentResolver
            val mimeType = resolver.getType(uri) ?: declaredType
            val name = fileName(displayName(resolver, uri), mimeType)

            // A new directory per item: two items with the same name cannot
            // overwrite each other, and nothing the sender chooses decides
            // where the file goes.
            val created = File(File(context.cacheDir, DIRECTORY), UUID.randomUUID().toString())
            directory = created
            if (!created.mkdirs()) {
                throw IOException("could not create the inbox directory")
            }

            val target = File(created, name)
            // The name was reduced to a plain file name above. Checked again
            // here, so a mistake in that code cannot become a write elsewhere.
            if (target.parentFile != created) {
                throw IOException("the shared name is not a plain file name")
            }

            val input = resolver.openInputStream(uri)
                    ?: throw IOException("the provider returned no stream")
            input.use { source ->
                FileOutputStream(target).use { sink -> source.copyTo(sink) }
            }

            return Copy(target, mimeType)
        } catch (error: IOException) {
            // Includes FileNotFoundException, which is how a missing or
            // unreadable item is reported.
            Log.w(TAG, "Skipped a shared item that could not be copied", error)
        } catch (error: RuntimeException) {
            // SecurityException when the sender granted no read access,
            // IllegalArgumentException from a provider that does not know the
            // URI, and whatever else a provider in another process throws.
            Log.w(TAG, "Skipped a shared item that could not be read", error)
        }

        // A failed copy leaves nothing behind.
        directory?.deleteRecursively()
        return null
    }

    /**
     * Whether [uri] is served by a content provider this application declares.
     *
     * Decided by asking the system who owns the authority, not by comparing
     * names: nothing obliges a plugin to name its provider after the package.
     */
    private fun isOwnProvider(context: Context, uri: Uri): Boolean {
        // An authority can carry a user id in front, as in "10@authority".
        val authority = uri.authority?.substringAfterLast('@') ?: return false
        @Suppress("DEPRECATION")
        val provider = context.packageManager.resolveContentProvider(authority, 0)
        return provider?.packageName == context.packageName
    }

    /**
     * Asks the provider what the item is called.
     *
     * Returns null when it does not say. A provider is not obliged to have a
     * display-name column, so its absence is an ordinary answer and the copy
     * goes ahead under a name made up in [fileName].
     */
    private fun displayName(resolver: ContentResolver, uri: Uri): String? {
        return try {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { cursor ->
                        // getColumnIndex, not getColumnIndexOrThrow: a missing
                        // column is -1 here instead of an exception.
                        val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (column >= 0 && cursor.moveToFirst() && !cursor.isNull(column)) {
                            cursor.getString(column)
                        } else {
                            null
                        }
                    }
        } catch (error: RuntimeException) {
            // Whether the item can be read is decided when its stream is
            // opened. Not being told its name is not a reason to refuse it.
            Log.w(TAG, "The provider did not give a name for a shared item", error)
            null
        }
    }

    /**
     * Builds the name of the copy from what the sender called the item.
     *
     * The result is always a plain file name: no directory part, no control
     * characters, a bounded length, and an extension the application can
     * import whenever [mimeType] says what the file is.
     */
    internal fun fileName(displayName: String?, mimeType: String?): String {
        // The last path segment only, whichever separator was used.
        val base = (displayName ?: "")
                .substringAfterLast('/')
                .substringAfterLast('\\')

        var name = base
                .filter { character -> isAllowedInName(character) }
                .trim()
                // No leading dots: ".." is not a file name, and a hidden file
                // is not what anyone means to share.
                .trimStart('.')
                .trim()

        val dot = name.lastIndexOf('.')
        val extension = if (dot > 0 && dot < name.length - 1) {
            name.substring(dot + 1).lowercase(Locale.ROOT)
        } else {
            ""
        }

        var suffix = ""
        if (extension in SUPPORTED_EXTENSIONS) {
            suffix = name.substring(dot)
            name = name.substring(0, dot)
        } else {
            // "Statement" shared as application/pdf, or "scan.tmp" shared as
            // image/jpeg. Without a known extension the Dart side would have
            // to refuse a file the sender described perfectly well.
            val fromType = extensionFor(mimeType)
            if (fromType != null) suffix = ".$fromType"
        }

        name = name.trim().take(MAX_STEM_LENGTH)
        // Cutting at a fixed length can split a character that takes two
        // units, which would leave half of it behind.
        if (name.isNotEmpty() && Character.isHighSurrogate(name[name.length - 1])) {
            name = name.substring(0, name.length - 1)
        }
        name = name.trim()

        if (name.isEmpty()) {
            // Also becomes the suggested document title, so it reads as one.
            name = if (mimeType?.startsWith("image/", ignoreCase = true) == true) {
                "Shared image"
            } else {
                "Shared document"
            }
        }

        return name + suffix
    }

    /** Whether [character] may appear in the name of a copy. */
    private fun isAllowedInName(character: Char): Boolean {
        if (character == '/' || character == '\\') return false
        if (Character.isISOControl(character)) return false
        // Invisible formatting characters, such as the one that reverses the
        // reading direction and makes "fdp.exe" look like "exe.pdf".
        if (Character.getType(character) == Character.FORMAT.toInt()) return false
        return true
    }

    /** The extension for [mimeType], or null when the application cannot import it. */
    private fun extensionFor(mimeType: String?): String? {
        val type = mimeType?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT)
        return when (type) {
            "application/pdf" -> "pdf"
            "image/jpeg", "image/jpg" -> "jpg"
            "image/png" -> "png"
            "image/heic" -> "heic"
            "image/heif" -> "heif"
            "image/webp" -> "webp"
            "image/bmp", "image/x-ms-bmp" -> "bmp"
            "image/tiff" -> "tif"
            else -> null
        }
    }
}
