package com.limelight;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.widget.FrameLayout;
import android.widget.LinearLayout;

import com.limelight.nvstream.input.MouseButtonPacket;

/** Floating, draggable mouse click buttons and vertical scroll strip matching modern remote HUDs. */
final class NnMouseControls {
    private static final int ACCENT = 0xff3b7bf6;
    private static final int SURFACE_BG = 0xa620222a;
    private static final int SURFACE_PRESSED = 0xd9363a48;
    private static final int STROKE_COLOR = 0x55ffffff;

    private final Game game;
    private final FrameLayout root;
    private final LinearLayout container;
    private final MouseGlyphButton leftButton;
    private final MouseGlyphButton rightButton;
    private final ScrollStripView scrollStrip;
    private final DragHandleView dragHandle;

    private int heldButtons;
    private float offsetX;
    private float offsetY;
    private boolean userMoved;

    NnMouseControls(Game game, FrameLayout root) {
        this.game = game;
        this.root = root;

        container = new LinearLayout(game);
        container.setOrientation(LinearLayout.HORIZONTAL);
        container.setGravity(Gravity.BOTTOM | Gravity.END);
        container.setClipChildren(false);
        container.setClipToPadding(false);

        dragHandle = new DragHandleView(game);
        LinearLayout.LayoutParams gripParams = new LinearLayout.LayoutParams(dp(22), dp(54));
        gripParams.gravity = Gravity.CENTER_VERTICAL;
        gripParams.setMarginEnd(dp(4));
        container.addView(dragHandle, gripParams);

        leftButton = new MouseGlyphButton(game, true, MouseButtonPacket.BUTTON_LEFT, "鼠标左键");
        LinearLayout.LayoutParams leftParams = new LinearLayout.LayoutParams(dp(54), dp(54));
        leftParams.setMarginEnd(dp(10));
        container.addView(leftButton, leftParams);

        rightButton = new MouseGlyphButton(game, false, MouseButtonPacket.BUTTON_RIGHT, "鼠标右键");
        LinearLayout.LayoutParams rightParams = new LinearLayout.LayoutParams(dp(54), dp(54));
        rightParams.setMarginEnd(dp(10));
        container.addView(rightButton, rightParams);

        scrollStrip = new ScrollStripView(game);
        LinearLayout.LayoutParams scrollParams = new LinearLayout.LayoutParams(dp(34), dp(104));
        container.addView(scrollStrip, scrollParams);

        FrameLayout.LayoutParams rootParams = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM | Gravity.END
        );
        root.addView(container, rootParams);
    }

    View container() {
        return container;
    }

    void updateLayout(int dockLeft, int dockRight, int dockBottom, int railWidth, boolean dockExpanded,
                      boolean showMouseKeys, boolean showScrollStrip, boolean visible) {
        leftButton.setVisibility(showMouseKeys ? View.VISIBLE : View.GONE);
        rightButton.setVisibility(showMouseKeys ? View.VISIBLE : View.GONE);
        scrollStrip.setVisibility(showScrollStrip ? View.VISIBLE : View.GONE);
        boolean anyVisible = visible && (showMouseKeys || showScrollStrip);
        container.setVisibility(anyVisible ? View.VISIBLE : View.GONE);
        if (!anyVisible) {
            releaseAll();
            return;
        }
        if (!userMoved) {
            FrameLayout.LayoutParams params = (FrameLayout.LayoutParams) container.getLayoutParams();
            params.bottomMargin = dp(dockBottom + 12);
            params.rightMargin = dp((dockExpanded ? railWidth : 0) + dockRight + 14);
            container.setLayoutParams(params);
            container.setTranslationX(0f);
            container.setTranslationY(0f);
            offsetX = 0f;
            offsetY = 0f;
        } else if (container.getWidth() > 0 && root.getWidth() > 0) {
            clampTranslation();
        } else {
            container.post(this::clampTranslation);
        }
    }

    void releaseAll() {
        if ((heldButtons & (1 << MouseButtonPacket.BUTTON_LEFT)) != 0) {
            game.setSessionMouseButton(MouseButtonPacket.BUTTON_LEFT, false);
        }
        if ((heldButtons & (1 << MouseButtonPacket.BUTTON_RIGHT)) != 0) {
            game.setSessionMouseButton(MouseButtonPacket.BUTTON_RIGHT, false);
        }
        heldButtons = 0;
        leftButton.setActive(false);
        rightButton.setActive(false);
    }

    private void clampTranslation() {
        if (root.getWidth() <= 0 || root.getHeight() <= 0 || container.getWidth() <= 0 || container.getHeight() <= 0) {
            return;
        }
        FrameLayout.LayoutParams params = (FrameLayout.LayoutParams) container.getLayoutParams();
        int minX = -Math.max(0, root.getWidth() - params.rightMargin - container.getWidth());
        int maxX = Math.max(0, params.rightMargin - dp(6));
        int minY = -Math.max(0, root.getHeight() - params.bottomMargin - container.getHeight());
        int maxY = Math.max(0, params.bottomMargin - dp(6));
        offsetX = Math.max(minX, Math.min(maxX, offsetX));
        offsetY = Math.max(minY, Math.min(maxY, offsetY));
        container.setTranslationX(offsetX);
        container.setTranslationY(offsetY);
    }

    private int dp(int size) {
        return Math.round(size * game.getResources().getDisplayMetrics().density);
    }

    private float dpf(float size) {
        return size * game.getResources().getDisplayMetrics().density;
    }

    private final class DragHandleView extends View {
        private final Paint dotPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private float startX;
        private float startY;
        private float baseTx;
        private float baseTy;

        DragHandleView(Context context) {
            super(context);
            dotPaint.setColor(0x99ffffff);
            setContentDescription("拖动鼠标按键位置");
        }

        @Override
        protected void onDraw(Canvas canvas) {
            super.onDraw(canvas);
            float cx = getWidth() * 0.5f;
            float cy = getHeight() * 0.5f;
            float r = dpf(2f);
            float dx = dpf(3.5f);
            float dy = dpf(7f);
            for (int row = -1; row <= 1; row++) {
                canvas.drawCircle(cx - dx, cy + row * dy, r, dotPaint);
                canvas.drawCircle(cx + dx, cy + row * dy, r, dotPaint);
            }
        }

        @Override
        public boolean onTouchEvent(MotionEvent event) {
            switch (event.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    startX = event.getRawX();
                    startY = event.getRawY();
                    baseTx = offsetX;
                    baseTy = offsetY;
                    userMoved = true;
                    return true;
                case MotionEvent.ACTION_MOVE:
                    offsetX = baseTx + (event.getRawX() - startX);
                    offsetY = baseTy + (event.getRawY() - startY);
                    clampTranslation();
                    return true;
                default:
                    return true;
            }
        }
    }

    private final class MouseGlyphButton extends View {
        private final boolean isLeft;
        private final byte buttonCode;
        private final Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint accentPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint bodyPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private boolean active;

        MouseGlyphButton(Context context, boolean isLeft, byte buttonCode, String description) {
            super(context);
            this.isLeft = isLeft;
            this.buttonCode = buttonCode;
            setContentDescription(description);
            strokePaint.setStyle(Paint.Style.STROKE);
            strokePaint.setStrokeWidth(dp(1));
            strokePaint.setColor(STROKE_COLOR);
            accentPaint.setColor(ACCENT);
            bodyPaint.setColor(0xffe1e4ec);
        }

        void setActive(boolean active) {
            if (this.active != active) {
                this.active = active;
                invalidate();
            }
        }

        @Override
        protected void onDraw(Canvas canvas) {
            super.onDraw(canvas);
            float w = getWidth();
            float h = getHeight();
            float r = Math.min(w, h) * 0.5f;

            fillPaint.setColor(active ? SURFACE_PRESSED : SURFACE_BG);
            canvas.drawCircle(w * 0.5f, h * 0.5f, r - dp(1), fillPaint);
            canvas.drawCircle(w * 0.5f, h * 0.5f, r - dp(1), strokePaint);

            // Mouse silhouette centered inside the circular button.
            float mw = w * 0.44f;
            float mh = h * 0.56f;
            float mx = (w - mw) * 0.5f;
            float my = (h - mh) * 0.5f;
            RectF mouseRect = new RectF(mx, my, mx + mw, my + mh);

            bodyPaint.setColor(active ? 0xffffffff : 0xffd5dae3);
            canvas.drawRoundRect(mouseRect, mw * 0.46f, mw * 0.46f, bodyPaint);

            // Highlight either left or right upper half in blue.
            canvas.save();
            Path clip = new Path();
            clip.addRoundRect(mouseRect, mw * 0.46f, mw * 0.46f, Path.Direction.CW);
            canvas.clipPath(clip);
            RectF halfTop = isLeft
                    ? new RectF(mx, my, mx + mw * 0.5f, my + mh * 0.46f)
                    : new RectF(mx + mw * 0.5f, my, mx + mw, my + mh * 0.46f);
            accentPaint.setColor(active ? 0xff5a95ff : ACCENT);
            canvas.drawRect(halfTop, accentPaint);
            canvas.restore();

            // Divider lines on the mouse shell.
            Paint line = new Paint(Paint.ANTI_ALIAS_FLAG);
            line.setColor(0xff2b2e38);
            line.setStrokeWidth(Math.max(1.5f, dp(1)));
            canvas.drawLine(mx + mw * 0.5f, my, mx + mw * 0.5f, my + mh * 0.46f, line);
            canvas.drawLine(mx, my + mh * 0.46f, mx + mw, my + mh * 0.46f, line);
        }

        @Override
        public boolean onTouchEvent(MotionEvent event) {
            int mask = 1 << buttonCode;
            switch (event.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    heldButtons |= mask;
                    setActive(true);
                    game.setSessionMouseButton(buttonCode, true);
                    return true;
                case MotionEvent.ACTION_UP:
                case MotionEvent.ACTION_CANCEL:
                    if ((heldButtons & mask) != 0) {
                        game.setSessionMouseButton(buttonCode, false);
                    }
                    heldButtons &= ~mask;
                    setActive(false);
                    return true;
                default:
                    return true;
            }
        }
    }

    private final class ScrollStripView extends View {
        private final Paint bgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint pillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint glyphPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final float touchSlop;
        private float lastY;
        private float startY;
        private float accum;
        private boolean dragged;

        ScrollStripView(Context context) {
            super(context);
            touchSlop = ViewConfiguration.get(context).getScaledTouchSlop();
            bgPaint.setColor(SURFACE_BG);
            strokePaint.setStyle(Paint.Style.STROKE);
            strokePaint.setStrokeWidth(dp(1));
            strokePaint.setColor(STROKE_COLOR);
            pillPaint.setColor(0xffd5dae3);
            glyphPaint.setColor(ACCENT);
            setContentDescription("鼠标滚轮条");
        }

        @Override
        protected void onDraw(Canvas canvas) {
            super.onDraw(canvas);
            float w = getWidth();
            float h = getHeight();
            float radius = w * 0.48f;
            RectF outer = new RectF(dp(1), dp(1), w - dp(1), h - dp(1));
            canvas.drawRoundRect(outer, radius, radius, bgPaint);
            canvas.drawRoundRect(outer, radius, radius, strokePaint);

            float pad = dp(5);
            RectF inner = new RectF(pad, pad, w - pad, h - pad);
            canvas.drawRoundRect(inner, radius - dp(3), radius - dp(3), pillPaint);

            float cx = w * 0.5f;
            // Up triangle
            Path up = new Path();
            up.moveTo(cx, h * 0.22f);
            up.lineTo(cx - dp(4), h * 0.30f);
            up.lineTo(cx + dp(4), h * 0.30f);
            up.close();
            canvas.drawPath(up, glyphPaint);

            // Center dot
            canvas.drawCircle(cx, h * 0.50f, dp(3), glyphPaint);

            // Down triangle
            Path down = new Path();
            down.moveTo(cx, h * 0.78f);
            down.lineTo(cx - dp(4), h * 0.70f);
            down.lineTo(cx + dp(4), h * 0.70f);
            down.close();
            canvas.drawPath(down, glyphPaint);
        }

        @Override
        public boolean onTouchEvent(MotionEvent event) {
            switch (event.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    startY = lastY = event.getY();
                    accum = 0f;
                    dragged = false;
                    return true;
                case MotionEvent.ACTION_MOVE:
                    float dy = event.getY() - lastY;
                    lastY = event.getY();
                    if (!dragged && Math.abs(event.getY() - startY) > touchSlop) {
                        dragged = true;
                    }
                    if (dragged) {
                        // Invert sign so dragging up scrolls up smoothly.
                        float scaled = -dy * (3.5f / game.getResources().getDisplayMetrics().density);
                        accum += scaled;
                        int step = Math.round(accum);
                        if (step != 0) {
                            game.sendScrollDelta(step);
                            accum -= step;
                        }
                    }
                    return true;
                case MotionEvent.ACTION_UP:
                    if (!dragged) {
                        float y = event.getY();
                        if (y < getHeight() * 0.45f) {
                            game.sendScrollDelta(120);
                        } else if (y > getHeight() * 0.55f) {
                            game.sendScrollDelta(-120);
                        }
                    }
                    return true;
                default:
                    return true;
            }
        }
    }
}
