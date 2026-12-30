package com.adilhanney.saber.atlas

import android.app.Activity
import android.content.Intent
import android.view.View
import android.view.ViewGroup
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import com.adilhanney.saber.R
import com.google.zxing.client.android.Intents
import com.journeyapps.barcodescanner.CaptureActivity
import com.journeyapps.barcodescanner.DecoratedBarcodeView
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** The camera, until it sees a QR code. Nothing is filmed nor kept. */
class ScanActivity : CaptureActivity() {
    override fun initializeContent(): DecoratedBarcodeView {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        setContentView(R.layout.scan)
        findViewById<View>(R.id.scan_close).setOnClickListener { finish() }
        ViewCompat.setOnApplyWindowInsetsListener(findViewById<ViewGroup>(R.id.scan_over)) { view, insets ->
            val bars = insets.getInsets(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout(),
            )
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            insets
        }
        return findViewById(R.id.zxing_barcode_scanner)
    }
}

/** Opens [ScanActivity] for the app, and gives back what it read. See `scan.dart`. */
class QrScan(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var waiting: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "scanner") return result.notImplemented()
        // two taps on the button
        if (waiting != null) return result.success(null)
        waiting = result
        @Suppress("DEPRECATION")
        activity.startActivityForResult(
            Intent(activity, ScanActivity::class.java)
                .setAction(Intents.Scan.ACTION)
                .putExtra(Intents.Scan.MODE, Intents.Scan.QR_CODE_MODE)
                .putExtra(Intents.Scan.BEEP_ENABLED, false)
                .putExtra(Intents.Scan.SHOW_MISSING_CAMERA_PERMISSION_DIALOG, false),
            REQUEST,
        )
    }

    /** Whether the answer was for this. */
    fun onResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != REQUEST) return false
        val result = waiting ?: return true
        waiting = null
        when {
            code == Activity.RESULT_OK -> result.success(data?.getStringExtra(Intents.Scan.RESULT))
            data?.getBooleanExtra(Intents.Scan.MISSING_CAMERA_PERMISSION, false) == true ->
                result.error("camera", "The user didn't let the camera be used", null)
            else -> result.success(null)
        }
        return true
    }

    companion object {
        const val CHANNEL = "ardoise/scan"
        private const val REQUEST = 4711
    }
}
