package dev.smremote.sm_remote

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.pm.PackageInfoCompat
import java.io.File
import java.io.IOException
import java.security.DigestInputStream
import java.security.MessageDigest

internal class InvalidUpdate(message: String) : IOException(message)

// Flutter normally uses codeCacheDir for Directory.systemTemp, falling back to cacheDir.
// Keep the installer copy independent of the download's lifetime and URI permissions.
internal fun prepareUpdate(context: Context, path: String, version: String, sha256: String): File {
    val source = File(path)
    val download = source.parentFile
    if (!source.isAbsolute || !source.name.endsWith(".apk") || download == null ||
        !download.name.matches(Regex("sm-update-[A-Za-z0-9_-]+")) ||
        listOf(context.codeCacheDir, context.cacheDir).none { root ->
            val base = File(root, "sm-updates")
            download.parentFile == base &&
                source.canonicalFile == File(root.canonicalFile, "sm-updates/${download.name}/${source.name}")
        } || !source.isFile
    ) throw InvalidUpdate("更新文件路径无效或文件已被清理，请重新下载")

    val directory = File(context.cacheDir, "sm-updates/installer")
    if (directory.canonicalFile != File(context.cacheDir.canonicalFile, "sm-updates/installer") ||
        (!directory.isDirectory && !directory.mkdirs())
    ) throw InvalidUpdate("无法创建更新目录，请检查可用空间")

    // System installers can read the URI asynchronously, even after the channel returns.
    val cutoff = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
    directory.listFiles()?.forEach {
        if (it.name.startsWith("verified-") && it.lastModified() < cutoff) it.delete()
    }
    val apk = File.createTempFile("verified-", ".apk", directory)
    var verified = false
    try {
        val digest = MessageDigest.getInstance("SHA-256")
        DigestInputStream(source.inputStream(), digest).use { input ->
            apk.outputStream().use { input.copyTo(it, 64 * 1024) }
        }
        if (!digest.digest().toHexString().equals(sha256, ignoreCase = true)) {
            throw InvalidUpdate("更新文件的 SHA-256 校验失败，请重新下载")
        }
        verifyPackage(context, apk, version)
        verified = true
        return apk
    } finally {
        if (!verified) apk.delete()
    }
}

@Suppress("DEPRECATION")
private fun verifyPackage(context: Context, apk: File, version: String) {
    val modern = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
    val flags = if (modern) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
    val manager = context.packageManager
    val candidate = manager.getPackageArchiveInfo(apk.path, flags)
        ?: throw InvalidUpdate("无法读取更新包或验证 APK 签名，请重新下载")
    if (candidate.packageName != context.packageName || candidate.versionName != version) {
        throw InvalidUpdate("更新包的应用标识或版本名称不匹配，已停止安装")
    }
    val installed = manager.getPackageInfo(context.packageName, flags)
    if (PackageInfoCompat.getLongVersionCode(candidate) <= PackageInfoCompat.getLongVersionCode(installed)) {
        throw InvalidUpdate("更新包的版本号不高于当前版本，已停止安装")
    }
    fun PackageInfo.signers() = (if (modern) signingInfo?.apkContentsSigners else signatures).orEmpty().toSet()
    val expected = installed.signers()
    if (expected.isEmpty() || candidate.signers() != expected) {
        throw InvalidUpdate("更新包与当前应用的签名不一致，已停止安装")
    }
}
