package com.byarchitect.linkstow

import android.content.Intent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi

class MainActivity : FlutterActivity() {
    private lateinit var downloads: DownloadStorage
    private lateinit var links: AppLinks

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        downloads = DownloadStorage(this, messenger)
        links = AppLinks(this, messenger)
        links.receive(intent)
        MethodChannel(messenger, "com.byarchitect.linkstow/scroll").setMethodCallHandler { call, result ->
            if (call.method != "edges") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            // Keep JavaScript disabled in articles supplied by the server.
            val id = (call.arguments as Number).toLong()
            @Suppress("DEPRECATION")
            val view = WebViewFlutterAndroidExternalApi.getWebView(flutterEngine, id)
            if (view == null || view.height == 0) {
                result.success(0)
            } else {
                val top = if (view.canScrollVertically(-1)) 0 else 1
                val bottom = if (view.canScrollVertically(1)) 0 else 2
                result.success(top or bottom)
            }
        }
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

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        links.receive(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (::downloads.isInitialized && downloads.onResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }
}
