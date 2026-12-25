package org.localsend.localsend_app

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import java.util.Locale

data class DcimMediaItem(
    val id: String,
    val fileName: String,
    val size: Long,
    val modifiedMillis: Long,
    val uri: String,
    val path: String?,
    val isVideo: Boolean,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "id" to id,
        "fileName" to fileName,
        "size" to size,
        "modifiedMillis" to modifiedMillis,
        "uri" to uri,
        "path" to path,
        "isVideo" to isVideo,
    )
}

object DcimMediaHelper {
    fun hasPhotoPermission(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.checkSelfPermission(Manifest.permission.READ_MEDIA_IMAGES) == PackageManager.PERMISSION_GRANTED
        } else {
            context.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
        }
    }

    fun hasVideoPermission(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.checkSelfPermission(Manifest.permission.READ_MEDIA_VIDEO) == PackageManager.PERMISSION_GRANTED
        } else {
            context.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
        }
    }

    fun resolveUriById(id: String): Uri? {
        return when {
            id.startsWith("img_") -> {
                val numericId = id.removePrefix("img_").toLongOrNull() ?: return null
                ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, numericId)
            }
            id.startsWith("vid_") -> {
                val numericId = id.removePrefix("vid_").toLongOrNull() ?: return null
                ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, numericId)
            }
            else -> null
        }
    }

    fun listCameraMedia(context: Context, sinceMillis: Long, includeVideos: Boolean): List<DcimMediaItem> {
        val items = mutableListOf<DcimMediaItem>()
        if (hasPhotoPermission(context)) {
            queryDcimMedia(
                context = context,
                uri = MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                idPrefix = "img_",
                isVideo = false,
                sinceMillis = sinceMillis,
                out = items,
            )
        }
        if (includeVideos && hasVideoPermission(context)) {
            queryDcimMedia(
                context = context,
                uri = MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                idPrefix = "vid_",
                isVideo = true,
                sinceMillis = sinceMillis,
                out = items,
            )
        }
        items.sortBy { it.modifiedMillis }
        return if (items.size > 500) items.takeLast(500) else items
    }

    private fun isAllowedMediaPath(rawPath: String): Boolean {
        val p = rawPath.lowercase(Locale.ROOT).replace('\\', '/')
        if (p.contains("/.thumbnails") ||
            p.contains("/cache/") ||
            p.contains("/temp/") ||
            p.contains("android/data/") ||
            p.contains("android/obb/")
        ) {
            return false
        }
        return p.contains("dcim") ||
            p.contains("weixin") ||
            p.contains("wechat") ||
            p.contains("screenshot")
    }

    @Suppress("DEPRECATION")
    private fun queryDcimMedia(
        context: Context,
        uri: Uri,
        idPrefix: String,
        isVideo: Boolean,
        sinceMillis: Long,
        out: MutableList<DcimMediaItem>,
    ) {
        val hasRelativePath = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        val projection = mutableListOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED,
            MediaStore.MediaColumns.DATE_TAKEN,
            MediaStore.MediaColumns.DATA,
        )
        if (hasRelativePath) {
            projection.add(MediaStore.MediaColumns.RELATIVE_PATH)
        }

        val selectionParts = mutableListOf<String>()
        selectionParts.add("${MediaStore.MediaColumns.SIZE} > 0")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            selectionParts.add("${MediaStore.MediaColumns.IS_PENDING} = 0")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            selectionParts.add("${MediaStore.MediaColumns.IS_TRASHED} = 0")
        }

        val selection = selectionParts.joinToString(" AND ")
        val sortOrder = "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"

        var cursor: Cursor? = null
        try {
            cursor = context.contentResolver.query(
                uri,
                projection.toTypedArray(),
                selection,
                null,
                sortOrder,
            )
            if (cursor != null) {
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                val nameCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
                val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
                val modCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_MODIFIED)
                val takenCol = cursor.getColumnIndex(MediaStore.MediaColumns.DATE_TAKEN)
                val dataCol = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
                val relCol = if (hasRelativePath) cursor.getColumnIndex(MediaStore.MediaColumns.RELATIVE_PATH) else -1

                while (cursor.moveToNext() && out.size < 500) {
                    val id = cursor.getLong(idCol)
                    val name = cursor.getString(nameCol) ?: continue
                    val size = cursor.getLong(sizeCol)
                    val modSec = cursor.getLong(modCol)
                    val takenMs = if (takenCol >= 0) cursor.getLong(takenCol) else 0L
                    val timestampMs = maxOf(takenMs, modSec * 1000L)
                    if (timestampMs < sinceMillis) {
                        continue
                    }

                    val dataPath = if (dataCol >= 0) cursor.getString(dataCol) else null
                    val relPath = if (relCol >= 0) cursor.getString(relCol) else null
                    val pathCheck = relPath ?: dataPath ?: ""
                    if (!isAllowedMediaPath(pathCheck)) {
                        continue
                    }

                    val contentUri = ContentUris.withAppendedId(uri, id).toString()
                    out.add(
                        DcimMediaItem(
                            id = "$idPrefix$id",
                            fileName = name,
                            size = size,
                            modifiedMillis = timestampMs,
                            uri = contentUri,
                            path = dataPath,
                            isVideo = isVideo,
                        )
                    )
                }
            }
        } catch (_: Exception) {
        } finally {
            cursor?.close()
        }
    }
}
