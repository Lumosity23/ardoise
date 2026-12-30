package com.adilhanney.saber.atlas

import android.app.ActivityManager
import android.content.Context
import android.net.ConnectivityManager
import android.os.StatFs
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** What Claude Code needs to know of this device to run on it, and that the app is busy with it. */
class ClaudePlace(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "ardoise/claude"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "works") {
            WorkService.say(context, call.arguments as String?)
            return result.success(null)
        }
        if (call.method != "place") return result.notImplemented()
        val memory = ActivityManager.MemoryInfo()
        (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(memory)
        result.success(
            mapOf(
                // the only folder an app may start programs from
                "programs" to context.applicationInfo.nativeLibraryDir,
                "free" to StatFs(context.filesDir.path).availableBytes,
                "memory" to memory.totalMem,
                "names" to nameServers(),
            )
        )
    }

    /** Who tells the addresses on this network: a school may only answer to its own. */
    private fun nameServers(): List<String> = try {
        val networks = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        networks.getLinkProperties(networks.activeNetwork)?.dnsServers.orEmpty()
            .filter { !it.isLinkLocalAddress }.mapNotNull { it.hostAddress }
    } catch (_: SecurityException) {
        emptyList()
    }
}
