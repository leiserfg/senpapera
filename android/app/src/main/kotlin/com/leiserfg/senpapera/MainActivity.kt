package com.leiserfg.senpapera

import android.net.Uri
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val imageCopyExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.leiserfg.senpapera/scanned_images",
        ).setMethodCallHandler { call, result ->
            if (call.method != "copyScannedImages") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val uris = call.argument<List<String>>("uris")
            val destinationPath = call.argument<String>("destinationDirectory")
            if (uris.isNullOrEmpty() || destinationPath.isNullOrBlank()) {
                result.error("invalid_arguments", "Image URIs and destination are required.", null)
                return@setMethodCallHandler
            }

            imageCopyExecutor.execute {
                try {
                    val destination = File(destinationPath).canonicalFile
                    // path_provider stores app documents under applicationInfo.dataDir/app_flutter,
                    // which is a sibling of filesDir on Android rather than a child of it.
                    val privateRoot = File(applicationInfo.dataDir).canonicalFile
                    if (!destination.path.startsWith(privateRoot.path + File.separator)) {
                        throw SecurityException("Scanned pages must be copied into app-private storage.")
                    }
                    if (!destination.exists() && !destination.mkdirs()) {
                        throw IllegalStateException("Could not create the originals directory.")
                    }

                    val copiedPaths = uris.mapIndexed { index, value ->
                        val outputFile = File(destination, "page-${(index + 1).toString().padStart(4, '0')}.jpg")
                        val input = contentResolver.openInputStream(Uri.parse(value))
                            ?: throw IllegalStateException("Could not read scanned page ${index + 1}.")
                        input.use { source -> outputFile.outputStream().use(source::copyTo) }
                        outputFile.absolutePath
                    }
                    runOnUiThread { result.success(copiedPaths) }
                } catch (error: Exception) {
                    Log.e("SenpaperaStorage", "Failed to copy scanned page images", error)
                    runOnUiThread {
                        result.error("image_copy_failed", error.message, null)
                    }
                }
            }
        }
    }

    override fun onDestroy() {
        imageCopyExecutor.shutdown()
        super.onDestroy()
    }
}
