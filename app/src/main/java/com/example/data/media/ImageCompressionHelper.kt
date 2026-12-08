package com.example.data.media

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream

data class CompressedImageResult(
    val localFilePath: String,
    val jpegBytes: ByteArray
)

object ImageCompressionHelper {
    private const val MEDIA_DIR_NAME = "chat_media"
    private const val MAX_DIMENSION_PX = 960
    private const val JPEG_QUALITY = 72
    private const val MAX_IMAGE_BYTES = 380 * 1024 // ~380 KB max per socket photo frame

    suspend fun compressAndSaveFromUri(
        context: Context,
        uri: Uri,
        imageId: String
    ): CompressedImageResult? = withContext(Dispatchers.IO) {
        val resolver = context.contentResolver
        val boundsOptions = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { stream ->
            BitmapFactory.decodeStream(stream, null, boundsOptions)
        }
        if (boundsOptions.outWidth <= 0 || boundsOptions.outHeight <= 0) return@withContext null

        val sampleSize = calculateInSampleSize(
            boundsOptions.outWidth,
            boundsOptions.outHeight,
            MAX_DIMENSION_PX,
            MAX_DIMENSION_PX
        )
        val decodeOptions = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        val bitmap = resolver.openInputStream(uri)?.use { stream ->
            BitmapFactory.decodeStream(stream, null, decodeOptions)
        } ?: return@withContext null

        try {
            val scaled = scaleDownIfNeeded(bitmap, MAX_DIMENSION_PX)
            var quality = JPEG_QUALITY
            val baos = ByteArrayOutputStream()
            do {
                baos.reset()
                scaled.compress(Bitmap.CompressFormat.JPEG, quality, baos)
                quality -= 10
            } while (baos.size() > MAX_IMAGE_BYTES && quality >= 30)

            val bytes = baos.toByteArray()
            if (scaled !== bitmap) scaled.recycle()
            val savedPath = saveBytesToMediaDir(context, imageId, bytes)
                ?: return@withContext null
            CompressedImageResult(localFilePath = savedPath, jpegBytes = bytes)
        } finally {
            bitmap.recycle()
        }
    }

    suspend fun saveIncomingImageBytes(
        context: Context,
        imageId: String,
        bytes: ByteArray
    ): String? = withContext(Dispatchers.IO) {
        saveBytesToMediaDir(context, imageId, bytes)
    }

    private fun saveBytesToMediaDir(context: Context, imageId: String, bytes: ByteArray): String? {
        val safeName = imageId.replace(Regex("[^a-zA-Z0-9_-]"), "") + ".jpg"
        val mediaDir = File(context.filesDir, MEDIA_DIR_NAME).apply { mkdirs() }
        val targetFile = File(mediaDir, safeName)
        val canonicalDir = mediaDir.canonicalPath
        val canonicalTarget = targetFile.canonicalPath
        if (!canonicalTarget.startsWith(canonicalDir + File.separator)) {
            return null
        }
        FileOutputStream(targetFile).use { it.write(bytes) }
        return targetFile.absolutePath
    }

    private fun calculateInSampleSize(
        width: Int,
        height: Int,
        reqWidth: Int,
        reqHeight: Int
    ): Int {
        var inSampleSize = 1
        if (height > reqHeight || width > reqWidth) {
            val halfHeight = height / 2
            val halfWidth = width / 2
            while (halfHeight / inSampleSize >= reqHeight && halfWidth / inSampleSize >= reqWidth) {
                inSampleSize *= 2
            }
        }
        return inSampleSize
    }

    private fun scaleDownIfNeeded(bitmap: Bitmap, maxDim: Int): Bitmap {
        val w = bitmap.width
        val h = bitmap.height
        if (w <= maxDim && h <= maxDim) return bitmap
        val ratio = minOf(maxDim.toFloat() / w.toFloat(), maxDim.toFloat() / h.toFloat())
        return Bitmap.createScaledBitmap(
            bitmap,
            (w * ratio).toInt().coerceAtLeast(1),
            (h * ratio).toInt().coerceAtLeast(1),
            true
        )
    }
}
