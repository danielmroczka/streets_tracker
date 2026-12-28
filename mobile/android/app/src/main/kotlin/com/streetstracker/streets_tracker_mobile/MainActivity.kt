package com.streetstracker.streets_tracker_mobile

import android.app.DownloadManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Environment
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.streetstracker/launcher")
            .setMethodCallHandler { call, result ->
                if (call.method == "openUrl") {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.error("INVALID_URL", "URL is missing", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val uri = Uri.parse(url)
                        val lowerPath = uri.lastPathSegment?.lowercase().orEmpty()
                        if (lowerPath.endsWith(".apk") || lowerPath.endsWith(".gpx")) {
                            val fileName = uri.lastPathSegment ?: "download"
                            val req = DownloadManager.Request(uri)
                                .setTitle(fileName)
                                .setDescription("Downloading $fileName...")
                                .setNotificationVisibility(
                                    DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED
                                )
                                .setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, fileName)
                            if (lowerPath.endsWith(".apk")) {
                                req.setMimeType("application/vnd.android.package-archive")
                            }
                            val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
                            dm.enqueue(req)
                            result.success(true)
                        } else {
                            val intent = Intent(Intent.ACTION_VIEW, uri).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        }
                    } catch (e: Exception) {
                        result.error("OPEN_FAILED", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }

        val prefs = getSharedPreferences("streets_tracker_prefs", Context.MODE_PRIVATE)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.streetstracker/prefs")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAll" -> {
                        val map = HashMap<String, String>()
                        for ((k, v) in prefs.all) {
                            if (v is String) {
                                map[k] = v
                            }
                        }
                        result.success(map)
                    }
                    "set" -> {
                        val key = call.argument<String>("key")
                        val value = call.argument<String>("value")
                        if (key.isNullOrEmpty() || value == null) {
                            result.error("INVALID_ARG", "Key or value is missing", null)
                        } else {
                            prefs.edit().putString(key, value).apply()
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
