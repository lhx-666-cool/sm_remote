package dev.smremote.sm_remote

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ResultReceiver
import com.limelight.NnStreamSettings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pending: MethodChannel.Result? = null
    private var updates: UpdateChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        updates = UpdateChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.smremote/session").also {
            it.setMethodCallHandler { call, result ->
                if (call.method != "connect") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (pending != null) {
                    result.error("busy", "已有连接正在进行", null)
                    return@setMethodCallHandler
                }
                val args = call.arguments as? Map<*, *>
                val host = (args?.get("host") as? String)?.trim().orEmpty()
                if (host.isEmpty() || host.any { c -> c.isWhitespace() || c in "/?#@\\" }) {
                    result.error("invalid_arguments", "请提供有效的设备地址", null)
                    return@setMethodCallHandler
                }
                val port = (args?.get("port") as? Number)?.toInt()?.takeIf { it in 1..65535 } ?: 47989
                val settings = NnStreamSettings(
                    (args?.get("width") as? Number)?.toInt() ?: 1920,
                    (args?.get("height") as? Number)?.toInt() ?: 1080,
                    (args?.get("fps") as? Number)?.toInt() ?: 60,
                    (args?.get("bitrate") as? Number)?.toInt() ?: 8000,
                    args?.get("playHostAudio") as? Boolean ?: false,
                )
                if (!settings.isValid()) {
                    result.error("invalid_arguments", "串流分辨率、帧率或码率超出范围", null)
                    return@setMethodCallHandler
                }
                val hostName = (args?.get("hostName") as? String)?.trim().takeUnless { it.isNullOrEmpty() } ?: host
                val appName = (args?.get("appName") as? String)?.trim().takeUnless { it.isNullOrEmpty() } ?: "Desktop"
                val pointerSpeed = (args?.get("pointerSpeed") as? Number)?.toFloat() ?: 1.0f
                pending = result
                try {
                    val status = object : ResultReceiver(Handler(Looper.getMainLooper())) {
                        override fun onReceiveResult(resultCode: Int, resultData: Bundle?) {
                            if (pending === result) {
                                channel?.invokeMethod("streamingChanged", resultCode == Activity.RESULT_OK)
                            }
                        }
                    }
                    val session = Intent(this, SessionActivity::class.java).putExtra("host", host)
                        .putExtra("port", port)
                        .putExtra(NnStreamSettings.STREAM_STATUS, status)
                        .putExtra(NnStreamSettings.HOST_NAME, hostName)
                        .putExtra(NnStreamSettings.APP_NAME, appName)
                        .putExtra(NnStreamSettings.ABSOLUTE_MOUSE, args?.get("absoluteMouse") as? Boolean ?: false)
                        .putExtra(NnStreamSettings.VIEW_ONLY, args?.get("viewOnly") as? Boolean ?: false)
                        .putExtra(NnStreamSettings.STRETCH_VIDEO, args?.get("stretchVideo") as? Boolean ?: false)
                        .putExtra(NnStreamSettings.MOUSE_KEYS, args?.get("mouseKeys") as? Boolean ?: true)
                        .putExtra(NnStreamSettings.SCROLL_STRIP, args?.get("scrollStrip") as? Boolean ?: true)
                        .putExtra(NnStreamSettings.VIRTUAL_CONTROLLER, args?.get("virtualController") as? Boolean ?: false)
                        .putExtra(NnStreamSettings.DIAGNOSTICS, args?.get("diagnostics") as? Boolean ?: false)
                        .putExtra(NnStreamSettings.POINTER_SPEED, pointerSpeed)
                    settings.writeTo(session)
                    startActivityForResult(session, SESSION_REQUEST)
                } catch (e: RuntimeException) {
                    pending = null
                    result.error("launch_failed", e.localizedMessage, null)
                }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (updates?.onActivityResult(requestCode) == true) return
        if (requestCode != SESSION_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pending ?: return
        pending = null
        if (resultCode == Activity.RESULT_FIRST_USER) {
            result.error(data?.getStringExtra("code") ?: "stream_failed", data?.getStringExtra("error"), null)
        } else {
            // Normal disconnect, Back, or cancellation while entering the PIN.
            result.success(null)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        updates?.detach()
        updates = null
        channel?.setMethodCallHandler(null)
        channel = null
        pending?.error("activity_detached", "连接界面已关闭", null)
        pending = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private companion object {
        const val SESSION_REQUEST = 0x4e4e
    }
}
