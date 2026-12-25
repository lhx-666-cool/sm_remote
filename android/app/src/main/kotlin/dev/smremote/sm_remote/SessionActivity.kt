package dev.smremote.sm_remote

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Base64
import android.view.View
import android.widget.Button
import android.widget.ProgressBar
import android.widget.TextView
import com.limelight.Game
import com.limelight.NnStreamSettings
import com.limelight.binding.PlatformBinding
import com.limelight.computers.IdentityManager
import com.limelight.nvstream.http.ComputerDetails.AddressTuple
import com.limelight.nvstream.http.HostHttpResponseException
import com.limelight.nvstream.http.NvHTTP
import com.limelight.nvstream.http.PairingManager
import com.limelight.nvstream.http.PairingManager.PairState
import java.io.ByteArrayInputStream
import java.io.IOException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.concurrent.Executors

/** Prepares one user-selected host. Game owns the stream surface, audio and input. */
class SessionActivity : Activity() {
    private val worker = Executors.newSingleThreadExecutor()
    @Volatile private var closed = false
    @Volatile private var transport: NvHTTP? = null
    private var gameIntent: Intent? = null
    private var resumed = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // A restored process has lost the pending Dart call and pairing exchange.
        if (state != null) {
            finish()
            return
        }
        setContentView(R.layout.session_pair)
        val host = intent.getStringExtra("host")?.trim()?.takeIf { it.isNotEmpty() } ?: run {
            setResult(RESULT_FIRST_USER, Intent().putExtra("code", "invalid_arguments").putExtra("error", "缺少主机地址"))
            finish()
            return
        }
        val port = intent.getIntExtra("port", NvHTTP.DEFAULT_HTTP_PORT).takeIf { it in 1..65535 } ?: NvHTTP.DEFAULT_HTTP_PORT
        val hostName = intent.getStringExtra(NnStreamSettings.HOST_NAME)?.takeIf { it.isNotBlank() } ?: host
        val appName = intent.getStringExtra(NnStreamSettings.APP_NAME)?.takeIf { it.isNotBlank() } ?: DESKTOP
        findViewById<TextView>(R.id.session_host).text = hostName
        findViewById<TextView>(R.id.session_subtitle).text =
            if (port == NvHTTP.DEFAULT_HTTP_PORT) "$host · $appName" else "$host:$port · $appName"
        findViewById<Button>(R.id.session_cancel).setOnClickListener { finish() }
        worker.execute {
            try {
                val game = prepare(host, port, appName)
                runOnUiThread {
                    if (!closed && !isFinishing) {
                        gameIntent = game
                        launchWhenVisible()
                    }
                }
            } catch (e: Exception) {
                runOnUiThread {
                    if (!closed && !isFinishing) {
                        val code = (e as? SetupError)?.code ?: "connection_failed"
                        // Upstream HTTP exceptions can contain request URLs. Keep them private.
                        val message = (e as? SetupError)?.message ?: "无法连接到 $hostName ($host)。请检查地址、网络和 Sunshine 服务。"
                        setResult(RESULT_FIRST_USER, Intent().putExtra("code", code).putExtra("error", message))
                        finish()
                    }
                }
            }
        }
    }

    private fun prepare(host: String, port: Int, targetApp: String): Intent {
        val address = AddressTuple(host, port)
        val identity = IdentityManager(this).uniqueId
        val crypto = PlatformBinding.getCryptoProvider(applicationContext)
        val prefs = getSharedPreferences("paired_hosts", MODE_PRIVATE)
        val key = address.toString().lowercase(java.util.Locale.ROOT)
        val saved = prefs.getString(key, null)
        var cert = saved?.let {
            runCatching {
                CertificateFactory.getInstance("X.509").generateCertificate(
                    ByteArrayInputStream(Base64.decode(it, Base64.NO_WRAP))) as X509Certificate
            }.onFailure {
                prefs.edit().remove(key).apply()
            }.getOrNull()
        }
        val http = NvHTTP(address, 0, identity, cert, crypto)
        http.setDeviceName(clientDeviceName())
        transport = http
        if (closed) throw InterruptedException()
        val info = http.getServerInfo(true)
        var pc = http.getComputerDetails(info)
        if (cert == null || pc.pairState != PairState.PAIRED) {
            val pin = PairingManager.generatePinString()
            updateStatus(getString(R.string.session_pair_instructions), pin)
            val pairing = http.pairingManager
            val pairResult = try {
                pairing.pair(info, pin)
            } catch (e: HostHttpResponseException) {
                when (e.errorCode) {
                    409 -> throw SetupError("pairing_busy", "主机上已有未完成的配对请求，请稍后重试或在主机端取消旧请求。")
                    503 -> throw SetupError("pairing_busy", "主机待处理的配对请求过多，请在主机端清理后重试。")
                    else -> throw SetupError("pairing_failed", "配对被主机拒绝（${e.errorCode}），请重试。")
                }
            }
            when (pairResult) {
                PairState.PAIRED -> Unit
                PairState.PIN_WRONG -> throw SetupError("pin_wrong", "配对码不正确，请重试。")
                PairState.ALREADY_IN_PROGRESS -> throw SetupError("pairing_busy", "主机正在处理另一项配对请求。")
                else -> throw SetupError("pairing_failed", "配对失败，请检查主机上的 PIN 页面。")
            }
            cert = pairing.pairedCert ?: throw SetupError("pairing_failed", "主机未提供配对证书。")
            if (!prefs.edit().putString(key, Base64.encodeToString(cert.encoded, Base64.NO_WRAP)).commit()) {
                throw SetupError("storage_failed", "无法保存主机证书。")
            }
            pc = http.getComputerDetails(true)
        }
        updateStatus(getString(R.string.session_finding_app), null)
        val app = http.getAppByName(targetApp)
            ?: throw SetupError("app_not_found", "主机未发布应用“$targetApp”。请确认主机 Sunshine 已配置该应用。")
        if (pc.runningGameId != 0 && pc.runningGameId != app.appId) {
            throw SetupError("host_busy", "主机正在运行其他应用。请先在主机上结束该会话。")
        }
        return Intent(this, Game::class.java).apply {
            // Forward the original result recipient, so Flutter waits for Game to finish.
            addFlags(Intent.FLAG_ACTIVITY_FORWARD_RESULT)
            putExtra(NnStreamSettings.STREAM_STATUS, NnStreamSettings.streamStatus(this@SessionActivity.intent))
            NnStreamSettings.readFrom(this@SessionActivity.intent).writeTo(this)
            putExtra(NnStreamSettings.HOST_NAME,
                this@SessionActivity.intent.getStringExtra(NnStreamSettings.HOST_NAME))
            putExtra(NnStreamSettings.ABSOLUTE_MOUSE,
                this@SessionActivity.intent.getBooleanExtra(NnStreamSettings.ABSOLUTE_MOUSE, false))
            putExtra(NnStreamSettings.VIEW_ONLY,
                this@SessionActivity.intent.getBooleanExtra(NnStreamSettings.VIEW_ONLY, false))
            putExtra(NnStreamSettings.STRETCH_VIDEO,
                this@SessionActivity.intent.getBooleanExtra(NnStreamSettings.STRETCH_VIDEO, false))
            putExtra(NnStreamSettings.MOUSE_KEYS,
                this@SessionActivity.intent.getBooleanExtra(NnStreamSettings.MOUSE_KEYS, true))
            putExtra(NnStreamSettings.SCROLL_STRIP,
                this@SessionActivity.intent.getBooleanExtra(NnStreamSettings.SCROLL_STRIP, true))
            putExtra(NnStreamSettings.VIRTUAL_CONTROLLER,
                this@SessionActivity.intent.getBooleanExtra(NnStreamSettings.VIRTUAL_CONTROLLER, false))
            putExtra(NnStreamSettings.DIAGNOSTICS,
                this@SessionActivity.intent.getBooleanExtra(NnStreamSettings.DIAGNOSTICS, false))
            putExtra(NnStreamSettings.POINTER_SPEED,
                this@SessionActivity.intent.getFloatExtra(NnStreamSettings.POINTER_SPEED, 1.0f))
            putExtra(Game.EXTRA_HOST, address.address)
            putExtra(Game.EXTRA_PORT, address.port)
            putExtra(Game.EXTRA_HTTPS_PORT, pc.httpsPort)
            putExtra(Game.EXTRA_UNIQUEID, identity)
            putExtra(Game.EXTRA_PC_UUID, pc.uuid)
            putExtra(Game.EXTRA_PC_NAME, pc.name)
            putExtra(Game.EXTRA_SERVER_CERT, cert.encoded)
            putExtra(Game.EXTRA_APP_ID, app.appId)
            putExtra(Game.EXTRA_APP_NAME, app.appName)
            putExtra(Game.EXTRA_APP_HDR, app.isHdrSupported)
        }
    }

    private fun updateStatus(message: String, pin: String?) = runOnUiThread {
        if (!closed && !isFinishing) {
            findViewById<TextView>(R.id.session_message).text = message
            findViewById<ProgressBar>(R.id.session_progress).visibility =
                if (pin == null) View.VISIBLE else View.GONE
            findViewById<View>(R.id.session_pin_card).visibility =
                if (pin == null) View.GONE else View.VISIBLE
            findViewById<TextView>(R.id.session_pin).apply {
                text = pin
                visibility = if (pin == null) View.GONE else View.VISIBLE
            }
        }
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        launchWhenVisible()
    }

    private fun launchWhenVisible() {
        val game = gameIntent ?: return
        if (resumed && !isFinishing) {
            gameIntent = null
            startActivity(game)
            finish()
        }
    }

    override fun onPause() {
        resumed = false
        super.onPause()
    }

    override fun onDestroy() {
        closed = true
        transport?.cancel()
        worker.shutdownNow()
        super.onDestroy()
    }

    private fun clientDeviceName(): String {
        val candidates = listOf(
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
                    Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
                } else {
                    null
                }
            }.getOrNull(),
            runCatching {
                val brand = Build.MANUFACTURER?.trim().orEmpty()
                val model = Build.MODEL?.trim().orEmpty()
                when {
                    model.isEmpty() -> brand
                    brand.isEmpty() || model.startsWith(brand, ignoreCase = true) -> model
                    else -> "$brand $model"
                }
            }.getOrNull(),
        )
        for (raw in candidates) {
            val clean = raw?.replace(Regex("[\\x00-\\x1f\\x7f]"), "")?.trim().orEmpty()
            if (clean.isNotEmpty() && !clean.equals("roth", ignoreCase = true)) {
                return clean
            }
        }
        return "Android"
    }

    private class SetupError(val code: String, message: String) : IOException(message)

    private companion object {
        const val DESKTOP = "Desktop"
    }
}
