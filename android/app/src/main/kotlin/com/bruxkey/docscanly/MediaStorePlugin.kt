package com.bruxkey.docscanly

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException

/**
 * Bridges the user-visible `Documents/DocScanly` folder to Dart.
 *
 * Android 10 introduced scoped storage, which forbids writing arbitrary paths
 * into shared `Documents/`. MediaStore is the only route that reaches a folder
 * every file manager can see without a runtime permission or a folder picker,
 * and it is the reason this class exists rather than a `dart:io` path — see
 * `design.md` D3.
 *
 * Below API 29 the legacy direct-path branch is used, because MediaStore's
 * `RELATIVE_PATH` column does not exist there and the filesystem is reachable
 * with the legacy storage permission the manifest declares for those versions.
 *
 * Every method reports failures through the error codes `MediaStoreChannel`
 * on the Dart side knows how to interpret: `storage_full`, `not_found` and
 * `nested_unsupported`.
 */
class MediaStorePlugin(private val context: Context) : MethodChannel.MethodCallHandler {

    private var channel: MethodChannel? = null

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL_NAME).also { it.setMethodCallHandler(this) }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "migrateLegacyLibrary" -> {
                    LegacyMediaStoreMigration(context).run()
                    result.success(null)
                }
                "createFolder" -> {
                    createFolder(call.argument<String>("relativePath")!!)
                    result.success(null)
                }
                "deleteFolder" -> {
                    deleteFolder(call.argument<String>("relativePath")!!)
                    result.success(null)
                }
                "renameFolder" -> {
                    renameFolder(
                        call.argument<String>("relativePath")!!,
                        call.argument<String>("newName")!!,
                    )
                    result.success(null)
                }
                "moveFolder" -> {
                    moveFolder(
                        call.argument<String>("fromRelativePath")!!,
                        call.argument<String>("toRelativePath")!!,
                    )
                    result.success(null)
                }
                "list" -> result.success(
                    list(
                        call.argument<String>("relativePath")!!,
                        call.argument<Boolean>("recursive") ?: false,
                    )
                )
                "listFolders" -> result.success(
                    listFolders(call.argument<String>("relativePath")!!)
                )
                "writeFile" -> {
                    writeFile(
                        call.argument<String>("relativePath")!!,
                        call.argument<String>("displayName")!!,
                        call.argument<String>("sourcePath")!!,
                    )
                    result.success(null)
                }
                "createFile" -> result.success(
                    createFile(
                        call.argument<String>("relativePath")!!,
                        call.argument<String>("displayName")!!,
                        call.argument<String>("sourcePath")!!,
                    )
                )
                "deleteCreatedFile" -> {
                    deleteCreatedFile(
                        call.argument<String>("relativePath")!!,
                        call.argument<String>("displayName")!!,
                        call.argument<String>("token")!!,
                    )
                    result.success(null)
                }
                "copyToCache" -> {
                    copyToCache(
                        call.argument<String>("relativePath")!!,
                        call.argument<String>("displayName")!!,
                        call.argument<String>("destinationPath")!!,
                    )
                    result.success(null)
                }
                "moveFile" -> {
                    moveFile(
                        call.argument<String>("fromRelativePath")!!,
                        call.argument<String>("fromDisplayName")!!,
                        call.argument<String>("toRelativePath")!!,
                        call.argument<String>("toDisplayName")!!,
                    )
                    result.success(null)
                }
                "deleteFile" -> {
                    deleteFile(
                        call.argument<String>("relativePath")!!,
                        call.argument<String>("displayName")!!,
                    )
                    result.success(null)
                }
                "exists" -> result.success(
                    findId(
                        call.argument<String>("relativePath")!!,
                        call.argument<String>("displayName")!!,
                    ) != null || legacyFile(
                        call.argument<String>("relativePath")!!,
                        call.argument<String>("displayName")!!,
                    ).exists()
                )
                else -> result.notImplemented()
            }
        } catch (error: FileNotFoundException) {
            result.error(ERROR_NOT_FOUND, error.message, null)
        } catch (error: FileAlreadyExistsException) {
            result.error(ERROR_ALREADY_EXISTS, error.message, null)
        } catch (error: IOException) {
            // ENOSPC surfaces as an IOException whose message names the
            // condition; there is no typed exception for a full volume.
            if (error.message?.contains("space", ignoreCase = true) == true ||
                error.message?.contains("ENOSPC") == true
            ) {
                result.error(ERROR_STORAGE_FULL, error.message, null)
            } else {
                result.error(ERROR_IO, error.message, null)
            }
        } catch (error: UnsupportedOperationException) {
            // Thrown below when an OEM build refuses a nested RELATIVE_PATH.
            result.error(ERROR_NESTED_UNSUPPORTED, error.message, null)
        } catch (error: IllegalArgumentException) {
            result.error(ERROR_NESTED_UNSUPPORTED, error.message, null)
        } catch (error: Exception) {
            result.error(ERROR_IO, error.message, null)
        }
    }

    // ── Folders ──────────────────────────────────────────────────────

    /**
     * Creates a folder by creating the directory on disk.
     *
     * MediaStore has no folder rows: a folder exists exactly when something
     * inside it does, or when the directory itself is present. Creating the
     * directory is what makes an *empty* folder visible in a file manager,
     * which a user who has just tapped "New folder" expects to see.
     */
    private fun createFolder(relativePath: String) {
        val directory = directoryFor(relativePath)
        if (!directory.exists() && !directory.mkdirs()) {
            throw UnsupportedOperationException("cannot create $relativePath")
        }
    }

    private fun deleteFolder(relativePath: String) {
        // Remove the MediaStore rows first so nothing is left indexed pointing
        // at files that are about to disappear.
        for (item in queryItems(relativePath, recursive = true)) {
            val id = item["id"] as Long
            context.contentResolver.delete(itemUri(id), null, null)
        }
        directoryFor(relativePath).deleteRecursively()
    }

    private fun renameFolder(relativePath: String, newName: String) {
        val source = directoryFor(relativePath)
        if (!source.exists()) throw FileNotFoundException(relativePath)

        val destination = File(source.parentFile, newName)
        if (!source.renameTo(destination)) {
            throw IOException("cannot rename $relativePath to $newName")
        }
        // The rows still name the old path; re-point each one so a later query
        // finds the files where they now are.
        val oldPrefix = normalise(relativePath)
        val newPrefix = normalise(
            oldPrefix.trimEnd('/').substringBeforeLast('/') + "/" + newName
        )
        repointRows(queryItems(oldPrefix, recursive = true), oldPrefix, newPrefix)
    }

    private fun moveFolder(fromRelativePath: String, toRelativePath: String) {
        val source = directoryFor(fromRelativePath)
        val destination = directoryFor(toRelativePath)
        val oldPrefix = normalise(fromRelativePath)
        val newPrefix = normalise(toRelativePath)
        val items = queryItems(oldPrefix, recursive = true)
        if (!source.exists()) {
            if (!destination.exists()) throw FileNotFoundException(fromRelativePath)
            // A replay after the directory already moved: finish re-pointing
            // any row that still names the old path instead of reporting
            // success with rows left behind.
            repointRows(items, oldPrefix, newPrefix)
            return
        }
        destination.parentFile?.mkdirs()
        if (!source.renameTo(destination)) {
            throw IOException("cannot move $fromRelativePath to $toRelativePath")
        }
        repointRows(items, oldPrefix, newPrefix)
    }

    /**
     * Re-points every row in [items] from [oldPrefix] to [newPrefix].
     *
     * Attempts every row, then fails if any update changed nothing, so the
     * caller learns that some MediaStore entries still name the old location
     * and can repair its index instead of acknowledging the whole move.
     */
    private fun repointRows(
        items: List<Map<String, Any?>>,
        oldPrefix: String,
        newPrefix: String,
    ) {
        val missed = mutableListOf<String>()
        for (item in items) {
            val id = item["id"] as Long
            // Pre-Q (legacy) entries are plain files with no MediaStore row
            // (id 0): the directory rename already moved them, and there is
            // nothing to re-point.
            if (id == 0L) continue
            val itemPath = item["relativePath"] as String
            val newPath = newPrefix + itemPath.removePrefix(oldPrefix)
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.RELATIVE_PATH, newPath)
            }
            if (context.contentResolver.update(itemUri(id), values, null, null) == 0) {
                val name = item["displayName"] as String
                missed += File(sharedRoot(), "$itemPath$name").path
                missed += File(sharedRoot(), "$newPath$name").path
            }
        }
        if (missed.isNotEmpty()) {
            // The files are already at the destination. Ask MediaStore to
            // rescan both locations, so the stale rows are dropped and the
            // files are indexed where they now are: the next reconciliation
            // then reads the truth instead of the old paths.
            MediaScannerConnection.scanFile(context, missed.toTypedArray(), null, null)
            throw IOException("${missed.size / 2} of ${items.size} items were not re-pointed")
        }
    }

    private fun listFolders(relativePath: String): List<String> {
        val directory = directoryFor(relativePath)
        val onDisk = directory.listFiles()
            ?.filter { it.isDirectory && !it.name.startsWith(".") }
            ?.map { it.name }
            .orEmpty()

        // A folder can also be implied by an indexed file inside it, which is
        // what happens when another application writes into our tree.
        val prefix = normalise(relativePath)
        val implied = queryItems(prefix, recursive = true).mapNotNull { item ->
            val itemPath = item["relativePath"] as String
            itemPath.removePrefix(prefix).trim('/').split('/').firstOrNull()
        }.filter { it.isNotEmpty() }

        return (onDisk + implied).distinct()
    }

    // ── Files ────────────────────────────────────────────────────────

    private fun list(relativePath: String, recursive: Boolean): List<Map<String, Any?>> =
        queryItems(normalise(relativePath), recursive).map { item ->
            mapOf(
                "relativePath" to item["relativePath"],
                "displayName" to item["displayName"],
                "size" to item["size"],
                "modified" to item["modified"],
            )
        }

    private fun writeFile(relativePath: String, displayName: String, sourcePath: String) {
        val source = File(sourcePath)
        if (!source.exists()) throw FileNotFoundException(sourcePath)

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val destination = legacyFile(relativePath, displayName)
            destination.parentFile?.mkdirs()
            source.copyTo(destination, overwrite = true)
            return
        }

        // Replace rather than accumulate: MediaStore will happily create a
        // second row with the same display name, which would show the user two
        // identical files where they asked for one.
        findId(relativePath, displayName)?.let {
            context.contentResolver.delete(itemUri(it), null, null)
        }

        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            put(MediaStore.MediaColumns.MIME_TYPE, PDF_MIME_TYPE)
            put(MediaStore.MediaColumns.RELATIVE_PATH, normalise(relativePath))
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }

        val uri = context.contentResolver.insert(collection(), values)
            ?: throw UnsupportedOperationException("insert refused for $relativePath")

        context.contentResolver.openOutputStream(uri)?.use { output ->
            source.inputStream().use { it.copyTo(output) }
        } ?: throw IOException("cannot open $uri for writing")

        // Clearing IS_PENDING is what publishes the row; until then no other
        // application can see the file, so a failed write leaves nothing
        // half-visible in the user's folder.
        context.contentResolver.update(
            uri,
            ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
            null,
            null,
        )
    }

    /**
     * Copies [sourcePath] into a new item, never replacing an existing one.
     *
     * Returns the name the item really got and a token [deleteCreatedFile]
     * recognises it by. Anything this call created is removed again when it
     * fails part-way.
     */
    private fun createFile(
        relativePath: String,
        displayName: String,
        sourcePath: String,
    ): Map<String, String> {
        val source = File(sourcePath)
        if (!source.exists()) throw FileNotFoundException(sourcePath)

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val destination = legacyFile(relativePath, displayName)
            destination.parentFile?.mkdirs()
            // Claims the name in one step that fails if anything has it.
            if (!destination.createNewFile()) throw FileAlreadyExistsException(destination)
            try {
                source.copyTo(destination, overwrite = true)
            } catch (error: Exception) {
                destination.delete()
                throw error
            }
            return mapOf("displayName" to displayName, "token" to legacyToken(destination))
        }

        if (findId(relativePath, displayName) != null) {
            throw FileAlreadyExistsException(File(directoryFor(relativePath), displayName))
        }

        val resolver = context.contentResolver
        val uri = resolver.insert(
            collection(),
            ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
                put(MediaStore.MediaColumns.MIME_TYPE, PDF_MIME_TYPE)
                put(MediaStore.MediaColumns.RELATIVE_PATH, normalise(relativePath))
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            },
        ) ?: throw UnsupportedOperationException("insert refused for $relativePath")

        try {
            resolver.openOutputStream(uri)?.use { output ->
                source.inputStream().use { it.copyTo(output) }
            } ?: throw IOException("cannot open $uri for writing")

            val published = resolver.update(
                uri,
                ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
                null,
                null,
            )
            if (published == 0) throw IOException("cannot publish $uri")

            // Read back rather than assumed: a file another application put
            // here is invisible to findId, and MediaStore then gives this item
            // a free name of its own instead of refusing.
            val actualName = displayNameOf(uri) ?: throw IOException("cannot read back $uri")
            return mapOf(
                "displayName" to actualName,
                "token" to ContentUris.parseId(uri).toString(),
            )
        } catch (error: Exception) {
            try {
                resolver.delete(uri, null, null)
            } catch (cleanup: Exception) {
                // The original failure is the one worth reporting.
                error.addSuppressed(cleanup)
            }
            throw error
        }
    }

    private fun displayNameOf(uri: Uri): String? =
        context.contentResolver.query(
            uri,
            arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }

    private fun deleteCreatedFile(relativePath: String, displayName: String, token: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val file = legacyFile(relativePath, displayName)
            if (file.exists() && legacyToken(file) == token) file.delete()
            return
        }
        // By row rather than by name, so whatever has the name now is safe.
        context.contentResolver.delete(itemUri(token.toLong()), null, null)
    }

    /** Tells the file now at a path from any other that could be put there. */
    private fun legacyToken(file: File): String = "${file.length()}:${file.lastModified()}"

    private fun copyToCache(
        relativePath: String,
        displayName: String,
        destinationPath: String,
    ) {
        val destination = File(destinationPath)
        destination.parentFile?.mkdirs()

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val source = legacyFile(relativePath, displayName)
            if (!source.exists()) throw FileNotFoundException(relativePath + displayName)
            source.copyTo(destination, overwrite = true)
            return
        }

        val id = findId(relativePath, displayName)
            ?: throw FileNotFoundException(relativePath + displayName)

        context.contentResolver.openInputStream(itemUri(id))?.use { input ->
            destination.outputStream().use { input.copyTo(it) }
        } ?: throw FileNotFoundException(relativePath + displayName)
    }

    private fun moveFile(
        fromRelativePath: String,
        fromDisplayName: String,
        toRelativePath: String,
        toDisplayName: String,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val source = legacyFile(fromRelativePath, fromDisplayName)
            if (!source.exists()) throw FileNotFoundException(fromDisplayName)
            val destination = legacyFile(toRelativePath, toDisplayName)
            destination.parentFile?.mkdirs()
            if (!source.renameTo(destination)) throw IOException("cannot move")
            return
        }

        val id = findId(fromRelativePath, fromDisplayName)
            ?: throw FileNotFoundException(fromRelativePath + fromDisplayName)

        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, toDisplayName)
            put(MediaStore.MediaColumns.RELATIVE_PATH, normalise(toRelativePath))
        }
        val updated = context.contentResolver.update(itemUri(id), values, null, null)
        if (updated == 0) throw IOException("cannot move $fromDisplayName")
    }

    private fun deleteFile(relativePath: String, displayName: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            legacyFile(relativePath, displayName).delete()
            return
        }
        // Already-absent is success: deletion has to be idempotent so a retry
        // after a partial failure can complete.
        findId(relativePath, displayName)?.let {
            context.contentResolver.delete(itemUri(it), null, null)
        }
    }

    // ── Querying ─────────────────────────────────────────────────────

    private fun queryItems(relativePath: String, recursive: Boolean): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return legacyQuery(relativePath, recursive)
        }

        val prefix = normalise(relativePath)
        // Folder names may contain LIKE wildcards (`%`, `_`); escape them so a
        // recursive query matches this subtree literally and nothing beside it.
        val selection = if (recursive) {
            "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ? ESCAPE '\\'"
        } else {
            "${MediaStore.MediaColumns.RELATIVE_PATH} = ?"
        }
        val argument = if (recursive) "${escapeLike(prefix)}%" else prefix

        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.RELATIVE_PATH,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED,
        )

        val items = mutableListOf<Map<String, Any?>>()
        context.contentResolver.query(
            collection(),
            projection,
            selection,
            arrayOf(argument),
            null,
        )?.use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val nameColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
            val pathColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.RELATIVE_PATH)
            val sizeColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
            val modifiedColumn =
                cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_MODIFIED)

            while (cursor.moveToNext()) {
                val itemPath = cursor.getString(pathColumn) ?: ""
                // Belt and braces for providers that ignore ESCAPE: only rows
                // genuinely inside the subtree are returned, and so only they
                // can ever be rewritten by a rename or move.
                if (recursive && !itemPath.startsWith(prefix)) continue
                items += mapOf(
                    "id" to cursor.getLong(idColumn),
                    "displayName" to cursor.getString(nameColumn),
                    "relativePath" to itemPath,
                    "size" to cursor.getLong(sizeColumn),
                    "modified" to cursor.getLong(modifiedColumn),
                )
            }
        }
        return items
    }

    private fun escapeLike(value: String): String =
        value.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")

    private fun findId(relativePath: String, displayName: String): Long? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null

        context.contentResolver.query(
            collection(),
            arrayOf(MediaStore.MediaColumns._ID),
            "${MediaStore.MediaColumns.RELATIVE_PATH} = ? AND " +
                "${MediaStore.MediaColumns.DISPLAY_NAME} = ?",
            arrayOf(normalise(relativePath), displayName),
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) return cursor.getLong(0)
        }
        return null
    }

    /**
     * Walks the filesystem directly, for API levels before scoped storage.
     */
    private fun legacyQuery(relativePath: String, recursive: Boolean): List<Map<String, Any?>> {
        val directory = directoryFor(relativePath)
        if (!directory.exists()) return emptyList()

        val files = if (recursive) directory.walkTopDown() else directory.listFiles()?.asSequence()
            ?: emptySequence()

        return files.filter { it.isFile && !it.name.startsWith(".") }.map { file ->
            val parent = file.parentFile?.absolutePath.orEmpty()
            val root = sharedRoot().absolutePath
            mapOf(
                "id" to 0L,
                "displayName" to file.name,
                "relativePath" to (parent.removePrefix(root).trim('/') + "/"),
                "size" to file.length(),
                "modified" to (file.lastModified() / 1000),
            )
        }.toList()
    }

    // ── Paths ────────────────────────────────────────────────────────

    private fun collection(): Uri =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Files.getContentUri("external")
        }

    private fun itemUri(id: Long): Uri = ContentUris.withAppendedId(collection(), id)

    private fun sharedRoot(): File =
        Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS).parentFile
            ?: Environment.getExternalStorageDirectory()

    private fun directoryFor(relativePath: String): File =
        File(sharedRoot(), normalise(relativePath).trimEnd('/'))

    private fun legacyFile(relativePath: String, displayName: String): File =
        File(directoryFor(relativePath), displayName)

    /**
     * Normalises a relative path to MediaStore's expected form.
     *
     * `RELATIVE_PATH` must name the containing folder and must end with a
     * separator; a value that does not is rejected on some builds and silently
     * accepted on others, which would make the same write land in two places.
     */
    private fun normalise(relativePath: String): String {
        val trimmed = relativePath.trim('/')
        return if (trimmed.isEmpty()) "" else "$trimmed/"
    }

    private companion object {
        const val CHANNEL_NAME = "com.bruxkey.docscanly/media_store"
        const val PDF_MIME_TYPE = "application/pdf"
        const val ERROR_NOT_FOUND = "not_found"
        const val ERROR_ALREADY_EXISTS = "already_exists"
        const val ERROR_STORAGE_FULL = "storage_full"
        const val ERROR_NESTED_UNSUPPORTED = "nested_unsupported"
        const val ERROR_IO = "io_error"
    }
}
