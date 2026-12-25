package org.localsend.localsend_app

import android.app.DownloadManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import java.util.Locale

/// Opens a local folder path (e.g. `/storage/emulated/0/Download`) or SAF tree URI
/// directly in the Android / ColorOS file manager.
fun openFolderNative(context: Context, pathOrUri: String): Boolean {
    val candidates = mutableListOf<Intent>()

    if (pathOrUri.startsWith("content://")) {
        val uri = Uri.parse(pathOrUri)
        if (DocumentsContract.isTreeUri(uri)) {
            val treeDocId = try {
                DocumentsContract.getTreeDocumentId(uri)
            } catch (_: Exception) {
                null
            }
            if (!treeDocId.isNullOrEmpty()) {
                val docUri = DocumentsContract.buildDocumentUriUsingTree(uri, treeDocId)
                candidates.add(
                    Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(docUri, DocumentsContract.Document.MIME_TYPE_DIR)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                )
                val extDocUri = DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", treeDocId)
                candidates.add(
                    Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(extDocUri, DocumentsContract.Document.MIME_TYPE_DIR)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                )
            }
        }
        candidates.add(
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, DocumentsContract.Document.MIME_TYPE_DIR)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        )
    } else {
        val cleaned = pathOrUri.trimEnd('/')
        val prefix = "/storage/emulated/0"
        val relPath = when {
            cleaned == prefix -> ""
            cleaned.startsWith("$prefix/") -> cleaned.removePrefix("$prefix/")
            else -> "Download"
        }
        val docId = if (relPath.isEmpty()) "primary:" else "primary:$relPath"
        val docUri = DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", docId)
        candidates.add(
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(docUri, DocumentsContract.Document.MIME_TYPE_DIR)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        )
        if (relPath.equals("Download", ignoreCase = true) || relPath.equals("Downloads", ignoreCase = true)) {
            candidates.add(
                Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            )
        }
    }

    // Final reliable fallbacks on OPPO / ColorOS and AOSP
    candidates.add(
        Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    )
    candidates.add(
        Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(
                Uri.parse("content://com.android.externalstorage.documents/root/primary"),
                DocumentsContract.Document.MIME_TYPE_DIR,
            )
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    )

    for (intent in candidates) {
        try {
            if (intent.resolveActivity(context.packageManager) != null) {
                context.startActivity(intent)
                return true
            }
        } catch (_: Exception) {
        }
    }
    return false
}

fun openUri(context: Context, uriStr: String) {
    val uri = Uri.parse(uriStr)
    val intent = Intent(Intent.ACTION_VIEW, uri)
    val type = if (DocumentsContract.isTreeUri(uri) && !DocumentsContract.isDocumentUri(context, uri)) {
        DocumentsContract.Document.MIME_TYPE_DIR
    } else {
        // The table below takes precedence, as providers report e.g. .conf as application/octet-stream,
        // which almost no app opens. The provider type covers extensions missing from the table (e.g. .webp).
        getFileType(uriStr)
            ?: context.contentResolver.getType(uri)?.takeIf { it != "application/octet-stream" }
            ?: "*/*"
    }

    println("Inferred type: $type")

    intent.setDataAndType(uri, type)
    intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    context.startActivity(intent)
}

private fun getFileType(filePath: String): String? {
    val fileExt = filePath.substring(filePath.lastIndexOf(".") + 1).lowercase(Locale.ROOT)
    println("File extension: $fileExt")
    return when (fileExt) {
        "3gp" -> "video/3gpp"
        "torrent" -> "application/x-bittorrent"
        "kml" -> "application/vnd.google-earth.kml+xml"
        "gpx" -> "application/gpx+xml"
        "apk" -> "application/vnd.android.package-archive"
        "asf" -> "video/x-ms-asf"
        "avi" -> "video/x-msvideo"
        "bin", "class", "exe" -> "application/octet-stream"
        "bmp" -> "image/bmp"
        "c" -> "text/plain"
        "conf" -> "text/plain"
        "cpp" -> "text/plain"
        "doc" -> "application/msword"
        "docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        "xls", "csv" -> "application/vnd.ms-excel"
        "xlsx" -> "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        "gif" -> "image/gif"
        "gtar" -> "application/x-gtar"
        "gz" -> "application/x-gzip"
        "h" -> "text/plain"
        "htm" -> "text/html"
        "html" -> "text/html"
        "jar" -> "application/java-archive"
        "java" -> "text/plain"
        "jpeg" -> "image/jpeg"
        "jpg" -> "image/jpeg"
        "js" -> "application/x-javascript"
        "log" -> "text/plain"
        "m3u" -> "audio/x-mpegurl"
        "m4a" -> "audio/mp4a-latm"
        "m4b" -> "audio/mp4a-latm"
        "m4p" -> "audio/mp4a-latm"
        "m4u" -> "video/vnd.mpegurl"
        "m4v" -> "video/x-m4v"
        "mov" -> "video/quicktime"
        "mp2" -> "audio/x-mpeg"
        "mp3" -> "audio/x-mpeg"
        "mp4" -> "video/mp4"
        "mpc" -> "application/vnd.mpohun.certificate"
        "mpe" -> "video/mpeg"
        "mpeg" -> "video/mpeg"
        "mpg" -> "video/mpeg"
        "mpg4" -> "video/mp4"
        "mpga" -> "audio/mpeg"
        "msg" -> "application/vnd.ms-outlook"
        "ogg" -> "audio/ogg"
        "pdf" -> "application/pdf"
        "png" -> "image/png"
        "pps" -> "application/vnd.ms-powerpoint"
        "ppt" -> "application/vnd.ms-powerpoint"
        "pptx" -> "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        "prop" -> "text/plain"
        "rc" -> "text/plain"
        "rmvb" -> "audio/x-pn-realaudio"
        "rtf" -> "application/rtf"
        "sh" -> "text/plain"
        "tar" -> "application/x-tar"
        "tgz" -> "application/x-compressed"
        "txt" -> "text/plain"
        "wav" -> "audio/x-wav"
        "wma" -> "audio/x-ms-wma"
        "wmv" -> "audio/x-ms-wmv"
        "wps" -> "application/vnd.ms-works"
        "xml" -> "text/plain"
        "z" -> "application/x-compress"
        "zip" -> "application/x-zip-compressed"
        else -> null
    }
}
