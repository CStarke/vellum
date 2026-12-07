package dev.vellum.vellum

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException

/**
 * Read-only [ContentProvider] exposing cached/sidecar cover images as `content://`
 * URIs so external system processes (such as Android Auto) can display artwork.
 */
class CoverArtProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? {
        val file = resolveCoverFile(uri) ?: return null
        val cols = projection ?: arrayOf(
            OpenableColumns.DISPLAY_NAME,
            OpenableColumns.SIZE,
        )
        val cursor = MatrixCursor(cols, 1)
        val row = Array<Any?>(cols.size) { index ->
            when (cols[index]) {
                OpenableColumns.DISPLAY_NAME -> file.name
                OpenableColumns.SIZE -> file.length()
                else -> null
            }
        }
        cursor.addRow(row)
        return cursor
    }

    override fun getType(uri: Uri): String? {
        val ext = resolveCoverFile(uri)?.extension?.lowercase() ?: return null
        return when (ext) {
            "png" -> "image/png"
            "webp" -> "image/webp"
            "jpg", "jpeg" -> "image/jpeg"
            else -> null
        }
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") {
            throw FileNotFoundException("CoverArtProvider is read-only")
        }
        val file = resolveCoverFile(uri)
            ?: throw FileNotFoundException("Cover image not found for $uri")
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0

    private fun resolveCoverFile(uri: Uri): File? {
        val rawPath = uri.getQueryParameter("path")?.trim() ?: return null
        if (rawPath.isEmpty()) return null

        val file = try {
            File(rawPath).canonicalFile
        } catch (_: Exception) {
            return null
        }

        if (!file.isFile) return null
        val ext = file.extension.lowercase()
        if (ext !in ALLOWED_EXTENSIONS) return null

        // Never allow reading outside cover image types or from private app DB/prefs dirs.
        val appDataDir = context?.applicationInfo?.dataDir?.let {
            try {
                File(it).canonicalPath
            } catch (_: Exception) {
                null
            }
        }
        if (appDataDir != null) {
            val dbDir = "$appDataDir${File.separator}databases"
            val prefsDir = "$appDataDir${File.separator}shared_prefs"
            val path = file.path
            if (path.startsWith(dbDir) || path.startsWith(prefsDir)) {
                return null
            }
        }
        return file
    }

    private companion object {
        val ALLOWED_EXTENSIONS = setOf("jpg", "jpeg", "png", "webp")
    }
}
