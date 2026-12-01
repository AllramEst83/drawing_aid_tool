package com.codedbykay.drawing_aid_tool

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import android.provider.OpenableColumns
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var shareChannel: MethodChannel? = null

    // Paths of shared images copied into the app cache, waiting for Dart.
    private val pendingShares = mutableListOf<String>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Android filters multicast packets unless a lock is held; mDNS TV discovery needs them.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "drawing_aid_tool/multicast")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> {
                        if (multicastLock == null) {
                            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                            multicastLock = wifi.createMulticastLock("drawing_aid_tool_discovery").apply {
                                setReferenceCounted(false)
                            }
                        }
                        multicastLock?.takeIf { !it.isHeld }?.acquire()
                        result.success(null)
                    }
                    "release" -> {
                        multicastLock?.takeIf { it.isHeld }?.release()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // Share-to-app: images shared from other apps are copied to the cache and
        // handed to Dart as file paths; Dart asks for them with `takePending`.
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "drawing_aid_tool/share")
        shareChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "takePending" -> {
                    val out = synchronized(pendingShares) {
                        val copy = pendingShares.toList()
                        pendingShares.clear()
                        copy
                    }
                    result.success(out)
                }
                else -> result.notImplemented()
            }
        }

        // The TV app installs its own LAN OTA update from the app cache directory.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "drawing_aid_tool/installer")
            .setMethodCallHandler { call, result ->
                if (call.method != "install") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    val path = call.argument<String>("path")
                    val file = path?.let { File(it) }
                    if (file == null || !file.canonicalPath.startsWith(cacheDir.canonicalPath + File.separator) || !file.exists()) {
                        result.error("bad_path", "The update file is not in the app's cache", null)
                        return@setMethodCallHandler
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                        try {
                            startActivity(
                                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                        } catch (_: Exception) {
                            // No Settings screen on this device: Dart still shows the help text.
                        }
                        result.success("needs_permission")
                        return@setMethodCallHandler
                    }
                    val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                    val intent = Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(intent)
                    result.success("started")
                } catch (e: Exception) {
                    result.error("install_failed", e.message ?: "Could not start the installer", null)
                }
            }
        handleShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent)
    }

    private fun handleShareIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return
        if (intent.type?.startsWith("image/") != true) return

        val uris = ArrayList<Uri>()
        if (action == Intent.ACTION_SEND) {
            @Suppress("DEPRECATION")
            (intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))?.let { uris.add(it) }
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let { uris.addAll(it) }
        }
        if (uris.isEmpty()) {
            // Some apps only fill ClipData.
            val clip = intent.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uris.add(it) }
            }
        }
        // Consume the intent so a rotation or resume does not share again.
        intent.action = null
        if (uris.isEmpty()) return

        Thread {
            val dir = File(cacheDir, "share").apply { mkdirs() }
            for (uri in uris) {
                try {
                    // One folder per copy keeps the original file name without clashes.
                    val folder = File(dir, UUID.randomUUID().toString()).apply { mkdirs() }
                    val target = File(folder, displayName(uri))
                    contentResolver.openInputStream(uri)?.use { input ->
                        target.outputStream().use { input.copyTo(it) }
                    } ?: continue
                    synchronized(pendingShares) { pendingShares.add(target.absolutePath) }
                } catch (_: Exception) {
                    // Skip unreadable URIs.
                }
            }
            Handler(Looper.getMainLooper()).post {
                if (!isDestroyed) shareChannel?.invokeMethod("shared", null)
            }
        }.start()
    }

    private fun displayName(uri: Uri): String {
        var name: String? = null
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) name = c.getString(0)
            }
        } catch (_: Exception) {
        }
        val clean = (name ?: uri.lastPathSegment ?: "image")
            .replace(Regex("[\\/:*?\"<>|\\p{Cntrl}]"), "_")
            .trim()
        return if (clean.isEmpty()) "image" else clean
    }

    override fun onDestroy() {
        multicastLock?.takeIf { it.isHeld }?.release()
        super.onDestroy()
    }
}
