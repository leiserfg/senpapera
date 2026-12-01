package fr.ideeri.doc_scan

import android.app.Activity
import android.content.Intent
import android.content.IntentSender
import android.util.Log
import androidx.annotation.NonNull
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.PluginRegistry.ActivityResultListener

class DocScanPlugin : FlutterPlugin, MethodCallHandler, ActivityAware, ActivityResultListener {
    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var pendingResult: MethodChannel.Result? = null

    // Android activity-result request codes must fit within 16 bits.
    private val requestCode = 1001
    private val tag = "DocScanPlugin"

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "doc_scan")
        channel?.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        finishWithError("Scanner plugin detached before the scan completed.")
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        activity = binding.activity
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
        activity = null
        finishWithError("Scanner activity closed before the scan completed.")
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "scanDocument") {
            result.notImplemented()
            return
        }
        if (pendingResult != null) {
            Log.w(tag, "Rejected duplicate scan request while one is already pending")
            result.error("SCAN_IN_PROGRESS", "Another scan is already running.", null)
            return
        }
        val currentActivity = activity
        if (currentActivity == null) {
            result.error("NO_ACTIVITY", "Document scanner requires a foreground activity.", null)
            return
        }

        pendingResult = result
        val format = call.argument<String>("format") ?: "jpeg"
        startDocumentScan(currentActivity, format)
    }

    private fun startDocumentScan(currentActivity: Activity, format: String) {
        val resultFormat = if (format == "pdf") {
            GmsDocumentScannerOptions.RESULT_FORMAT_PDF
        } else {
            GmsDocumentScannerOptions.RESULT_FORMAT_JPEG
        }
        val options = GmsDocumentScannerOptions.Builder()
            .setGalleryImportAllowed(true)
            .setResultFormats(resultFormat)
            .build()

        Log.i(tag, "Requesting Google document-scanner intent for format=$format")
        GmsDocumentScanning.getClient(options)
            .getStartScanIntent(currentActivity)
            .addOnSuccessListener { intentSender ->
                try {
                    currentActivity.startIntentSenderForResult(
                        intentSender,
                        requestCode,
                        null,
                        0,
                        0,
                        0,
                        null,
                    )
                    Log.i(tag, "Launched scanner activity with requestCode=$requestCode")
                } catch (error: Exception) {
                    Log.e(tag, "Could not launch document scanner", error)
                    finishWithError("Unable to launch document scanner.", error)
                }
            }
            .addOnFailureListener { error ->
                Log.e(tag, "Google Play Services could not prepare the scanner", error)
                finishWithError("Unable to start document scanner.", error)
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != this.requestCode) return false
        Log.i(tag, "Received scanner activity result code=$resultCode")

        if (resultCode == Activity.RESULT_CANCELED) {
            finishWithSuccess(null)
            return true
        }
        if (resultCode != Activity.RESULT_OK) {
            finishWithError("Scanner returned activity result $resultCode.")
            return true
        }

        val scanResult = GmsDocumentScanningResult.fromActivityResultIntent(data)
        val pages = scanResult?.pages.orEmpty()
        val pageUris = pages.map { page -> page.imageUri.toString() }
        if (pageUris.isNotEmpty()) {
            finishWithSuccess(pageUris)
        } else {
            val pdfUri = scanResult?.pdf?.uri
            if (pdfUri != null) {
                finishWithSuccess(listOf(pdfUri.toString()))
            } else {
                finishWithError("Scanner returned no image or PDF pages.")
            }
        }
        return true
    }

    private fun finishWithSuccess(value: Any?) {
        val result = pendingResult ?: return
        pendingResult = null
        result.success(value)
    }

    private fun finishWithError(message: String, error: Throwable? = null) {
        val result = pendingResult ?: return
        pendingResult = null
        result.error("SCAN_FAILED", message, error?.localizedMessage)
    }
}
