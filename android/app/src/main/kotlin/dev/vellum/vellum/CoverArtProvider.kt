package dev.vellum.vellum

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.util.Log
import java.io.File
import java.io.FileNotFoundException
import java.security.MessageDigest
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * Read-only [ContentProvider] exposing cached/sidecar cover images as `content://`
 * URIs so external system processes (such as Android Auto) can display artwork.
 *
 * The provider must be exported for those processes, so it only serves paths
 * Vellum itself published: each URI carries `sig`, an HMAC-SHA256 of `path`
 * keyed by a per-install secret that the Dart side (`CoverUriSigner`) stores in
 * [KEY_FILE_NAME] under `filesDir`. Without this check any app on the device
 * could read every image Vellum can read, including the photo library.
 */
class CoverArtProvider : ContentProvider() {
    @Volatile
    private var cachedKey: ByteArray? = null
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

    private fun loadKey(): ByteArray? {
        cachedKey?.let { return it }
        val dir = context?.filesDir ?: return null
        return try {
            val bytes = File(dir, KEY_FILE_NAME).readBytes()
            if (bytes.size == KEY_LENGTH) bytes.also { cachedKey = it } else null
        } catch (e: Exception) {
            Log.w(TAG, "Could not read the cover signing key", e)
            null
        }
    }

    private fun hasValidSignature(path: String, sig: String?): Boolean {
        if (sig.isNullOrEmpty()) return false
        val key = loadKey() ?: return false
        return try {
            val mac = Mac.getInstance("HmacSHA256")
            mac.init(SecretKeySpec(key, "HmacSHA256"))
            val expected = mac.doFinal(path.toByteArray(Charsets.UTF_8))
                .joinToString("") { "%02x".format(it) }
            // Constant-time comparison.
            MessageDigest.isEqual(
                expected.toByteArray(Charsets.US_ASCII),
                sig.lowercase().toByteArray(Charsets.US_ASCII),
            )
        } catch (e: Exception) {
            Log.w(TAG, "Could not verify a cover signature", e)
            false
        }
    }

    private fun resolveCoverFile(uri: Uri): File? {
        // Dart signs the exact (trimmed) path string it publishes.
        val rawPath = uri.getQueryParameter("path")?.trim() ?: return null
        if (rawPath.isEmpty()) return null
        if (!hasValidSignature(rawPath, uri.getQueryParameter("sig"))) return null

        val file = try {
            File(rawPath).canonicalFile
        } catch (e: Exception) {
            Log.w(TAG, "Could not resolve a cover path", e)
            return null
        }

        if (!file.isFile) return null
        val ext = file.extension.lowercase()
        if (ext !in ALLOWED_EXTENSIONS) return null

        // Never allow reading outside cover image types or from private app DB/prefs dirs.
        val appDataDir = context?.applicationInfo?.dataDir?.let {
            try {
                File(it).canonicalPath
            } catch (e: Exception) {
                // Fail closed: the private-dir check below can't run without it.
                Log.w(TAG, "Could not resolve the app data dir", e)
                return null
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
        const val TAG = "CoverArtProvider"
        val ALLOWED_EXTENSIONS = setOf("jpg", "jpeg", "png", "webp")
        const val KEY_FILE_NAME = "cover_uri_key"
        const val KEY_LENGTH = 32
    }
}
