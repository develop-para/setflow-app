package com.teampara.setflow

import android.content.Context
import android.net.Uri
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import android.os.Handler
import android.os.Looper

/** Reads certificate text locally. It neither uploads images nor verifies identity. */
class TrainerCredentialOcrBridge(context: Context) : MethodChannel.MethodCallHandler {
    private val appContext = context.applicationContext
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "recognize") {
            result.notImplemented()
            return
        }
        val bytes = call.argument<ByteArray>("bytes")
        if (bytes == null || bytes.isEmpty() || bytes.size > MAX_BYTES) {
            result.error("invalid_image", "A certificate image up to 4MB is required.", null)
            return
        }
        // File loading handles JPEG EXIF orientation and stays off the UI thread.
        // InputImage owns decoded pixels; the temporary source is removed before
        // recognition, including every failure path.
        worker.execute {
            val image = try {
                val source = File.createTempFile("credential-", ".jpg", appContext.cacheDir)
                try {
                    source.writeBytes(bytes)
                    InputImage.fromFilePath(appContext, Uri.fromFile(source))
                } finally {
                    source.delete()
                }
            } catch (_: Exception) {
                main.post {
                    result.error("invalid_image", "The certificate image could not be read.", null)
                }
                return@execute
            }
            main.post {
                val recognizer = TextRecognition.getClient(KoreanTextRecognizerOptions.Builder().build())
                try {
                    recognizer.process(image)
                        .addOnSuccessListener { text -> result.success(text.text) }
                        .addOnFailureListener {
                            result.error("recognition_failed", "Certificate text recognition failed.", null)
                        }
                        .addOnCompleteListener { recognizer.close() }
                } catch (_: Exception) {
                    recognizer.close()
                    result.error("recognition_failed", "Certificate text recognition failed.", null)
                }
            }
        }
    }

    companion object {
        const val CHANNEL_NAME = "com.teampara.setflow/credential_ocr"
        private const val MAX_BYTES = 4 * 1024 * 1024
    }
}
