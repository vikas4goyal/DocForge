package com.kasem.receive_sharing_intent

import android.content.Context
import android.content.SharedPreferences
import java.io.File
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * Remembers the files shared while the application was already open.
 *
 * LOCAL PATCH: new. Android hands a rebuilt activity the intent it was *first*
 * started with. A share that arrived later is not in it, so when the process
 * was killed before that share had been imported, nothing knew of it any more
 * although its copy was still in the inbox.
 *
 * Nothing has to be reported back when a file is finished with. The Dart side
 * deletes the copy then, and a file that is gone is not offered again.
 *
 * Kept per launch, under the name the activity gives it. After the user closed
 * the application there is a new launch, and what the old one had not finished
 * is not brought back, the same as for the share that started it.
 */
internal object KeptShares {

    private const val PREFERENCES = "receive_sharing_intent.kept"
    private const val KEY_LAUNCH = "launch"
    private const val KEY_ITEMS = "items"

    /**
     * Adds [copies] to what [launch] still has to import.
     *
     * Called on the copying thread as soon as the copies are complete, and
     * written with `commit`: in the background the process can be killed at
     * any moment.
     */
    @Synchronized
    fun add(context: Context, launch: String, copies: List<SharedInbox.Copy>) {
        if (copies.isEmpty()) return

        val preferences = preferences(context)
        val items = JSONArray()
        for (copy in read(preferences, launch) + copies) {
            items.put(JSONObject()
                    .put("path", copy.file.path)
                    .put("mimeType", copy.mimeType))
        }
        preferences.edit()
                .putString(KEY_LAUNCH, launch)
                .putString(KEY_ITEMS, items.toString())
                .commit()
    }

    /** What [launch] was given while it was open and has not finished with. */
    @Synchronized
    fun of(context: Context, launch: String): List<SharedInbox.Copy> {
        val kept = read(preferences(context), launch)
        for (copy in kept) {
            // The application clears old inbox folders at startup, going by
            // their date. This one is about to be imported, however long the
            // process was gone.
            copy.file.parentFile?.setLastModified(System.currentTimeMillis())
        }
        return kept
    }

    private fun read(preferences: SharedPreferences, launch: String): List<SharedInbox.Copy> {
        if (preferences.getString(KEY_LAUNCH, null) != launch) return emptyList()
        return try {
            val items = JSONArray(preferences.getString(KEY_ITEMS, null) ?: "[]")
            (0 until items.length())
                    .map { items.getJSONObject(it) }
                    .map {
                        SharedInbox.Copy(
                                File(it.getString("path")),
                                if (it.isNull("mimeType")) null else it.getString("mimeType"))
                    }
                    .filter { it.file.isFile }
        } catch (error: JSONException) {
            emptyList()
        }
    }

    private fun preferences(context: Context): SharedPreferences =
            context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
}
