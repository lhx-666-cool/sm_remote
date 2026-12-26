package dev.smremote.sm_remote

import android.content.ComponentName
import android.content.Context
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.RemoteException
import android.util.Log
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread
import rikka.shizuku.Shizuku
import rikka.shizuku.ShizukuProvider

class UpdateShizukuProvider : ShizukuProvider() {
    override fun onCreate(): Boolean {
        ShizukuProvider.disableAutomaticSuiInitialization()
        return super.onCreate()
    }
}

internal class ShizukuInstall(
    context: Context,
    private val apk: File,
    private val complete: (String?, String?) -> Unit,
) : ServiceConnection, Shizuku.OnRequestPermissionResultListener, Shizuku.OnBinderDeadListener {
    private val main = Handler(Looper.getMainLooper())
    private val args = Shizuku.UserServiceArgs(ComponentName(context, SelfUpdateService::class.java))
        .daemon(false)
        .processNameSuffix("update")
    private var binding = false
    private var installing = false
    private var closed = false
    private val timeout = Runnable {
        fail("timeout", "等待 Shizuku 超时，请检查当前版本和服务状态，或改用系统安装器")
    }

    fun start() {
        try {
            if (!Shizuku.pingBinder()) return onBinderDead()
            if (Shizuku.isPreV11() || Shizuku.getVersion() < 13) {
                return fail("version", "请使用 Shizuku API 13 或更高版本，或改用系统安装器")
            }
            Shizuku.addBinderDeadListener(this, main)
            when {
                Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED -> bind()
                Shizuku.shouldShowRequestPermissionRationale() -> denied()
                else -> {
                    Shizuku.addRequestPermissionResultListener(this, main)
                    main.postDelayed(timeout, 120_000)
                    Shizuku.requestPermission(PERMISSION_REQUEST)
                }
            }
        } catch (_: RuntimeException) {
            onBinderDead()
        }
    }

    override fun onRequestPermissionResult(requestCode: Int, grantResult: Int) {
        if (closed || binding || requestCode != PERMISSION_REQUEST) return
        if (grantResult == PackageManager.PERMISSION_GRANTED) bind() else denied()
    }

    private fun denied() = fail("denied", "未获得 Shizuku 授权，请在 Shizuku 中允许本应用或改用系统安装器")

    private fun bind() {
        main.removeCallbacks(timeout)
        main.postDelayed(timeout, 15_000)
        binding = true
        try {
            Shizuku.bindUserService(args, this)
        } catch (_: RuntimeException) {
            fail("bind", "无法启动 Shizuku 安装服务，请检查授权或改用系统安装器")
        }
    }

    override fun onServiceConnected(name: ComponentName, service: IBinder) {
        if (closed || installing) return
        installing = true
        main.removeCallbacks(timeout)
        main.postDelayed(timeout, 120_000)
        thread(name = "Shizuku update") {
            val installed = try {
                sendApk(IUpdateInstaller.Stub.asInterface(service))
            } catch (_: RemoteException) {
                false
            } catch (_: IOException) {
                false
            } catch (_: RuntimeException) {
                false
            }
            main.post {
                if (closed) return@post
                if (installed) complete(null, null)
                else fail("install", "Shizuku 未能确认安装成功，请检查当前版本、可用空间或改用系统安装器")
            }
        }
    }

    // Shell cannot open private app files. Only transfer bytes from the verified copy.
    private fun sendApk(installer: IUpdateInstaller): Boolean {
        val (read, write) = ParcelFileDescriptor.createPipe()
        read.use {
            thread(name = "Stream verified APK") {
                try {
                    ParcelFileDescriptor.AutoCloseOutputStream(write).use { output ->
                        apk.inputStream().use { it.copyTo(output, 64 * 1024) }
                    }
                } catch (e: IOException) {
                    // EOF before the declared size fails the install in the service.
                    Log.w("ShizukuInstall", "APK transfer interrupted", e)
                }
            }
            return installer.install(read, apk.length())
        }
    }

    override fun onBinderDead() = fail("unavailable", "无法连接 Shizuku，请确认已安装并启动服务，或改用系统安装器")

    override fun onServiceDisconnected(name: ComponentName) = onBinderDead()

    private fun fail(reason: String, message: String) {
        if (!closed) complete("shizuku_$reason", message)
    }

    fun close() {
        closed = true
        main.removeCallbacks(timeout)
        Shizuku.removeBinderDeadListener(this)
        Shizuku.removeRequestPermissionResultListener(this)
        if (binding) {
            try {
                Shizuku.unbindUserService(args, this, true)
                // A bind that never connected has no binder death callback to drop the listener.
                if (!installing) Shizuku.unbindUserService(args, this, false)
            } catch (e: RuntimeException) {
                Log.w("ShizukuInstall", "Service disconnected during cleanup", e)
            }
        }
    }

    private companion object {
        const val PERMISSION_REQUEST = 0x4e56
    }
}
