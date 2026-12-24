package com.limelight;

import android.app.Activity;
import android.content.Intent;
import android.os.Build;
import android.os.ResultReceiver;

/** Request settings for one Desktop session, including its in-session reconnects. */
public record NnStreamSettings(int width, int height, int fps, int bitrate, boolean hostAudio) {
    public static final String STREAM_STATUS = "nn.streamStatus";
    public static final String HOST_NAME = "nn.hostName";
    public static final String APP_NAME = "nn.appName";
    public static final String ABSOLUTE_MOUSE = "nn.absoluteMouse";
    public static final String VIEW_ONLY = "nn.viewOnly";
    public static final String DIAGNOSTICS = "nn.diagnostics";
    public static final String LOCAL_MUTE = "nn.localMute";
    public static final String USB_CONTROLLER_DRIVER = "nn.usbControllerDriver";
    public static final String PORTRAIT = "nn.portrait";
    public static final String MOUSE_KEYS = "nn.mouseKeys";
    public static final String SCROLL_STRIP = "nn.scrollStrip";
    public static final String STRETCH_VIDEO = "nn.stretchVideo";
    public static final String VIRTUAL_CONTROLLER = "nn.virtualController";
    public static final String POINTER_SPEED = "nn.pointerSpeed";

    public static ResultReceiver streamStatus(Intent intent) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return intent.getParcelableExtra(STREAM_STATUS, ResultReceiver.class);
        }
        return intent.getParcelableExtra(STREAM_STATUS);
    }

    static void reportStreaming(Intent intent, boolean streaming) {
        ResultReceiver receiver = streamStatus(intent);
        if (receiver != null) {
            receiver.send(streaming ? Activity.RESULT_OK : Activity.RESULT_CANCELED, null);
        }
    }

    public boolean isValid() {
        return width >= 320 && width <= 8192 && (width & 1) == 0
                && height >= 240 && height <= 8192 && (height & 1) == 0
                && fps >= 24 && fps <= 144
                && bitrate >= 1000 && bitrate <= 150000;
    }

    public static NnStreamSettings readFrom(Intent intent) {
        return new NnStreamSettings(intent.getIntExtra("nn.width", 1280), intent.getIntExtra("nn.height", 720),
                intent.getIntExtra("nn.fps", 60), intent.getIntExtra("nn.bitrate", 8000),
                intent.getBooleanExtra("nn.hostAudio", false));
    }

    public void writeTo(Intent intent) {
        intent.putExtra("nn.width", width).putExtra("nn.height", height).putExtra("nn.fps", fps)
                .putExtra("nn.bitrate", bitrate).putExtra("nn.hostAudio", hostAudio);
    }

    String summary() {
        return width + " × " + height + " · " + fps + " FPS · " + (bitrate / 1000.0) + " Mbps";
    }
}
