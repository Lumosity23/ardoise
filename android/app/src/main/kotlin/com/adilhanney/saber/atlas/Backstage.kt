package com.adilhanney.saber.atlas

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.math.roundToInt

/**
 * The board's page on a screen nobody sees, where the teacher's scripts are
 * rehearsed. See lib/atlas/harness/hidden_page.dart.
 *
 * It's in the window of the app, under everything else: a page that isn't in a
 * window doesn't draw.
 */
class Backstage(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "ardoise/coulisse"
    }

    private val main = Handler(Looper.getMainLooper())
    private var web: WebView? = null
    private var opening: MethodChannel.Result? = null
    private val calls = HashMap<Int, MethodChannel.Result>()
    private var lastCall = 0
    private var width = 1280
    private var height = 900

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ouvrir" -> {
                opened("replaced")
                opening = result
                (web ?: create()).loadUrl(call.argument<String>("url")!!)
            }
            "taille" -> {
                width = call.argument<Int>("w")!!
                height = call.argument<Int>("h")!!
                web?.let { it.layoutParams = size() }
                result.success(null)
            }
            "appel" -> run(call.argument<String>("code")!!, result)
            "photo" -> photograph(result)
            "fermer" -> {
                close()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** A pixel of the page is one of the picture, whatever the screen. */
    private val density get() = activity.resources.displayMetrics.density

    private fun size() =
        FrameLayout.LayoutParams((width * density).roundToInt(), (height * density).roundToInt())

    @SuppressLint("SetJavaScriptEnabled")
    private fun create(): WebView = WebView(activity).also { page ->
        web = page
        page.settings.javaScriptEnabled = true
        page.settings.domStorageEnabled = true // the page keeps how it is drawn on
        page.settings.textZoom = 100 // the letters are those of the board, not of the system
        page.setBackgroundColor(Color.WHITE)
        page.isFocusable = false
        page.isFocusableInTouchMode = false
        page.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        page.addJavascriptInterface(Answers(), "ardoiseCoulisse")
        page.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView, url: String) = opened(null)

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) opened("${error.description}")
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                close()
                return true // the app goes on
            }
        }
        activity.findViewById<ViewGroup>(android.R.id.content).addView(page, 0, size())
    }

    private fun opened(problem: String?) {
        val result = opening ?: return
        opening = null
        if (problem == null) result.success(null) else result.error("page", problem, null)
    }

    /** What the page promised comes back here, on a thread of its own. */
    private inner class Answers {
        @JavascriptInterface
        fun rendre(id: Int, json: String) = answer(id) { it.success(json) }

        @JavascriptInterface
        fun rater(id: Int, message: String) = answer(id) { it.error("js", message, null) }

        private fun answer(id: Int, say: (MethodChannel.Result) -> Unit) {
            main.post { calls.remove(id)?.let(say) }
        }
    }

    private fun run(code: String, result: MethodChannel.Result) {
        val page = web ?: return result.error("page", "closed", null)
        val id = ++lastCall
        calls[id] = result
        page.evaluateJavascript(
            "(async () => { try { const r = await ($code);" +
                " ardoiseCoulisse.rendre($id, JSON.stringify(r ?? null)); }" +
                " catch (e) { ardoiseCoulisse.rater($id, String(e?.message ?? e)); } })()",
            null,
        )
    }

    private fun photograph(result: MethodChannel.Result) {
        val page = web ?: return result.error("page", "closed", null)
        // once what the last script changed can be seen
        page.postVisualStateCallback(0, object : WebView.VisualStateCallback() {
            override fun onComplete(requestId: Long) {
                if (web !== page) return result.error("page", "closed", null)
                val picture = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(picture)
                canvas.scale(1 / density, 1 / density)
                page.draw(canvas)
                // packing a picture takes a moment, and the app must go on
                Thread {
                    val png = ByteArrayOutputStream()
                    picture.compress(Bitmap.CompressFormat.PNG, 100, png)
                    picture.recycle()
                    main.post { result.success(png.toByteArray()) }
                }.start()
            }
        })
    }

    fun close() {
        opened("closed")
        val waiting = calls.values.toList()
        calls.clear()
        waiting.forEach { it.error("page", "closed", null) }
        val page = web ?: return
        web = null
        (page.parent as? ViewGroup)?.removeView(page)
        page.destroy()
    }
}
