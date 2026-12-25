package com.limelight;

/** Standalone JVM regression checks; compile together with NnViewport.java. */
public final class NnViewportTest {
    public static void main(String[] args) {
        pinchUnderMovingFocus();
        letterboxAndCropBounds();
        trackpadInsideCrop();
        trackpadAtZoomedEdges();
        distinguishScrollTapAndLocalGestures();
    }

    private static void pinchUnderMovingFocus() {
        NnViewport v = new NnViewport(12, 2);
        v.layout(1200, 800, 1200, 600);
        v.begin(400, 360, 200);
        // One finger stays planted; this must not turn into a horizontal scroll.
        expect(v.move(500, 360, 400, false) == NnViewport.Gesture.PINCH);
        near(v.zoom, 2);
        near(v.streamX(500), 400);
        near(v.streamY(360), 260);
        v.positionPointer(500, 360);
        near(v.pointerX, 400f / 1200);
        near(v.pointerY, 260f / 600);
        v.move(450, 390, 500, false);
        near(v.screenX(), 450);
        near(v.screenY(), 390);
        expect(!v.finish(450, 390, 500, 120));
    }

    private static void letterboxAndCropBounds() {
        NnViewport v = new NnViewport(12, 2);
        v.layout(800, 1600, 800, 450);
        v.begin(400, 800, 100);
        v.move(400, 800, 200, true);
        v.finish(400, 800, 200, 80);
        v.begin(400, 800, 200);
        expect(v.move(1000, 100, 202, false) == NnViewport.Gesture.PAN);
        near(v.left, 0);
        near(v.top, 350);
        v.positionPointer(15, 50);
        near(v.pointerY, 0);
        v.move(-400, 900, 199, false);
        near(v.left, -800);
        near(v.top, 350);
        v.reset();
        near(v.left, 0);
        near(v.top, 575);
        near(v.zoom, 1);
        expect(v.move(50, 50, 500, false) == NnViewport.Gesture.IDLE);
    }

    private static void trackpadInsideCrop() {
        NnViewport v = new NnViewport(12, 2);
        v.layout(1000, 500, 1000, 500);
        v.positionPointer(40, 40);
        v.begin(500, 250, 100);
        v.move(500, 250, 300, false);
        // The previous cursor is outside this crop. Movement resumes in the visible area.
        v.movePointer(60, -30);
        near(v.screenX(), 560);
        near(v.screenY(), 220);
        near(v.pointerX, 0.52f);
        near(v.pointerY, 0.48f);
        v.movePointer(0.5f, 0.5f);
        near(v.screenX(), 560.5f);
        near(v.screenY(), 220.5f);
        v.movePointer(-800, 800);
        near(v.screenX(), 0);
        near(v.screenY(), 500);
        v.layout(500, 1000, 500, 280);
        near(v.zoom, 1);
        near(v.streamY(500), 140);
    }

    private static void trackpadAtZoomedEdges() {
        NnViewport v = new NnViewport(12, 2);
        for (int span = 120; span <= 240; span += 5) {
            v.layout(1920, 1080, 1920, 1080);
            v.begin(960, 540, 100);
            v.move(960, 540, span, false);
            v.finish(960, 540, span, 120);
            v.movePointer(-2000, -2000);
            v.movePointer(2, 3);
            near(v.screenX(), 2);
            near(v.screenY(), 3);
            v.movePointer(2000, 2000);
            v.movePointer(-2, -3);
            near(v.screenX(), 1918);
            near(v.screenY(), 1077);
        }
    }

    private static void distinguishScrollTapAndLocalGestures() {
        NnViewport v = new NnViewport(12, 2);
        v.layout(1000, 500, 1000, 500);
        v.begin(500, 250, 160);
        expect(v.move(502, 251, 158, false) == NnViewport.Gesture.PENDING);
        expect(v.finish(502, 251, 158, 120));
        v.begin(500, 250, 160);
        expect(!v.finish(500, 250, 160, 400));
        v.begin(500, 250, 160);
        expect(v.move(480, 285, 158, false) == NnViewport.Gesture.SCROLL);
        expect(v.scrollX == -40 && v.scrollY == 70);
        expect(!v.finish(500, 250, 160, 150));
        v.begin(500, 250, 160);
        expect(v.move(480, 285, 158, true) == NnViewport.Gesture.PAN);
        expect(v.move(480, 285, 320, true) == NnViewport.Gesture.PINCH);
        near(v.zoom, 2);
        v.move(480, 285, 0, true);
        near(v.zoom, 1);
        v.cancel();
        expect(!v.finish(500, 250, 160, 100));
    }

    private static void expect(boolean value) {
        if (!value) throw new AssertionError();
    }

    private static void near(float actual, float expected) {
        if (!(Math.abs(actual - expected) < 0.001f)) throw new AssertionError(actual + " != " + expected);
    }
}
