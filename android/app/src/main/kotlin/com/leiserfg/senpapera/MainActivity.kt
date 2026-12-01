package com.leiserfg.senpapera

import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private var folderPickerResult: MethodChannel.Result? = null

    // Keep these existing preferences so installs can retain their previously granted SAF tree.
    private val storagePreferences by lazy {
        getSharedPreferences("senpapera_public_backup", MODE_PRIVATE)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.leiserfg.senpapera/document_store",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStorageStatus" -> result.success(
                    mapOf("configured" to hasPersistedStorageAccess()),
                )
                "chooseStorageFolder" -> launchFolderPicker(result)
                "storeScannedPages" -> storeScannedPages(call, result)
                "storeCapturedPages" -> storeCapturedPages(call, result)
                "readStoredFile" -> readStoredFile(call, result)
                "isInCurrentFolder" -> {
                    val uri = call.argument<String>("uri")
                    result.success(uri != null && isInCurrentFolder(uri))
                }
                "storeEditedPage" -> storeEditedPage(call, result)
                "copyLegacyFile" -> copyLegacyFile(call, result)
                "deleteStoredFile" -> deleteStoredFile(call, result)
                "deleteStoredDocument" -> deleteStoredDocument(call, result)
                "writeDocumentManifest" -> writeDocumentManifest(call, result)
                "writeGeneratedPdf" -> writeGeneratedPdf(call, result)
                "writeRemotePdf" -> writeRemotePdf(call, result)
                "openPdf" -> openPdf(call, result)
                "sharePdf" -> sharePdf(call, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun launchFolderPicker(result: MethodChannel.Result) {
        if (folderPickerResult != null) {
            result.error("picker_busy", "The folder picker is already open.", null)
            return
        }
        folderPickerResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
        }
        try {
            startActivityForResult(intent, STORAGE_FOLDER_REQUEST_CODE)
        } catch (error: Exception) {
            folderPickerResult = null
            result.error("picker_unavailable", error.message, null)
        }
    }

    @Deprecated("The Flutter activity and scanner plugin still use activity-result dispatch")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != STORAGE_FOLDER_REQUEST_CODE) return

        val result = folderPickerResult ?: return
        folderPickerResult = null
        Log.i("SenpaperaStorage", "Folder picker returned resultCode=$resultCode, uri=${data?.data}")
        if (resultCode != RESULT_OK || data?.data == null) {
            result.success(null)
            return
        }

        val treeUri = data.data!!
        val grantFlags = data.flags and
            (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        try {
            contentResolver.takePersistableUriPermission(treeUri, grantFlags)
        } catch (error: Exception) {
            Log.e("SenpaperaStorage", "Could not persist SAF folder permission", error)
            result.error("persist_permission_failed", error.message, null)
            return
        }

        ioExecutor.execute {
            try {
                val treeDocumentId = DocumentsContract.getTreeDocumentId(treeUri)
                val treeRoot = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocumentId)
                // A tree URI itself is not a document URI; query the document URI for its display name.
                val selectedName = queryDisplayName(treeRoot)
                val appFolder = if (selectedName.equals(APP_FOLDER_NAME, ignoreCase = true)) {
                    treeRoot
                } else {
                    findOrCreateDirectory(treeUri, treeRoot, APP_FOLDER_NAME)
                }
                storagePreferences.edit()
                    .putString(PREF_TREE_URI, treeUri.toString())
                    .putString(PREF_FOLDER_DOCUMENT_ID, DocumentsContract.getDocumentId(appFolder))
                    .apply()
                runOnUiThread { result.success("Documents/Senpapera") }
            } catch (error: Exception) {
                Log.e("SenpaperaStorage", "Could not prepare external document folder", error)
                runOnUiThread {
                    result.error("storage_folder_failed", error.message, null)
                }
            }
        }
    }

    private fun storeCapturedPages(call: MethodCall, result: MethodChannel.Result) {
        val documentId = call.argument<String>("documentId")
        val pages = call.argument<List<Map<String, Any>>>("pages")
        if (!isSafeName(documentId) || pages.isNullOrEmpty()) {
            result.error("invalid_arguments", "Document id and captured pages are required.", null)
            return
        }
        ioExecutor.execute {
            try {
                val storage = getStorageTree()
                val documentFolder = getDocumentFolder(storage, documentId!!)
                val originalsFolder = findOrCreateDirectory(
                    storage.treeUri,
                    documentFolder,
                    "originals",
                )
                val storedPages = pages.map { page ->
                    val pageId = page["pageId"] as? String
                    val bytes = page["bytes"] as? ByteArray
                    if (!isSafeName(pageId) || bytes == null) {
                        throw IllegalArgumentException("A captured page has invalid metadata.")
                    }
                    val destination = writeTreeDocument(
                        storage.treeUri,
                        originalsFolder,
                        "$pageId.jpg",
                        "image/jpeg",
                    ) { output -> ByteArrayInputStream(bytes).use { it.copyTo(output) } }
                    mapOf("pageId" to pageId!!, "uri" to destination.toString())
                }
                runOnUiThread { result.success(storedPages) }
            } catch (error: Exception) {
                Log.e("SenpaperaStorage", "Could not store camera pages in Documents", error)
                runOnUiThread { result.error("camera_storage_failed", error.message, null) }
            }
        }
    }

    private fun storeScannedPages(call: MethodCall, result: MethodChannel.Result) {
        val documentId = call.argument<String>("documentId")
        val pages = call.argument<List<Map<String, String>>>("pages")
        if (!isSafeName(documentId) || pages.isNullOrEmpty()) {
            result.error("invalid_arguments", "Document id and scanned pages are required.", null)
            return
        }
        ioExecutor.execute {
            try {
                val storage = getStorageTree()
                val documentFolder = getDocumentFolder(storage, documentId!!)
                val originalsFolder = findOrCreateDirectory(storage.treeUri, documentFolder, "originals")
                val storedPages = pages.map { page ->
                    val pageId = page["pageId"]
                    val sourceUri = page["sourceUri"]
                    if (!isSafeName(pageId) || sourceUri.isNullOrBlank()) {
                        throw IllegalArgumentException("A scanned page has invalid metadata.")
                    }
                    val destination = writeTreeDocument(
                        storage.treeUri,
                        originalsFolder,
                        "$pageId.jpg",
                        "image/jpeg",
                    ) { output ->
                        val input = contentResolver.openInputStream(Uri.parse(sourceUri))
                            ?: throw IllegalStateException("Could not read scanned page.")
                        input.use { it.copyTo(output) }
                    }
                    mapOf("pageId" to pageId!!, "uri" to destination.toString())
                }
                runOnUiThread { result.success(storedPages) }
            } catch (error: Exception) {
                Log.e("SenpaperaStorage", "Could not store scanned pages in Documents", error)
                runOnUiThread { result.error("scan_storage_failed", error.message, null) }
            }
        }
    }

    private fun readStoredFile(call: MethodCall, result: MethodChannel.Result) {
        val uriOrPath = call.argument<String>("uriOrPath")
        if (uriOrPath.isNullOrBlank()) {
            result.error("invalid_arguments", "A stored file URI is required.", null)
            return
        }
        ioExecutor.execute {
            try {
                val bytes = openStoredInput(uriOrPath).use(InputStream::readBytes)
                runOnUiThread { result.success(bytes) }
            } catch (error: Exception) {
                Log.e("SenpaperaStorage", "Could not read stored document file", error)
                runOnUiThread { result.error("stored_file_read_failed", error.message, null) }
            }
        }
    }

    private fun storeEditedPage(call: MethodCall, result: MethodChannel.Result) {
        val documentId = call.argument<String>("documentId")
        val pageId = call.argument<String>("pageId")
        val bytes = call.argument<ByteArray>("bytes")
        if (!isSafeName(documentId) || !isSafeName(pageId) || bytes == null) {
            result.error("invalid_arguments", "Edited page data is incomplete.", null)
            return
        }
        ioExecutor.execute {
            try {
                val storage = getStorageTree()
                val documentFolder = getDocumentFolder(storage, documentId!!)
                val editsFolder = findOrCreateDirectory(storage.treeUri, documentFolder, "edits")
                val stored = writeTreeDocument(
                    storage.treeUri,
                    editsFolder,
                    "$pageId.png",
                    "image/png",
                ) { output -> ByteArrayInputStream(bytes).use { it.copyTo(output) } }
                runOnUiThread { result.success(stored.toString()) }
            } catch (error: Exception) {
                Log.e("SenpaperaStorage", "Could not store edited page", error)
                runOnUiThread { result.error("edited_page_store_failed", error.message, null) }
            }
        }
    }

    private fun copyLegacyFile(call: MethodCall, result: MethodChannel.Result) {
        val documentId = call.argument<String>("documentId")
        val pageId = call.argument<String>("pageId")
        val sourcePath = call.argument<String>("sourcePath")
        val edited = call.argument<Boolean>("edited") ?: false
        if (!isSafeName(documentId) || !isSafeName(pageId) || sourcePath.isNullOrBlank()) {
            result.error("invalid_arguments", "Legacy page data is incomplete.", null)
            return
        }
        ioExecutor.execute {
            try {
                val storage = getStorageTree()
                val documentFolder = getDocumentFolder(storage, documentId!!)
                val folderName = if (edited) "edits" else "originals"
                val folder = findOrCreateDirectory(storage.treeUri, documentFolder, folderName)
                val name = if (edited) "$pageId.png" else "$pageId.jpg"
                val mime = if (edited) "image/png" else "image/jpeg"
                val stored = writeTreeDocument(storage.treeUri, folder, name, mime) { output ->
                    openStoredInput(sourcePath).use { it.copyTo(output) }
                }
                runOnUiThread { result.success(stored.toString()) }
            } catch (error: Exception) {
                Log.e("SenpaperaStorage", "Could not migrate private page file", error)
                runOnUiThread { result.error("legacy_migration_failed", error.message, null) }
            }
        }
    }

    private fun deleteStoredFile(call: MethodCall, result: MethodChannel.Result) {
        val uriOrPath = call.argument<String>("uriOrPath")
        if (uriOrPath.isNullOrBlank()) {
            result.error("invalid_arguments", "A file URI is required.", null)
            return
        }
        ioExecutor.execute {
            try {
                deleteStoredFile(uriOrPath)
                runOnUiThread { result.success(null) }
            } catch (error: Exception) {
                Log.e("SenpaperaStorage", "Could not delete stored page file", error)
                runOnUiThread { result.error("stored_file_delete_failed", error.message, null) }
            }
        }
    }

    private fun deleteStoredDocument(call: MethodCall, result: MethodChannel.Result) {
        val documentId = call.argument<String>("documentId")
        if (!isSafeName(documentId)) {
            result.error("invalid_arguments", "A valid document id is required.", null)
            return
        }
        ioExecutor.execute {
            try {
                val storage = getStorageTree()
                findChild(storage.treeUri, storage.folderUri, documentId!!)?.let {
                    DocumentsContract.deleteDocument(contentResolver, it)
                }
                runOnUiThread { result.success(null) }
            } catch (error: Exception) {
                Log.e("SenpaperaStorage", "Could not remove incomplete document folder", error)
                runOnUiThread { result.error("document_folder_delete_failed", error.message, null) }
            }
        }
    }

    private fun writeDocumentManifest(call: MethodCall, result: MethodChannel.Result) {
        val documentId = call.argument<String>("documentId")
        val manifest = call.argument<String>("manifestJson")
        if (!isSafeName(documentId) || manifest == null) {
            result.error("invalid_arguments", "Manifest data is incomplete.", null)
            return
        }
        ioExecutor.execute {
            try {
                val storage = getStorageTree()
                val documentFolder = getDocumentFolder(storage, documentId!!)
                writeTreeDocument(
                    storage.treeUri,
                    documentFolder,
                    "manifest.json",
                    "application/json",
                ) { output ->
                    ByteArrayInputStream(manifest.toByteArray(Charsets.UTF_8)).use { it.copyTo(output) }
                }
                runOnUiThread { result.success(null) }
            } catch (error: Exception) {
                Log.e("SenpaperaStorage", "Could not update document manifest", error)
                runOnUiThread { result.error("manifest_write_failed", error.message, null) }
            }
        }
    }

    private fun writeGeneratedPdf(call: MethodCall, result: MethodChannel.Result) {
        val documentId = call.argument<String>("documentId")
        val bytes = call.argument<ByteArray>("bytes")
        if (!isSafeName(documentId) || bytes == null) {
            result.error("invalid_arguments", "PDF data is incomplete.", null)
            return
        }
        ioExecutor.execute {
            try {
                val storage = getStorageTree()
                val documentFolder = getDocumentFolder(storage, documentId!!)
                val uri = writeTreeDocument(
                    storage.treeUri,
                    documentFolder,
                    "document.pdf",
                    "application/pdf",
                ) { output -> ByteArrayInputStream(bytes).use { it.copyTo(output) } }
                runOnUiThread { result.success(uri.toString()) }
            } catch (error: Exception) {
                Log.e("SenpaperaStorage", "Could not save generated PDF", error)
                runOnUiThread { result.error("pdf_store_failed", error.message, null) }
            }
        }
    }

    private fun writeRemotePdf(call: MethodCall, result: MethodChannel.Result) {
        val remoteDocumentId = call.argument<Int>("remoteDocumentId")
        val bytes = call.argument<ByteArray>("bytes")
        val folderName = remoteDocumentId?.let { "remote-$it" }
        if (remoteDocumentId == null || remoteDocumentId <= 0 || bytes == null || !isSafeName(folderName)) {
            result.error("invalid_arguments", "Remote PDF data is incomplete.", null)
            return
        }
        ioExecutor.execute {
            try {
                val storage = getStorageTree()
                val documentFolder = getDocumentFolder(storage, folderName!!)
                val uri = writeTreeDocument(
                    storage.treeUri,
                    documentFolder,
                    "document.pdf",
                    "application/pdf",
                ) { output -> ByteArrayInputStream(bytes).use { it.copyTo(output) } }
                runOnUiThread { result.success(uri.toString()) }
            } catch (error: Exception) {
                Log.e("SenpaperaStorage", "Could not cache opened remote PDF", error)
                runOnUiThread { result.error("remote_pdf_store_failed", error.message, null) }
            }
        }
    }

    private fun openPdf(call: MethodCall, result: MethodChannel.Result) {
        val uriValue = call.argument<String>("uri")
        if (uriValue.isNullOrBlank()) {
            result.error("invalid_arguments", "PDF URI is required.", null)
            return
        }
        try {
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(Uri.parse(uriValue), "application/pdf")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(intent, "Open PDF"))
            result.success(null)
        } catch (error: Exception) {
            result.error("pdf_open_failed", error.message, null)
        }
    }

    private fun sharePdf(call: MethodCall, result: MethodChannel.Result) {
        val uriValue = call.argument<String>("uri")
        if (uriValue.isNullOrBlank()) {
            result.error("invalid_arguments", "PDF URI is required.", null)
            return
        }
        try {
            val uri = Uri.parse(uriValue)
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "application/pdf"
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newUri(contentResolver, "Senpapera PDF", uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(intent, "Share PDF"))
            result.success(null)
        } catch (error: Exception) {
            result.error("pdf_share_failed", error.message, null)
        }
    }

    private fun getStorageTree(): StorageTree {
        if (!hasPersistedStorageAccess()) {
            throw SecurityException("Choose the Documents folder to continue.")
        }
        val treeUri = Uri.parse(storagePreferences.getString(PREF_TREE_URI, null)!!)
        val folderId = storagePreferences.getString(PREF_FOLDER_DOCUMENT_ID, null)!!
        return StorageTree(
            treeUri = treeUri,
            folderUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, folderId),
        )
    }

    private fun isInCurrentFolder(uriValue: String): Boolean {
        if (!uriValue.startsWith("content://")) return false
        return try {
            val uri = Uri.parse(uriValue)
            val storage = getStorageTree()
            val uriTreeId = DocumentsContract.getTreeDocumentId(uri)
            val currentTreeId = DocumentsContract.getTreeDocumentId(storage.treeUri)
            if (uri.authority != storage.treeUri.authority || uriTreeId != currentTreeId) {
                return false
            }
            val documentId = DocumentsContract.getDocumentId(uri)
            val folderId = DocumentsContract.getDocumentId(storage.folderUri)
            documentId == folderId || documentId.startsWith("$folderId/")
        } catch (_: Exception) {
            false
        }
    }

    private fun hasPersistedStorageAccess(): Boolean {
        val treeUri = storagePreferences.getString(PREF_TREE_URI, null)?.let(Uri::parse) ?: return false
        if (storagePreferences.getString(PREF_FOLDER_DOCUMENT_ID, null) == null) return false
        return contentResolver.persistedUriPermissions.any { permission ->
            permission.uri == treeUri && permission.isReadPermission && permission.isWritePermission
        }
    }

    private fun getDocumentFolder(storage: StorageTree, documentId: String): Uri =
        findOrCreateDirectory(storage.treeUri, storage.folderUri, documentId)

    private fun findOrCreateDirectory(treeUri: Uri, parent: Uri, name: String): Uri {
        findChild(treeUri, parent, name)?.let { existing ->
            if (queryMimeType(existing) == DocumentsContract.Document.MIME_TYPE_DIR) return existing
            throw IllegalStateException("An item named $name exists but is not a folder.")
        }
        return DocumentsContract.createDocument(
            contentResolver,
            parent,
            DocumentsContract.Document.MIME_TYPE_DIR,
            name,
        ) ?: throw IllegalStateException("Could not create folder $name.")
    }

    private fun findChild(treeUri: Uri, parent: Uri, name: String): Uri? {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri,
            DocumentsContract.getDocumentId(parent),
        )
        return contentResolver.query(
            childrenUri,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            ),
            null,
            null,
            null,
        )?.use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            while (cursor.moveToNext()) {
                if (cursor.getString(nameColumn) == name) {
                    return@use DocumentsContract.buildDocumentUriUsingTree(
                        treeUri,
                        cursor.getString(idColumn),
                    )
                }
            }
            null
        }
    }

    private fun queryDisplayName(uri: Uri): String? = contentResolver.query(
        uri,
        arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
        null,
        null,
        null,
    )?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }

    private fun queryMimeType(uri: Uri): String? = contentResolver.query(
        uri,
        arrayOf(DocumentsContract.Document.COLUMN_MIME_TYPE),
        null,
        null,
        null,
    )?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }

    private fun writeTreeDocument(
        treeUri: Uri,
        parent: Uri,
        name: String,
        mimeType: String,
        writeContent: (OutputStream) -> Unit,
    ): Uri {
        val destination = findChild(treeUri, parent, name)
            ?: DocumentsContract.createDocument(contentResolver, parent, mimeType, name)
            ?: throw IllegalStateException("Could not create $name.")
        val output = contentResolver.openOutputStream(destination, "wt")
            ?: throw IllegalStateException("Could not open $name for writing.")
        output.use(writeContent)
        return destination
    }

    private fun openStoredInput(uriOrPath: String): InputStream {
        if (uriOrPath.startsWith("content://")) {
            return contentResolver.openInputStream(Uri.parse(uriOrPath))
                ?: throw IllegalStateException("Could not open stored content URI.")
        }
        return FileInputStream(requireAppPrivateFile(uriOrPath))
    }

    private fun deleteStoredFile(uriOrPath: String) {
        if (uriOrPath.startsWith("content://")) {
            val uri = Uri.parse(uriOrPath)
            if (!DocumentsContract.deleteDocument(contentResolver, uri)) {
                throw IllegalStateException("The document provider refused to delete the file.")
            }
        } else {
            val file = requireAppPrivateFile(uriOrPath)
            if (file.exists() && !file.delete()) {
                throw IllegalStateException("Could not delete the private page file.")
            }
        }
    }

    private fun requireAppPrivateFile(path: String): File {
        val file = File(path).canonicalFile
        val privateRoot = File(applicationInfo.dataDir).canonicalFile
        if (!file.path.startsWith(privateRoot.path + File.separator)) {
            throw SecurityException("Legacy source must be inside app-private storage.")
        }
        return file
    }

    private fun isSafeName(value: String?): Boolean =
        !value.isNullOrBlank() && value.matches(Regex("[A-Za-z0-9_-]+"))

    override fun onDestroy() {
        ioExecutor.shutdown()
        super.onDestroy()
    }

    private data class StorageTree(val treeUri: Uri, val folderUri: Uri)

    companion object {
        private const val STORAGE_FOLDER_REQUEST_CODE = 7194
        private const val APP_FOLDER_NAME = "Senpapera"
        private const val PREF_TREE_URI = "tree_uri"
        private const val PREF_FOLDER_DOCUMENT_ID = "folder_document_id"
    }
}
