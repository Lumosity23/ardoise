package com.adilhanney.saber

import android.os.Bundle
import android.view.KeyEvent
import androidx.core.content.pm.PackageInfoCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import android.webkit.CookieManager
import com.adilhanney.saber.atlas.Backstage
import com.adilhanney.saber.atlas.ClaudePlace
import com.adilhanney.saber.atlas.PenSignals
import com.adilhanney.saber.atlas.QrScan
import android.content.Intent
import android.net.ConnectivityManager
import android.content.Intent.FLAG_ACTIVITY_NEW_TASK

class MainActivity: FlutterActivity() {
    private var backstage: Backstage? = null
    private val pen by lazy { PenSignals(this) }
    private val scan by lazy { QrScan(this) }

    override fun onDestroy() {
        backstage?.close()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Atlas: the buttons and gestures of the pen
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, PenSignals.CHANNEL).setStreamHandler(pen)
        // Atlas: what authorises this device is kept by the web view, see ArdoiseHall
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ardoise/web")
            .setMethodCallHandler { call, result ->
                if (call.method != "cookie") return@setMethodCallHandler result.notImplemented()
                val cookies = CookieManager.getInstance()
                cookies.flush()
                result.success(cookies.getCookie(call.argument<String>("url")!!))
            }
        // Atlas: where the teacher rehearses
        backstage = Backstage(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, Backstage.CHANNEL)
            .setMethodCallHandler(backstage)
        // Atlas: the QR code of an atelier, read by the camera
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, QrScan.CHANNEL)
            .setMethodCallHandler(scan)
        // Atlas: for the Claude Code of this device, see ClaudeHere
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ClaudePlace.CHANNEL)
            .setMethodCallHandler(ClaudePlace(applicationContext))
        // Atlas: which version this is, see AppUpdates, and who made the device, see PenKind
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ardoise/app")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "numero" -> result.success(
                        PackageInfoCompat.getLongVersionCode(packageManager.getPackageInfo(packageName, 0)),
                    )
                    "marque" -> result.success(PenSignals.brand)
                    // whether a large file should wait, see InkTexFiles
                    "reseauCompte" -> result.success(
                        getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered,
                    )
                    else -> result.notImplemented()
                }
            }
    }

    override fun dispatchKeyEvent(event: KeyEvent) = pen.onKey(event) || super.dispatchKeyEvent(event)

    @Deprecated("FlutterActivity has no other way")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!scan.onResult(requestCode, resultCode, data)) super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onNewIntent(intent: Intent) = super.onNewIntent(asShared(intent))

    // Atlas: a file opened with the app comes in like one that is shared with it. Its address
    // would be taken for the one of a page of the app.
    private fun asShared(intent: Intent): Intent {
        val file = intent.data ?: return intent
        if (intent.action != Intent.ACTION_VIEW || file.scheme !in listOf("content", "file")) return intent
        return Intent(intent)
            .setAction(Intent.ACTION_SEND)
            .setDataAndType(null, intent.type ?: contentResolver.getType(file))
            .putExtra(Intent.EXTRA_STREAM, file)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        if (intent.getIntExtra("org.chromium.chrome.extra.TASK_ID", -1) == this.taskId) {
            this.finish()
            intent.addFlags(FLAG_ACTIVITY_NEW_TASK);
            startActivity(intent);
        }
        // Atlas: Android closed the app to make room, and the user is back where they were:
        // the file that was shared with it, or the reminder, was dealt with the first time
        intent = if (savedInstanceState != null) Intent(this, MainActivity::class.java) else asShared(intent)
        super.onCreate(savedInstanceState)

        WindowCompat.setDecorFitsSystemWindows(window, false)

        val windowInsetsController = WindowCompat.getInsetsController(window, window.decorView)
        windowInsetsController.isAppearanceLightNavigationBars = true
    }
}
