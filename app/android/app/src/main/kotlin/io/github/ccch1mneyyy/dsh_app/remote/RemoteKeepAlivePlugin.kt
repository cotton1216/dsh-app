package io.github.ccch1mneyyy.dsh_app.remote

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter bridge for the remote-access keep-alive: MethodChannel `dsh/remote`.
 *
 * Dart owns the relay socket, so it — not this plugin — decides when a remote
 * host is in use. `keepAlive(true)` raises the foreground service that stops
 * Android freezing the process behind the app; `keepAlive(false)` drops it so
 * the notification disappears the moment remote access is turned off.
 */
class RemoteKeepAlivePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var context: Context? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        context = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val ctx = context
        if (ctx == null) {
            result.error("UNAVAILABLE", "remote keep-alive has no application context", null)
            return
        }
        when (call.method) {
            "keepAlive" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                runCatching {
                    if (enabled) RemoteKeepAliveService.start(ctx) else RemoteKeepAliveService.stop(ctx)
                }.onFailure { failure ->
                    result.error("FAILED", failure.message ?: "keep-alive call failed", null)
                    return
                }
                result.success(RemoteKeepAliveService.running)
            }
            "isRunning" -> result.success(RemoteKeepAliveService.running)
            else -> result.notImplemented()
        }
    }

    private companion object {
        const val CHANNEL = "dsh/remote"
    }
}
