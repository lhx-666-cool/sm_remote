package dev.smremote.sm_remote

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

class UpdateFileProvider : FileProvider()

internal class UpdateChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "dev.smremote/update").apply {
        setMethodCallHandler(::onMethodCall)
    }
    private var pending: MethodChannel.Result? = null
    private var staged: File? = null
    private var shizuku: ShizukuInstall? = null

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "install") return result.notImplemented()
        if (pending != null) return result.error("busy", "已有更新正在安装", null)
        val args = call.arguments as? Map<*, *>
        val path = args?.get("path") as? String
        val version = args?.get("version") as? String
        val digest = args?.get("sha256") as? String
        val useShizuku = args?.get("shizuku") as? Boolean
        if (path.isNullOrBlank() || version.isNullOrBlank() || digest == null ||
            !digest.matches(Regex("[0-9a-fA-F]{64}")) || useShizuku == null
        ) return result.error("invalid_arguments", "更新文件路径、版本、校验值或安装方式无效", null)

        pending = result
        val context = activity.applicationContext
        thread(name = "Verify update") {
            val apk = try {
                prepareUpdate(context, path, version, digest)
            } catch (e: InvalidUpdate) {
                return@thread reject(result, e.message!!)
            } catch (_: IOException) {
                return@thread reject(result, "无法读取或保存更新包，请检查可用空间并重新下载")
            } catch (_: PackageManager.NameNotFoundException) {
                return@thread reject(result, "无法读取当前应用信息，已停止安装")
            } catch (_: RuntimeException) {
                return@thread reject(result, "系统无法验证更新包，已停止安装")
            }
            main.post {
                if (pending !== result) {
                    apk.delete()
                    return@post
                }
                staged = apk
                if (useShizuku) {
                    val install = ShizukuInstall(context, apk) { code, message ->
                        if (code == null) finish().success("installed") else finish().error(code, message, null)
                    }
                    shizuku = install
                    install.start()
                } else {
                    openInstaller(apk, requestPermission = true)
                }
            }
        }
    }

    private fun reject(result: MethodChannel.Result, message: String) {
        main.post {
            if (pending === result) finish().error("invalid_apk", message, null)
        }
    }

    private fun openInstaller(apk: File, requestPermission: Boolean) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !activity.packageManager.canRequestPackageInstalls()) {
                if (!requestPermission) {
                    return finish().error("install_denied", "未允许安装未知应用，请在系统设置中允许此来源后重试", null)
                }
                val settings = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}"))
                activity.startActivityForResult(settings, INSTALL_PERMISSION)
                return
            }
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
            // Avoid handing the read grant to generic APK viewers.
            @Suppress("DEPRECATION")
            val install = Intent(Intent.ACTION_INSTALL_PACKAGE)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            activity.startActivity(install)
        } catch (_: RuntimeException) {
            return finish().error("installer_unavailable", "无法打开安装权限设置或系统安装器，请手动安装更新", null)
        }
        finish(keepApk = true).success("submitted")
    }

    fun onActivityResult(requestCode: Int): Boolean {
        if (requestCode != INSTALL_PERMISSION) return false
        // OEM settings activities don't consistently set RESULT_OK. Query the permission again.
        if (shizuku == null) staged?.let { openInstaller(it, requestPermission = false) }
        return true
    }

    fun detach() {
        channel.setMethodCallHandler(null)
        if (pending != null) finish().error("activity_detached", "更新界面已关闭，请重试", null)
    }

    private fun finish(keepApk: Boolean = false): MethodChannel.Result {
        val result = checkNotNull(pending)
        pending = null
        shizuku?.close()
        shizuku = null
        if (!keepApk) staged?.delete()
        staged = null
        return result
    }

    private companion object {
        const val INSTALL_PERMISSION = 0x4e55
    }
}
