package com.byarchitect.linkstow

import android.content.Intent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var downloads: DownloadStorage

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        downloads = DownloadStorage(this, messenger)
        MethodChannel(messenger, "com.byarchitect.linkstow/playback").setMethodCallHandler { call, result ->
            if (call.method != "keepScreenOn") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
            if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
            result.success(null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (::downloads.isInitialized && downloads.onResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }
}
