package com.kunnash.kunnash_blood

import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val MAX_IMPORT_BYTES: Long = 20L * 1024L * 1024L
        private val ioExecutor = Executors.newSingleThreadExecutor()
    }

    private val channelName = "com.kunnash.blood/whatsapp"
    private val backupChannelName = "com.kunnash.blood/backup"
    private val reqCreateBackup = 9401
    private val reqOpenBackup = 9402

    private var pendingBackupResult: MethodChannel.Result? = null
    private var pendingBackupSourcePath: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareImageToWhatsApp" -> {
                        val imagePath = call.argument<String>("imagePath")
                        val phone = call.argument<String>("phone") ?: ""
                        val message = call.argument<String>("message") ?: ""
                        if (imagePath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "imagePath is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val mode = shareImage(imagePath, phone, message)
                            result.success(mode)
                        } catch (e: Exception) {
                            result.error("SHARE_FAILED", e.message ?: "Failed to share", null)
                        }
                    }
                    "dialPhone" -> {
                        val phone = call.argument<String>("phone") ?: ""
                        val cleaned = phone.replace(Regex("[^0-9+]"), "")
                        if (cleaned.isEmpty()) {
                            result.error("INVALID_PHONE", "Phone is empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val intent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:$cleaned"))
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("DIAL_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, backupChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareBackupFile" -> {
                        val filePath = call.argument<String>("filePath")
                        val subject = call.argument<String>("subject") ?: "نسخة احتياطية - عمر كناش"
                        val text = call.argument<String>("text") ?: ""
                        if (filePath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "filePath is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            shareBackupFile(filePath, subject, text)
                            result.success("shared")
                        } catch (e: Exception) {
                            result.error("SHARE_FAILED", e.message ?: "Failed to share backup", null)
                        }
                    }
                    "saveBackupFileToDevice" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        val suggestedName = call.argument<String>("suggestedName")
                            ?: "omar_kunnash_backup.json"
                        if (sourcePath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "sourcePath is required", null)
                            return@setMethodCallHandler
                        }
                        if (pendingBackupResult != null) {
                            result.error("BUSY", "Another file operation is already in progress", null)
                            return@setMethodCallHandler
                        }
                        val srcFile = File(sourcePath)
                        if (!srcFile.exists()) {
                            result.error("FILE_NOT_FOUND", "Backup temp file does not exist", null)
                            return@setMethodCallHandler
                        }
                        pendingBackupResult = result
                        pendingBackupSourcePath = sourcePath
                        try {
                            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "application/json"
                                putExtra(Intent.EXTRA_TITLE, suggestedName)
                            }
                            startActivityForResult(intent, reqCreateBackup)
                        } catch (e: Exception) {
                            pendingBackupResult = null
                            pendingBackupSourcePath = null
                            result.error("SAVE_LAUNCH_FAILED", e.message ?: "Failed to open save dialog", null)
                        }
                    }
                    "pickBackupFile" -> {
                        if (pendingBackupResult != null) {
                            result.error("BUSY", "Another file operation is already in progress", null)
                            return@setMethodCallHandler
                        }
                        pendingBackupResult = result
                        try {
                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                            }
                            startActivityForResult(intent, reqOpenBackup)
                        } catch (e: Exception) {
                            pendingBackupResult = null
                            result.error("PICK_LAUNCH_FAILED", e.message ?: "Failed to open file picker", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == reqCreateBackup) {
            val res = pendingBackupResult
            val srcPath = pendingBackupSourcePath
            pendingBackupResult = null
            pendingBackupSourcePath = null
            if (res == null) return

            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null || srcPath.isNullOrBlank()) {
                res.success(null)
                return
            }
            val appCtx = applicationContext
            ioExecutor.execute {
                try {
                    val srcFile = File(srcPath)
                    if (!srcFile.exists()) {
                        runOnUiThread {
                            if (!isFinishing && !isDestroyed) {
                                res.error("FILE_NOT_FOUND", "Backup source file disappeared", null)
                            }
                        }
                        return@execute
                    }
                    val out = appCtx.contentResolver.openOutputStream(uri)
                        ?: throw IllegalStateException("Unable to open destination stream")
                    out.use { output ->
                        srcFile.inputStream().use { input ->
                            input.copyTo(output)
                        }
                    }
                    val displayName = queryDisplayName(appCtx, uri) ?: (uri.lastPathSegment ?: uri.toString())
                    runOnUiThread {
                        if (!isFinishing && !isDestroyed) {
                            res.success(displayName)
                        }
                    }
                } catch (e: Exception) {
                    runOnUiThread {
                        if (!isFinishing && !isDestroyed) {
                            res.error("SAVE_FAILED", e.message ?: "Failed to save backup file", null)
                        }
                    }
                }
            }
            return
        }

        if (requestCode == reqOpenBackup) {
            val res = pendingBackupResult
            pendingBackupResult = null
            if (res == null) return

            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                res.success(null)
                return
            }
            val appCtx = applicationContext
            ioExecutor.execute {
                var destFile: File? = null
                try {
                    val backupsDir = File(appCtx.cacheDir, "shared_backups").apply { mkdirs() }
                    destFile = File(backupsDir, "kunnash_import_${System.currentTimeMillis()}.json")
                    val input = appCtx.contentResolver.openInputStream(uri)
                        ?: throw IllegalStateException("Unable to open selected file")
                    var totalBytes = 0L
                    var tooLarge = false
                    input.use { stream ->
                        destFile.outputStream().use { output ->
                            val buf = ByteArray(8 * 1024)
                            while (true) {
                                val read = stream.read(buf)
                                if (read < 0) break
                                totalBytes += read
                                if (totalBytes > MAX_IMPORT_BYTES) {
                                    tooLarge = true
                                    break
                                }
                                output.write(buf, 0, read)
                            }
                        }
                    }
                    if (tooLarge) {
                        destFile.delete()
                        runOnUiThread {
                            if (!isFinishing && !isDestroyed) {
                                res.error("FILE_TOO_LARGE", "Backup file exceeds 20 MiB limit", null)
                            }
                        }
                        return@execute
                    }
                    val path = destFile.absolutePath
                    runOnUiThread {
                        if (!isFinishing && !isDestroyed) {
                            res.success(path)
                        }
                    }
                } catch (e: Exception) {
                    destFile?.delete()
                    runOnUiThread {
                        if (!isFinishing && !isDestroyed) {
                            res.error("PICK_FAILED", e.message ?: "Failed to read selected file", null)
                        }
                    }
                }
            }
            return
        }

        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun shareBackupFile(filePath: String, subject: String, text: String) {
        val allowedRoot = File(cacheDir, "shared_backups").canonicalPath + File.separator
        val file = File(filePath)
        if (!file.canonicalPath.startsWith(allowedRoot)) {
            throw SecurityException("Backup file must reside inside shared_backups")
        }
        if (!file.exists()) {
            throw IllegalArgumentException("Backup file does not exist")
        }
        val uri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            file
        )
        val sendIntent = Intent(Intent.ACTION_SEND).apply {
            type = "application/json"
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(Intent.EXTRA_SUBJECT, subject)
            if (text.isNotEmpty()) {
                putExtra(Intent.EXTRA_TEXT, text)
            }
            clipData = ClipData.newRawUri(file.name, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = Intent.createChooser(sendIntent, "مشاركة النسخة الاحتياطية (واتساب / تيليجرام)")
        chooser.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        startActivity(chooser)
    }

    private fun queryDisplayName(context: Context, uri: Uri): String? {
        return try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun shareImage(imagePath: String, phone: String, message: String): String {
        val allowedRoot = File(cacheDir, "shared_receipts").canonicalPath + File.separator
        val file = File(imagePath)
        if (!file.canonicalPath.startsWith(allowedRoot)) {
            throw SecurityException("Receipt image must reside inside shared_receipts")
        }
        if (!file.exists()) {
            throw IllegalArgumentException("Receipt image file does not exist")
        }

        val uri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            file
        )

        val whatsappPkg = findInstalledPackage(listOf("com.whatsapp", "com.whatsapp.w4b"))
        val digits = phone.replace(Regex("[^0-9]"), "")

        if (whatsappPkg != null) {
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "image/png"
                setPackage(whatsappPkg)
                putExtra(Intent.EXTRA_STREAM, uri)
                if (message.isNotEmpty()) {
                    putExtra(Intent.EXTRA_TEXT, message)
                }
                if (digits.length >= 8) {
                    putExtra("jid", "$digits@s.whatsapp.net")
                }
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            try {
                startActivity(intent)
                return whatsappPkg
            } catch (_: Exception) {
                // Fall back to system chooser if direct WhatsApp launch fails.
            }
        }

        val fallback = Intent(Intent.ACTION_SEND).apply {
            type = "image/png"
            putExtra(Intent.EXTRA_STREAM, uri)
            if (message.isNotEmpty()) {
                putExtra(Intent.EXTRA_TEXT, message)
            }
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = Intent.createChooser(fallback, "إرسال ملخص الحساب")
        chooser.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        startActivity(chooser)
        return "chooser"
    }

    private fun findInstalledPackage(candidates: List<String>): String? {
        for (pkg in candidates) {
            try {
                packageManager.getPackageInfo(pkg, PackageManager.GET_ACTIVITIES)
                return pkg
            } catch (_: PackageManager.NameNotFoundException) {
                // Try next package candidate.
            }
        }
        return null
    }
}
