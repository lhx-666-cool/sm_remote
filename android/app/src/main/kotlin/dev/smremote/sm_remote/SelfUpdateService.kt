package dev.smremote.sm_remote

import android.content.Context
import android.os.Binder
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import androidx.annotation.Keep
import java.io.IOException
import kotlin.system.exitProcess

// Shizuku API 13+ constructs this Binder in a separate process with our package context.
@Keep
class SelfUpdateService(context: Context) : IUpdateInstaller.Stub() {
    private val packageName = context.packageName
    private val appUid = context.applicationInfo.uid
    @Volatile private var child: Process? = null

    init {
        // Bound both a blocked stream and a stalled package manager if the client goes away.
        Handler(Looper.getMainLooper()).postDelayed({ destroy() }, 110_000)
    }

    @Synchronized
    override fun install(apk: ParcelFileDescriptor, size: Long): Boolean {
        ParcelFileDescriptor.AutoCloseInputStream(apk).use { input ->
            if (Binder.getCallingUid() != appUid || size <= 0) return false
            // Android allocates a range of 100000 UIDs per user. Never target all users.
            val userId = appUid / 100_000
            try {
                // -S without a path reads stdin. Android 11 rejects a trailing "-".
                val pm = ProcessBuilder(
                    "/system/bin/pm", "install", "-r", "--pkg", packageName,
                    "--user", userId.toString(), "-S", size.toString(),
                ).redirectErrorStream(true).start()
                child = pm
                pm.outputStream.use { output ->
                    if (input.copyTo(output, 64 * 1024) != size) return false
                }
                val success = pm.inputStream.bufferedReader().useLines { lines ->
                    lines.any { it.trim() == "Success" }
                }
                return pm.waitFor() == 0 && success
            } catch (_: IOException) {
                return false
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return false
            } finally {
                child?.destroy()
                child = null
            }
        }
    }

    override fun destroy() {
        child?.destroy()
        exitProcess(0)
    }
}
