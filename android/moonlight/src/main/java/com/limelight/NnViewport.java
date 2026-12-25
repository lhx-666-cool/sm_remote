package com.limelight;

/** Geometry in the unscaled, full-window touch plane. Only the video is transformed. */
final class NnViewport {
    enum Gesture { IDLE, PENDING, SCROLL, PAN, PINCH }

    private static final float MAX_ZOOM = 6f;
    private static final int TAP_MS = 250;
    private final float slop;
    private final float scrollFactor;
    private int frameWidth, frameHeight, videoWidth, videoHeight;
    private Gesture gesture = Gesture.IDLE;
    private float focusX, focusY, span;

    float zoom = 1f;
    float left, top;
    int scrollX, scrollY;
    // Fractions of the full video, not of the currently visible crop.
    float pointerX = 0.5f, pointerY = 0.5f;

    NnViewport(float slop, float density) {
        this.slop = slop;
        scrollFactor = 4f / density;
    }

    void layout(int frameWidth, int frameHeight, int videoWidth, int videoHeight) {
        this.frameWidth = frameWidth;
        this.frameHeight = frameHeight;
        this.videoWidth = videoWidth;
        this.videoHeight = videoHeight;
        reset();
    }

    void reset() {
        cancel();
        zoom = 1f;
        left = (frameWidth - videoWidth) / 2f;
        top = (frameHeight - videoHeight) / 2f;
    }

    void cancel() {
        gesture = Gesture.IDLE;
    }

    boolean pending() {
        return gesture == Gesture.PENDING;
    }

    void begin(float x, float y, float span) {
        focusX = x;
        focusY = y;
        this.span = span;
        gesture = Gesture.PENDING;
    }

    boolean finish(float x, float y, float span, long durationMs) {
        boolean tap = pending() && durationMs <= TAP_MS && Math.hypot(x - focusX, y - focusY) <= slop
                && Math.abs(span - this.span) <= slop;
        if (gesture == Gesture.PINCH && zoom < 1.03f) reset();
        cancel();
        return tap;
    }

    Gesture move(float x, float y, float newSpan, boolean viewOnly) {
        if (gesture == Gesture.IDLE) return gesture;
        float dx = x - focusX;
        float dy = y - focusY;
        float spread = Math.abs(newSpan - span);
        if (pending()) {
            double travel = Math.hypot(dx, dy);
            if (Math.max(travel, spread) < slop) return gesture;
            // Compare the full span delta: one finger can stay still during a pinch.
            if (spread >= travel) gesture = Gesture.PINCH;
            else gesture = zoom > 1f || viewOnly ? Gesture.PAN : Gesture.SCROLL;
        }
        if (gesture == Gesture.SCROLL) {
            scrollX = Math.round(dx * scrollFactor);
            scrollY = Math.round(dy * scrollFactor);
            if (scrollX != 0) focusX = x;
            if (scrollY != 0) focusY = y;
            return gesture;
        }

        // A two-finger pan can turn into a pinch, without zoom jitter during a parallel drag.
        if (gesture == Gesture.PAN && spread >= slop) gesture = Gesture.PINCH;
        float oldZoom = zoom;
        if (gesture == Gesture.PINCH) {
            zoom = clamp(zoom * Math.max(slop, newSpan) / Math.max(slop, span), 1f, MAX_ZOOM);
            span = newSpan;
        }
        // Keep the same video point under the moving midpoint unless an edge intervenes.
        left = origin(x - (focusX - left) * zoom / oldZoom, frameWidth, videoWidth * zoom);
        top = origin(y - (focusY - top) * zoom / oldZoom, frameHeight, videoHeight * zoom);
        focusX = x;
        focusY = y;
        return gesture;
    }

    private static float origin(float value, int frame, float video) {
        return video <= frame ? (frame - video) / 2f : clamp(value, frame - video, 0);
    }

    private static float clamp(float value, float min, float max) {
        return Math.max(min, Math.min(max, value));
    }

    float streamX(float x) { return (x - left) / zoom; }
    float streamY(float y) { return (y - top) / zoom; }
    float screenX() { return left + pointerX * videoWidth * zoom; }
    float screenY() { return top + pointerY * videoHeight * zoom; }

    void positionPointer(float x, float y) {
        pointerX = clamp(streamX(x) / videoWidth, 0, 1);
        pointerY = clamp(streamY(y) / videoHeight, 0, 1);
    }

    void movePointer(float dx, float dy) {
        float x = screenX();
        float y = screenY();
        // A pan can leave the pointer outside the crop. Ignore subpixel round-off
        // from converting an edge position to video fractions and back.
        if (Math.round(x) < 0 || Math.round(x) > frameWidth ||
                Math.round(y) < 0 || Math.round(y) > frameHeight) {
            x = frameWidth * 0.5f;
            y = frameHeight * 0.5f;
        }
        positionPointer(clamp(x + dx, 0, frameWidth), clamp(y + dy, 0, frameHeight));
    }
}
