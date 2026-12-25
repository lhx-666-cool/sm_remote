package com.limelight;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.view.View;
import android.view.ViewTreeObserver;
import android.widget.Toast;

import com.limelight.binding.PlatformBinding;
import com.limelight.nvstream.http.LimelightCryptoProvider;

import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.Arrays;
import java.util.concurrent.atomic.AtomicReference;

import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

/** One opt-in TLS lease per tool. All clipboard access stays on the foreground UI thread. */
final class NnSessionTool implements ClipboardManager.OnPrimaryClipChangedListener,
        ViewTreeObserver.OnWindowFocusChangeListener {
    static final int PRIVACY = -1, CLIPBOARD = -2;
    private static final int MAX_BYTES = 65536;
    private final Game game;
    private final View root;
    private final int mode;
    private final ClipboardManager clipboard;
    private final Runnable changed;
    private final AtomicReference<String> outgoing = new AtomicReference<>();
    private volatile Thread worker;
    private Socket transport;
    private boolean active, hasBaseline;
    private String lastText, deferred;

    NnSessionTool(Game game, View root, int mode, Runnable changed) {
        this.game = game;
        this.root = root;
        this.mode = mode;
        this.changed = changed;
        clipboard = (ClipboardManager) game.getSystemService(Context.CLIPBOARD_SERVICE);
    }

    boolean isEnabled() { return worker != null; }
    boolean isStarting() { return isEnabled() && !active; }

    void setEnabled(boolean enabled) {
        if (!enabled) {
            stop();
        } else if (worker == null && !game.isViewOnly()) {
            Socket connection = new Socket();
            transport = connection;
            worker = new Thread(() -> run(connection), "SM session tool");
            worker.start();
        }
    }

    void stop() {
        Thread previous = worker;
        worker = null;
        if (previous != null) {
            previous.interrupt();
            // Interrupt alone cannot cancel a blocking TLS handshake or read.
            try {
                transport.close();
            } catch (IOException ignored) {
                // The worker also closes its own connection on exit.
            }
            transport = null;
        }
        if (active && mode == CLIPBOARD) {
            clipboard.removePrimaryClipChangedListener(this);
            if (root.getViewTreeObserver().isAlive()) {
                root.getViewTreeObserver().removeOnWindowFocusChangeListener(this);
            }
        }
        active = hasBaseline = false;
        lastText = deferred = null;
        outgoing.set(null);
    }

    private String readText() {
        ClipData data = clipboard.getPrimaryClip();
        if (data == null || data.getItemCount() == 0) return null;
        CharSequence text = data.getItemAt(0).getText();
        return text == null || text.length() > MAX_BYTES ? null : text.toString();
    }

    @Override public void onPrimaryClipChanged() {
        if (!active || !game.hasWindowFocus()) return;
        String text = readText();
        if (hasBaseline && !java.util.Objects.equals(text, lastText)) {
            boolean send = text != null && !text.isEmpty() && text.indexOf('\0') < 0;
            outgoing.set(send ? text : null);
            deferred = null;
        }
        hasBaseline = true;
        lastText = text;
    }

    @Override public void onWindowFocusChanged(boolean focused) {
        if (focused && active) {
            onPrimaryClipChanged();
            if (deferred != null) receive(deferred);
        }
    }

    private void receive(String text) {
        if (outgoing.get() != null) return;
        if (!game.hasWindowFocus()) {
            deferred = text;
            return;
        }
        deferred = null;
        lastText = text;
        clipboard.setPrimaryClip(ClipData.newPlainText("SM 远程", text));
    }

    private SSLContext tls() throws GeneralSecurityException, IOException {
        byte[] pin = game.getIntent().getByteArrayExtra(Game.EXTRA_SERVER_CERT);
        LimelightCryptoProvider identity = PlatformBinding.getCryptoProvider(game.getApplicationContext());
        KeyStore store = KeyStore.getInstance(KeyStore.getDefaultType());
        char[] password = new char[0];
        store.load(null, password);
        store.setKeyEntry("moonlight", identity.getClientPrivateKey(), password,
                new X509Certificate[]{identity.getClientCertificate()});
        KeyManagerFactory keys = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        keys.init(store, password);
        X509TrustManager trust = new X509TrustManager() {
            @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
            @Override public void checkClientTrusted(X509Certificate[] chain, String type) throws CertificateException {
                throw new CertificateException();
            }
            @Override public void checkServerTrusted(X509Certificate[] chain, String type) throws CertificateException {
                if (chain.length == 0 || !Arrays.equals(pin, chain[0].getEncoded())) throw new CertificateException();
            }
        };
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(keys.getKeyManagers(), new TrustManager[]{trust}, null);
        return context;
    }

    private SSLSocket connect(Socket connection) throws IOException, GeneralSecurityException {
        int port = game.getIntent().getIntExtra(Game.EXTRA_PORT, 0) + 2;
        if (port < 3 || port > 65535) throw new IOException();
        String host = game.hostAddress();
        SSLContext context = tls();
        connection.connect(new InetSocketAddress(host, port), 3500);
        connection.setTcpNoDelay(true);
        return (SSLSocket) context.getSocketFactory().createSocket(connection, host, port, true);
    }

    private void run(Socket connection) {
        Thread current = Thread.currentThread();
        String error = "连接失败，请检查被控设置与会话工具端口";
        try (connection; SSLSocket socket = connect(connection)) {
            socket.setSoTimeout(6000);
            socket.startHandshake();
            if (worker != current) return;
            DataOutputStream out = new DataOutputStream(socket.getOutputStream());
            DataInputStream in = new DataInputStream(socket.getInputStream());
            out.writeInt(mode);
            int status = in.readInt();
            if (status != 0) {
                error = status == -3 ? "已有设备在使用此功能" : status == -2 ? "当前显示器或桌面不支持隐私屏" : "请先在被控设置中允许此功能";
                throw new IOException();
            }
            error = "连接已中断";
            game.runOnUiThread(() -> {
                if (worker != current) return;
                active = true;
                if (mode == CLIPBOARD) {
                    // If focus was lost during the handshake, the first focused
                    // read establishes the baseline without sending old text.
                    onPrimaryClipChanged();
                    clipboard.addPrimaryClipChangedListener(this);
                    root.getViewTreeObserver().addOnWindowFocusChangeListener(this);
                }
                changed.run();
            });
            while (worker == current) {
                Thread.sleep(mode == CLIPBOARD ? 600 : 2000);
                if (worker != current) return;
                String text = outgoing.getAndSet(null);
                byte[] bytes = text == null ? null : text.getBytes(StandardCharsets.UTF_8);
                if (bytes != null && bytes.length <= MAX_BYTES) {
                    out.writeInt(bytes.length);
                    out.write(bytes);
                } else {
                    out.writeInt(0);
                }
                int size = in.readInt();
                if (size < 0 || size > MAX_BYTES || (size > 0 && mode != CLIPBOARD)) throw new IOException();
                if (size > 0) {
                    byte[] data = new byte[size];
                    in.readFully(data);
                    String value = new String(data, StandardCharsets.UTF_8);
                    game.runOnUiThread(() -> {
                        if (worker == current) receive(value);
                    });
                }
            }
        } catch (InterruptedException e) {
            current.interrupt();
        } catch (IOException | GeneralSecurityException e) {
            String message = (mode == PRIVACY ? "隐私屏：" : "剪贴板同步：") + error;
            game.runOnUiThread(() -> {
                if (worker != current) return;
                stop();
                changed.run();
                Toast.makeText(game, message, Toast.LENGTH_LONG).show();
            });
        }
    }
}
