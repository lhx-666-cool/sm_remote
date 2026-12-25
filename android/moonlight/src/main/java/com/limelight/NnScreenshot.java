package com.limelight;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.provider.MediaStore;
import android.view.PixelCopy;
import android.view.SurfaceView;
import android.widget.Toast;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

/** Captures the active stream surface into Pictures/SM Remote. */
final class NnScreenshot {
    private NnScreenshot() {}

    static void capture(Game game, SurfaceView surfaceView) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            Toast.makeText(game, "当前系统版本不支持画面截图", Toast.LENGTH_SHORT).show();
            return;
        }
        int width = surfaceView.getWidth();
        int height = surfaceView.getHeight();
        if (width <= 0 || height <= 0 || !surfaceView.getHolder().getSurface().isValid()) {
            Toast.makeText(game, "画面尚未就绪，暂时无法截图", Toast.LENGTH_SHORT).show();
            return;
        }
        Bitmap bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
        HandlerThread thread = new HandlerThread("sm-screenshot");
        thread.start();
        Handler bgHandler = new Handler(thread.getLooper());
        Handler mainHandler = new Handler(Looper.getMainLooper());
        try {
            PixelCopy.request(surfaceView, bitmap, copyResult -> {
                try {
                    if (copyResult != PixelCopy.SUCCESS) {
                        mainHandler.post(() -> Toast.makeText(game, "截屏失败，请重试", Toast.LENGTH_SHORT).show());
                        return;
                    }
                    String savedLocation = saveBitmap(game, bitmap);
                    mainHandler.post(() -> Toast.makeText(
                            game,
                            savedLocation != null ? "截图已保存到 " + savedLocation : "保存截图失败",
                            Toast.LENGTH_SHORT
                    ).show());
                } finally {
                    bitmap.recycle();
                    thread.quitSafely();
                }
            }, bgHandler);
        } catch (RuntimeException e) {
            bitmap.recycle();
            thread.quitSafely();
            Toast.makeText(game, "画面尚未就绪，暂时无法截图", Toast.LENGTH_SHORT).show();
        }
    }

    private static String saveBitmap(Game game, Bitmap bitmap) {
        String filename = "SM-Remote-" + new SimpleDateFormat("yyyyMMdd-HHmmss-SSS", Locale.US).format(new Date()) + ".png";
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ContentResolver resolver = game.getContentResolver();
            ContentValues values = new ContentValues();
            values.put(MediaStore.Images.Media.DISPLAY_NAME, filename);
            values.put(MediaStore.Images.Media.MIME_TYPE, "image/png");
            values.put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/SM Remote");
            values.put(MediaStore.Images.Media.IS_PENDING, 1);
            Uri uri = null;
            try {
                uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values);
                if (uri == null) {
                    return null;
                }
                try (OutputStream out = resolver.openOutputStream(uri)) {
                    if (out == null || !bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) {
                        resolver.delete(uri, null, null);
                        return null;
                    }
                }
                values.clear();
                values.put(MediaStore.Images.Media.IS_PENDING, 0);
                resolver.update(uri, values, null, null);
                return "相册 Pictures/SM Remote";
            } catch (IOException | RuntimeException e) {
                if (uri != null) {
                    try {
                        resolver.delete(uri, null, null);
                    } catch (RuntimeException ignored) {
                    }
                }
                return null;
            }
        }
        try {
            File base = game.getExternalFilesDir(Environment.DIRECTORY_PICTURES);
            if (base == null) {
                return null;
            }
            File dir = new File(base, "SM Remote");
            if (!dir.exists() && !dir.mkdirs()) {
                return null;
            }
            File outFile = new File(dir, filename);
            try (FileOutputStream out = new FileOutputStream(outFile)) {
                return bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
                        ? "应用图片目录 Pictures/SM Remote"
                        : null;
            }
        } catch (IOException | RuntimeException e) {
            return null;
        }
    }
}
