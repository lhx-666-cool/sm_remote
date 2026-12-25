package com.limelight;

import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.widget.FrameLayout;

import com.limelight.nvstream.NvConnection;
import com.limelight.ui.StreamView;

/** Applies the video transform and draws a screen-sized cursor above the decoder surface. */
final class NnStreamViewport extends View {
    // Moonlight transmits reference dimensions minus one, using signed 16-bit coordinates.
    private static final short REFERENCE = Short.MAX_VALUE;
    private static final int POINTER_TIMEOUT_MS = 1800;
    private final StreamView stream;
    private final NvConnection conn;
    final NnViewport geometry;
    private final float density;
    private final Path arrow = new Path();
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private long hideAt;
    private final Runnable expirePointer = new Runnable() {
        @Override
        public void run() {
            long remaining = hideAt - SystemClock.uptimeMillis();
            if (remaining > 0) postDelayed(this, remaining);
            else setVisibility(INVISIBLE);
        }
    };

    NnStreamViewport(StreamView stream, NvConnection conn) {
        super(stream.getContext());
        this.stream = stream;
        this.conn = conn;
        density = getResources().getDisplayMetrics().density;
        geometry = new NnViewport(ViewConfiguration.get(getContext()).getScaledTouchSlop() * 2, density);
        FrameLayout frame = (FrameLayout) stream.getParent();
        stream.setPivotX(0);
        stream.setPivotY(0);
        stream.addOnLayoutChangeListener((v, l, t, r, b, oldL, oldT, oldR, oldB) -> {
            if (l == oldL && t == oldT && r == oldR && b == oldB) return;
            geometry.layout(frame.getWidth(), frame.getHeight(), r - l, b - t);
            applyTransform();
        });

        arrow.moveTo(2, 2);
        arrow.lineTo(2, 23);
        arrow.lineTo(8, 18);
        arrow.lineTo(13, 28);
        arrow.lineTo(18, 25.5f);
        arrow.lineTo(13, 16);
        arrow.lineTo(21, 16);
        arrow.close();
        paint.setStrokeJoin(Paint.Join.ROUND);
        paint.setStrokeWidth(3f);
        setPivotX(2 * density);
        setPivotY(2 * density);
        setVisibility(INVISIBLE);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        int size = Math.round(30 * density);
        frame.addView(this, new FrameLayout.LayoutParams(size, size, Gravity.LEFT | Gravity.TOP));
    }

    private void applyTransform() {
        stream.setScaleX(geometry.zoom);
        stream.setScaleY(geometry.zoom);
        stream.setTranslationX(geometry.left - stream.getLeft());
        stream.setTranslationY(geometry.top - stream.getTop());
        hidePointer();
    }

    void resetZoom() {
        geometry.reset();
        applyTransform();
    }

    /** Returns true only for a remote right-click gesture. */
    boolean handleTwoFingerMotion(MotionEvent event, boolean viewOnly) {
        float x = (event.getX(0) + event.getX(1)) * 0.5f;
        float y = (event.getY(0) + event.getY(1)) * 0.5f;
        float span = (float) Math.hypot(event.getX(0) - event.getX(1), event.getY(0) - event.getY(1));
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_POINTER_DOWN:
                geometry.begin(x, y, span);
                break;
            case MotionEvent.ACTION_MOVE:
                NnViewport.Gesture gesture = geometry.move(x, y, span, viewOnly);
                if (gesture == NnViewport.Gesture.PINCH || gesture == NnViewport.Gesture.PAN) {
                    applyTransform();
                } else if (gesture == NnViewport.Gesture.SCROLL && !viewOnly) {
                    if (geometry.scrollX != 0) conn.sendMouseHighResHScroll((short) geometry.scrollX);
                    if (geometry.scrollY != 0) conn.sendMouseHighResScroll((short) geometry.scrollY);
                }
                break;
            case MotionEvent.ACTION_POINTER_UP:
                float zoom = geometry.zoom;
                boolean tap = geometry.finish(x, y, span, event.getEventTime() - event.getDownTime());
                if (geometry.zoom != zoom) applyTransform();
                return tap && !viewOnly;
        }
        return false;
    }

    void positionPointer(float x, float y) {
        geometry.positionPointer(x, y);
        sendPointer();
    }

    void movePointer(float dx, float dy) {
        geometry.movePointer(dx, dy);
        sendPointer();
    }

    private void sendPointer() {
        // Both touch modes command the same absolute point we draw. Never extrapolate
        // host-accelerated relative events or assume the host cursor starts at center.
        conn.sendMousePosition((short) Math.round(geometry.pointerX * (REFERENCE - 1)),
                (short) Math.round(geometry.pointerY * (REFERENCE - 1)), REFERENCE, REFERENCE);
        float x = geometry.screenX();
        float y = geometry.screenY();
        setX(x - getPivotX());
        setY(y - getPivotY());
        setScaleX(x + getWidth() > ((View) getParent()).getWidth() ? -1 : 1);
        setScaleY(y + getHeight() > ((View) getParent()).getHeight() ? -1 : 1);
        hideAt = SystemClock.uptimeMillis() + POINTER_TIMEOUT_MS;
        if (getVisibility() != VISIBLE) {
            setVisibility(VISIBLE);
            postDelayed(expirePointer, POINTER_TIMEOUT_MS);
        }
    }

    void hidePointer() {
        if (getVisibility() == VISIBLE) {
            removeCallbacks(expirePointer);
            setVisibility(INVISIBLE);
        }
    }

    @Override
    protected void onDraw(Canvas canvas) {
        canvas.scale(density, density);
        paint.setStyle(Paint.Style.STROKE);
        paint.setColor(0xff14203a);
        canvas.drawPath(arrow, paint);
        paint.setStyle(Paint.Style.FILL);
        paint.setColor(0xffffffff);
        canvas.drawPath(arrow, paint);
    }
}
