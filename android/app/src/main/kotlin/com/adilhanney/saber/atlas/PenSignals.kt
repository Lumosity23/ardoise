package com.adilhanney.saber.atlas

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.view.InputDevice
import android.view.KeyEvent
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.EventChannel

/**
 * What a pen says in another way than by touching the screen, for `PenInputs` in Dart:
 * `+button1` when a button goes down, `-button1` when it is let go, `doubleTap` for a gesture.
 *
 * Android has keys for the buttons since version 14. The brands do as they like for the rest. Their
 * key codes and broadcasts are those that these free programs found:
 * ReveriePaint (GPL-3.0), LenovoPen-HyperOS and lenovo-pen-plus-debug.
 */
class PenSignals(private val context: Context) : EventChannel.StreamHandler {
    private var events: EventChannel.EventSink? = null
    private var receiver: BroadcastReceiver? = null
    private val down = mutableSetOf<Int>()

    /** Whether the key was one of a pen: nobody else gets it then. */
    fun onKey(event: KeyEvent): Boolean {
        val events = events ?: return false
        val button = buttonOf(event)
        val gesture = if (button == null) gestureOf(event) else null
        if (button == null && gesture == null) return false
        when (event.action) {
            KeyEvent.ACTION_DOWN -> if (down.add(event.keyCode)) events.success(gesture ?: "+$button")
            KeyEvent.ACTION_UP -> if (down.remove(event.keyCode) && button != null) events.success("-$button")
        }
        return true
    }

    private fun buttonOf(event: KeyEvent): String? = when (event.keyCode) {
        KeyEvent.KEYCODE_STYLUS_BUTTON_PRIMARY -> "button1"
        KeyEvent.KEYCODE_STYLUS_BUTTON_SECONDARY -> "button2"
        KeyEvent.KEYCODE_STYLUS_BUTTON_TERTIARY, KeyEvent.KEYCODE_STYLUS_BUTTON_TAIL -> "button3"
        // the first Xiaomi pens turn pages
        KeyEvent.KEYCODE_PAGE_DOWN -> if (isXiaomi && isPen(event.device)) "button1" else null
        KeyEvent.KEYCODE_PAGE_UP -> if (isXiaomi && isPen(event.device)) "button2" else null
        else -> null
    }

    private fun gestureOf(event: KeyEvent): String? = when {
        // F19 comes from the Focus Pen Pro on some versions
        isXiaomi && isPen(event.device) -> when (event.keyCode) {
            KeyEvent.KEYCODE_BUTTON_7, KeyEvent.KEYCODE_F19 -> "squeeze"
            KeyEvent.KEYCODE_BUTTON_8 -> "doubleTap"
            else -> null
        }
        isLenovo -> when (event.keyCode) {
            600 -> "button1"
            601 -> "doubleTap"
            603 -> "squeeze" // a long press
            else -> null
        }
        else -> null
    }

    private fun isPen(device: InputDevice?): Boolean {
        if (device == null || device.keyboardType == InputDevice.KEYBOARD_TYPE_ALPHABETIC) return false
        return device.supportsSource(InputDevice.SOURCE_STYLUS) ||
            device.supportsSource(InputDevice.SOURCE_BLUETOOTH_STYLUS) ||
            PEN_NAME.containsMatchIn(device.name)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        this.events = events
        val newReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                events.success(BROADCASTS[intent.action] ?: return)
            }
        }
        // The sender is the system of the brand, another uid, so the receiver
        // has to be exported to get the broadcast.
        ContextCompat.registerReceiver(
            context,
            newReceiver,
            IntentFilter().apply { BROADCASTS.keys.forEach(::addAction) },
            ContextCompat.RECEIVER_EXPORTED,
        )
        receiver = newReceiver
    }

    override fun onCancel(arguments: Any?) {
        receiver?.let { context.unregisterReceiver(it) }
        receiver = null
        events = null
        down.clear()
    }

    companion object {
        const val CHANNEL = "ardoise/stylet"

        val brand: String = "${Build.MANUFACTURER} ${Build.BRAND}"
        private val isXiaomi = Regex("xiaomi|redmi|poco", RegexOption.IGNORE_CASE).containsMatchIn(brand)
        private val isLenovo = brand.contains("lenovo", ignoreCase = true)
        private val PEN_NAME = Regex("\\b(s?pen|pencil|stylus|stylo)\\b", RegexOption.IGNORE_CASE)

        /** Each brand sends its own, to the apps that listen. */
        private val BROADCASTS = mapOf(
            // needs a permission that is in the manifest
            "com.oplus.ipemanager.action.PENCIL_DOUBLE_CLICK" to "doubleTap",
            "com.huawei.stylus.action.BUTTON_DOUBLE_PRESSED" to "doubleTap",
            "com.huawei.android.stylus.action.BUTTON_DOUBLE_PRESSED" to "doubleTap",
            "com.huawei.stylus.action.DOUBLE_CLICK" to "doubleTap",
            "com.huawei.stylus.action.SQUEEZE" to "squeeze",
            "com.hihonor.stylus.action.STYLUS_DOUBLE_CLICK" to "doubleTap",
            "com.hihonor.android.stylus.action.BUTTON_DOUBLE_PRESSED" to "doubleTap",
            "com.hihonor.stylus.action.DOUBLE_CLICK" to "doubleTap",
        )
    }
}
