package com.baturinigor.svoi

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.PersistableBundle
import android.content.Intent
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.webkit.MimeTypeMap
import androidx.annotation.OptIn
import androidx.core.content.FileProvider
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Отдаёт расшифрованный файл программе, которая умеет его показать.
class OpenFileProvider : FileProvider()

object Files {
    fun listen(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "svoi/files").setMethodCallHandler { call, result ->
            val path = call.argument<String>("path").orEmpty()
            when (call.method) {
                "secret" -> try {
                    // Android не покажет ключ во всплывающем окошке буфера.
                    val clip = ClipData.newPlainText("", call.argument<String>("text").orEmpty())
                    clip.description.extras = PersistableBundle().apply {
                        putBoolean("android.content.extra.IS_SENSITIVE", true)
                    }
                    (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
                        .setPrimaryClip(clip)
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
                // Новые эмодзи есть не в каждом телефоне. С Android 13 есть все наши.
                "glyphs" -> result.success(
                    if (android.os.Build.VERSION.SDK_INT >= 33) emptyList<String>()
                    else android.graphics.Paint().let { paint ->
                        call.argument<List<String>>("all").orEmpty().filterNot { paint.hasGlyph(it) }
                    }
                )
                "open" -> result.success(open(context, path))
                "common" -> result.success(common(path))
                "shrink" -> try {
                    shrink(context, path, result)
                } catch (e: Exception) {
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun open(context: Context, path: String): Boolean = try {
        val file = File(path)
        val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase())
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(FileProvider.getUriForFile(context, "${context.packageName}.files", file), type ?: "*/*")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
        true
    } catch (e: Exception) {
        // Такой файл на этом телефоне открыть нечем.
        false
    }

    /// Откроется ли видео на любом телефоне: H.264, а не HEVC или HDR.
    @OptIn(UnstableApi::class)
    private fun common(path: String): Boolean {
        val reader = MediaExtractor()
        return try {
            reader.setDataSource(path)
            (0 until reader.trackCount)
                .mapNotNull { reader.getTrackFormat(it).getString(MediaFormat.KEY_MIME) }
                .filter { it.startsWith("video/") }
                .all { it == MimeTypes.VIDEO_H264 }
        } catch (e: Exception) {
            true
        } finally {
            reader.release()
        }
    }

    private fun shortSide(path: String): Int {
        val reader = MediaMetadataRetriever()
        return try {
            reader.setDataSource(path)
            val width = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toInt() ?: 0
            val height = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toInt() ?: 0
            minOf(width, height)
        } finally {
            reader.release()
        }
    }

    /// Видео 720p: в чате не отличить, а уходит в несколько раз быстрее.
    @OptIn(UnstableApi::class)
    private fun shrink(context: Context, path: String, result: MethodChannel.Result) {
        val target = File(context.cacheDir, "small-${System.nanoTime()}.mp4")
        val smaller = if (shortSide(path) > 720) listOf<Effect>(Presentation.createForShortSide(720)) else emptyList()
        val item = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(File(path))))
            .setEffects(Effects(emptyList(), smaller))
            .build()
        Transformer.Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .addListener(
                object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, exportResult: ExportResult) =
                        result.success(target.path)

                    override fun onError(
                        composition: Composition,
                        exportResult: ExportResult,
                        exportException: ExportException,
                    ) {
                        target.delete()
                        result.success(null)
                    }
                },
            )
            .build()
            .start(item, target.path)
    }
}
