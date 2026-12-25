package com.limelight;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.hardware.usb.UsbDevice;
import android.hardware.usb.UsbManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.view.Gravity;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.Toast;

import com.limelight.binding.input.driver.UsbDriverService;
import com.limelight.nvstream.input.KeyboardPacket;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;

/** Session controls and HUD attached above the native video surface. */
final class NnSessionOverlay {
    private static final int DRAWER_BG = 0xff1c1c22;
    private static final int CARD_BG = 0xff2b2b33;
    private static final int CONTROL_BG = 0xff383842;
    private static final int INK = 0xfff5f6fa;
    private static final int SUBTLE = 0xffa4a7b3;
    private static final int ACCENT = 0xff3b7bf6;
    private static final int DANGER = 0xffff7a80;
    private static final int GOOD = 0xff49df88;
    private static final int MATCH = ViewGroup.LayoutParams.MATCH_PARENT;
    private static final int WRAP = ViewGroup.LayoutParams.WRAP_CONTENT;

    private final Game game;
    private final FrameLayout root;
    private final LinearLayout dock;
    private final TextView launcher;
    private final TextView hudView;
    private final NnMouseControls mouseControls;
    private final NnSessionTool privacy, clipboardSync;
    private final FrameLayout drawer;
    private final NnKeyboard keyboard;
    private final View scrim;
    private final Handler timerHandler = new Handler(Looper.getMainLooper());
    private final Runnable timerTick = new Runnable() {
        @Override
        public void run() {
            if (!disposed && hudVisible) {
                refreshHudText();
                timerHandler.postDelayed(this, 1000);
            }
        }
    };

    private boolean panelOpen;
    private boolean expanded = true;
    private boolean railViewing;
    private boolean disposed;
    private boolean hudVisible;
    private ScrollView drawerScroll;
    private String lastPerfText = "";
    private int dockBottom = 10;
    private int dockLeft = 10;
    private int dockRight = 10;
    private int dockTop;
    private float handleTy;

    NnSessionOverlay(Game game, FrameLayout parent) {
        this.game = game;
        parent.setMotionEventSplittingEnabled(true);

        root = new FrameLayout(game);
        privacy = new NnSessionTool(game, root, NnSessionTool.PRIVACY, this::refreshSecurity);
        clipboardSync = new NnSessionTool(game, root, NnSessionTool.CLIPBOARD, this::refreshSecurity);
        root.setMotionEventSplittingEnabled(true);
        root.setVisibility(View.GONE);
        parent.addView(root, new FrameLayout.LayoutParams(MATCH, MATCH));

        hudView = new TextView(game);
        hudView.setTextColor(0xfff0f2f8);
        hudView.setTextSize(11);
        hudView.setTypeface(Typeface.MONOSPACE);
        hudView.setPadding(dp(10), dp(7), dp(10), dp(7));
        hudView.setBackground(shape(0xa612141b, 0x33ffffff, 10));
        hudView.setVisibility(View.GONE);
        root.addView(hudView, new FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP | Gravity.START));

        scrim = new View(game);
        scrim.setBackgroundColor(0x55000000);
        scrim.setOnClickListener(v -> closePanel());
        root.addView(scrim, new FrameLayout.LayoutParams(MATCH, MATCH));

        drawer = new FrameLayout(game);
        drawer.setBackgroundColor(DRAWER_BG);
        drawer.setClickable(true);
        drawer.setElevation(dp(6));
        root.addView(drawer);

        dock = column();
        dock.setBackgroundColor(0xd0141418);
        dock.setElevation(dp(7));
        dock.setClickable(true);
        root.addView(dock);

        launcher = new TextView(game);
        launcher.setText("‹");
        launcher.setTextColor(INK);
        launcher.setTextSize(22);
        launcher.setGravity(Gravity.CENTER);
        launcher.setBackground(shape(0xb81a1c24, 0x44ffffff, 18));
        launcher.setContentDescription("展开工具栏");
        setupHandleTouch(launcher);
        root.addView(launcher);

        keyboard = new NnKeyboard(game, root);
        keyboard.setOnVisibilityChanged(this::render);

        mouseControls = new NnMouseControls(game, root);

        root.setOnApplyWindowInsetsListener((view, insets) -> {
            dockBottom = 10;
            dockLeft = 10;
            dockRight = 10;
            dockTop = 0;
            if (Build.VERSION.SDK_INT >= 28 && insets.getDisplayCutout() != null) {
                dockBottom += pxToDp(insets.getDisplayCutout().getSafeInsetBottom());
                dockLeft += pxToDp(insets.getDisplayCutout().getSafeInsetLeft());
                dockRight += pxToDp(insets.getDisplayCutout().getSafeInsetRight());
                dockTop += pxToDp(insets.getDisplayCutout().getSafeInsetTop());
            }
            positionDock();
            return insets;
        });
        positionDock();
        root.requestApplyInsets();
        render();
        root.addOnLayoutChangeListener((view, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom) -> {
            if (right - left != oldRight - oldLeft || bottom - top != oldBottom - oldTop) {
                positionDock();
            }
        });
    }

    private void setupHandleTouch(TextView handle) {
        final float slop = ViewConfiguration.get(game).getScaledTouchSlop();
        final float[] downY = {0f};
        final float[] baseTy = {0f};
        final boolean[] moved = {false};
        handle.setOnTouchListener((v, event) -> {
            switch (event.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    downY[0] = event.getRawY();
                    baseTy[0] = handleTy;
                    moved[0] = false;
                    return true;
                case MotionEvent.ACTION_MOVE:
                    float dy = event.getRawY() - downY[0];
                    if (!moved[0] && Math.abs(dy) > slop) {
                        moved[0] = true;
                    }
                    if (moved[0]) {
                        int maxOffset = Math.max(0, root.getHeight() / 2 - dp(40));
                        handleTy = Math.max(-maxOffset, Math.min(maxOffset, baseTy[0] + dy));
                        handle.setTranslationY(handleTy);
                    }
                    return true;
                case MotionEvent.ACTION_UP:
                    if (!moved[0]) {
                        setExpanded(true);
                    }
                    return true;
                default:
                    return false;
            }
        });
    }

    void setVisible(boolean visible) {
        if (disposed) {
            return;
        }
        if (!visible) {
            mouseControls.releaseAll();
            keyboard.hide();
            closePanel();
            timerHandler.removeCallbacks(timerTick);
        } else if (hudVisible) {
            timerHandler.removeCallbacks(timerTick);
            timerHandler.post(timerTick);
        }
        root.setVisibility(visible ? View.VISIBLE : View.GONE);
    }

    void setHudVisible(boolean visible) {
        hudVisible = visible;
        hudView.setVisibility(visible && !disposed ? View.VISIBLE : View.GONE);
        timerHandler.removeCallbacks(timerTick);
        if (visible && !disposed && root.getVisibility() == View.VISIBLE) {
            refreshHudText();
            timerHandler.postDelayed(timerTick, 1000);
        }
    }

    void updatePerfStats(String raw) {
        lastPerfText = raw == null ? "" : raw.trim();
        if (hudVisible && !disposed) {
            refreshHudText();
        }
    }

    private void refreshHudText() {
        long secs = game.sessionElapsedSeconds();
        long h = secs / 3600;
        long m = (secs % 3600) / 60;
        long s = secs % 60;
        String duration = String.format(Locale.US, "%02d:%02d:%02d", h, m, s);
        NnStreamSettings cfg = game.streamSettings();
        String header = duration + " · " + cfg.width() + "×" + cfg.height();
        if (lastPerfText.isEmpty()) {
            hudView.setText(header + "\n" + cfg.fps() + "fps · " + (cfg.bitrate() / 1000) + "Mbps");
        } else {
            hudView.setText(header + "\n" + lastPerfText);
        }
    }

    void bringToFront() {
        if (!disposed) {
            root.bringToFront();
        }
    }

    void dispose() {
        disposed = true;
        privacy.stop();
        clipboardSync.stop();
        timerHandler.removeCallbacksAndMessages(null);
        mouseControls.releaseAll();
        keyboard.hide();
        root.setVisibility(View.GONE);
    }

    boolean closeDock() {
        if (keyboard.isShown()) {
            keyboard.hide();
            return true;
        }
        if (panelOpen) {
            closePanel();
            return true;
        }
        if (!expanded || disposed) return false;
        setExpanded(false);
        return true;
    }

    void toggleDock() {
        if (!disposed && root.getVisibility() == View.VISIBLE && !panelOpen) {
            if (keyboard.isShown()) keyboard.hide();
            else setExpanded(!expanded);
        }
    }

    private int dp(int size) {
        return Math.round(size * game.getResources().getDisplayMetrics().density);
    }

    private int pxToDp(int pixels) {
        return (int) Math.ceil(pixels / game.getResources().getDisplayMetrics().density);
    }

    private void positionDock() {
        int railWidth = 64;
        int available = root.getWidth() - dp(railWidth + dockRight + dockLeft);
        int width = available > 0 ? Math.min(dp(336), available) : dp(292);

        FrameLayout.LayoutParams hudParams = (FrameLayout.LayoutParams) hudView.getLayoutParams();
        hudParams.leftMargin = dp(dockLeft + 4);
        hudParams.topMargin = dp(dockTop + 10);
        hudView.setLayoutParams(hudParams);

        FrameLayout.LayoutParams rail = new FrameLayout.LayoutParams(dp(railWidth + dockRight), MATCH, Gravity.END);
        dock.setLayoutParams(rail);
        dock.setPadding(0, dp(dockTop + 4), dp(dockRight), dp(dockBottom));

        FrameLayout.LayoutParams panel = new FrameLayout.LayoutParams(width, MATCH, Gravity.END);
        panel.rightMargin = dp(railWidth + dockRight);
        drawer.setLayoutParams(panel);
        drawer.setPadding(0, dp(dockTop), 0, dp(dockBottom));

        FrameLayout.LayoutParams handle = new FrameLayout.LayoutParams(dp(34), dp(58), Gravity.END | Gravity.CENTER_VERTICAL);
        handle.rightMargin = dp(dockRight);
        launcher.setLayoutParams(handle);
        if (root.getHeight() > 0) {
            int maxOffset = Math.max(0, root.getHeight() / 2 - dp(40));
            handleTy = Math.max(-maxOffset, Math.min(maxOffset, handleTy));
            launcher.setTranslationY(handleTy);
        }

        renderMouseControls();
    }

    private void renderMouseControls() {
        boolean visible = !panelOpen && !keyboard.isShown() && !game.isViewOnly();
        mouseControls.updateLayout(
                dockLeft,
                dockRight,
                dockBottom,
                64,
                expanded,
                game.isMouseKeysEnabled(),
                game.isScrollStripEnabled(),
                visible
        );
    }

    private void setExpanded(boolean expanded) {
        this.expanded = expanded;
        if (!expanded) closePanel();
        positionDock();
        render();
    }

    private void render() {
        if (disposed) return;
        if (game.isViewOnly()) {
            privacy.stop();
            clipboardSync.stop();
        }
        boolean typing = keyboard.isShown();
        launcher.setVisibility(expanded || typing ? View.GONE : View.VISIBLE);
        dock.setVisibility(expanded && !typing ? View.VISIBLE : View.GONE);
        drawer.setVisibility(panelOpen ? View.VISIBLE : View.GONE);
        scrim.setVisibility(panelOpen ? View.VISIBLE : View.GONE);
        renderMouseControls();
        if (!expanded || typing) return;
        boolean viewing = game.isViewOnly();
        if (dock.getChildCount() != 0 && railViewing == viewing) return;
        railViewing = viewing;
        dock.removeAllViews();
        dockButton("操作", "controls", this::actions);
        if (!viewing) dockButton("键盘", "keyboard", () -> finishAction(keyboard::show));
        if (!viewing) dockButton("显示桌面", "desktop", this::desktop);
        if (!viewing) dockButton("所有窗口", "windows", () -> finishAction(() -> game.showAllWindows(false)));
        dockButton("显示器", "displays", this::displays);
        dockButton("收起", "chevron", () -> setExpanded(false));
    }

    private void dockButton(String label, String glyph, Runnable action) {
        LinearLayout item = column();
        item.setGravity(Gravity.CENTER);
        item.setContentDescription(label);
        item.setFocusable(true);
        item.setBackground(new RippleDrawable(ColorStateList.valueOf(0x33ffffff), null, shape(0xffffffff, 0, 0)));
        item.setOnClickListener(v -> action.run());
        item.addView(new NnRailIcon(game, glyph), new LinearLayout.LayoutParams(dp(23), dp(22)));
        TextView caption = text(label, SUBTLE, 10);
        caption.setGravity(Gravity.CENTER);
        caption.setPadding(0, dp(3), 0, 0);
        caption.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        item.addView(caption);
        dock.addView(item, new LinearLayout.LayoutParams(MATCH, 0, 1f));
    }

    private void closePanel() {
        if (panelOpen) {
            hidePanelInput();
            panelOpen = false;
            drawerScroll = null;
            drawer.removeAllViews();
            game.setOverlayInput(false);
            render();
        }
    }

    private void actions() {
        actions(false);
    }

    private void actions(boolean keepScroll) {
        LinearLayout body = sheet("操作", "", keepScroll);
        // Top connection summary banner.
        LinearLayout statusBanner = new LinearLayout(game);
        statusBanner.setOrientation(LinearLayout.HORIZONTAL);
        statusBanner.setGravity(Gravity.CENTER_VERTICAL);
        statusBanner.setPadding(dp(12), dp(8), dp(12), dp(8));
        statusBanner.setBackground(shape(0xff262933, 0xff363b49, 10));
        View dot = new View(game);
        dot.setBackground(shape(game.isViewOnly() ? 0xffffcf84 : GOOD, 0, 6));
        statusBanner.addView(dot, new LinearLayout.LayoutParams(dp(7), dp(7)));
        TextView statusText = text(
                (game.isViewOnly() ? "仅观看模式" : "控制中") + "  ·  " + game.streamSettings().summary(),
                INK,
                11.5f
        );
        statusText.setPadding(dp(8), 0, 0, 0);
        statusBanner.addView(statusText, new LinearLayout.LayoutParams(0, WRAP, 1f));
        row(body, statusBanner);

        // Horizontal scrollable quick tiles (Screenshots 4 & 5).
        HorizontalScrollView hScroll = new HorizontalScrollView(game);
        hScroll.setHorizontalScrollBarEnabled(false);
        LinearLayout shortcuts = new LinearLayout(game);
        shortcuts.setOrientation(LinearLayout.HORIZONTAL);
        hScroll.addView(shortcuts);
        shortcutTile(shortcuts, "退出远程", "exit", false, true, this::confirmDisconnect);
        shortcutTile(shortcuts, "旋转屏幕", "rotate", game.isPortraitRequested(), false,
                () -> finishAction(() -> game.setPortrait(!game.isPortraitRequested())));
        shortcutTile(shortcuts, game.isLocalMute() ? "已静音" : "声音", "sound", !game.isLocalMute(), false, () -> {
            game.setLocalMute(!game.isLocalMute());
            actions(true);
        });
        shortcutTile(shortcuts, game.isViewOnly() ? "恢复控制" : "仅观看", "eye", game.isViewOnly(), false, () -> {
            game.setViewOnly(!game.isViewOnly());
            actions(true);
        });
        if (game.supportsSessionPip()) {
            shortcutTile(shortcuts, "小窗模式", "displays", false, false, () -> finishAction(game::showSessionPip));
        }
        shortcutTile(shortcuts, game.isStretchVideo() ? "适应屏幕" : "全屏窗口", "stretch", game.isStretchVideo(), false, () -> {
            game.setStretchVideo(!game.isStretchVideo());
            actions(true);
        });
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            shortcutTile(shortcuts, "截屏保存", "screenshot", false, false, () -> finishAction(game::captureScreenshot));
        }
        row(body, hScroll);

        // Virtual gamepad card (like "启用按键映射").
        LinearLayout padCard = card();
        toggleRow(padCard, "启用虚拟手柄", "在画面上显示屏幕游戏手柄",
                game::isVirtualControllerEnabled, game::setVirtualControllerEnabled);
        row(body, padCard);

        // Touch mode & mouse bar card.
        LinearLayout touchCard = card();
        segments(touchCard, new String[]{"屏幕触控", "鼠标指针"}, game.isTrackpad() ? 1 : 0,
                choice -> {
                    game.setTrackpad(choice == 1);
                    actions(true);
                });
        String gestures = "双指捏合缩放本机画面，放大后双指拖动画面。";
        if (!game.isViewOnly()) {
            gestures += "\n双指轻点右键，原始大小时双指滑动滚动，放大后可用滚轮条。";
            if (game.isTrackpad()) gestures += "\n触控板：轻点左键，轻点后按住或长按拖动。";
        }
        TextView hint = text(gestures, SUBTLE, 11.5f);
        hint.setPadding(dp(2), dp(6), dp(2), dp(4));
        touchCard.addView(hint);
        if (game.getVideoZoom() > 1f) {
            addButton(touchCard, "还原画面（当前 " + Math.round(game.getVideoZoom() * 100) + "%）",
                    () -> finishAction(game::resetVideoZoom));
        }
        toggleRow(touchCard, "显示鼠标按键", null, game::isMouseKeysEnabled, game::setMouseKeys);
        toggleRow(touchCard, "显示滚轮条", null, game::isScrollStripEnabled, game::setScrollStripEnabled);
        if (game.isTrackpad()) {
            TextView speedLabel = text("指针移动速度", SUBTLE, 12);
            speedLabel.setPadding(dp(2), dp(6), 0, dp(4));
            touchCard.addView(speedLabel);
            float[] speeds = {0.6f, 1.0f, 1.5f};
            int speedIdx = 1;
            float cur = game.getPointerSpeed();
            if (cur < 0.8f) speedIdx = 0;
            else if (cur > 1.25f) speedIdx = 2;
            segments(touchCard, new String[]{"精细 · 慢", "标准", "快速"}, speedIdx,
                    idx -> game.setPointerSpeed(speeds[idx]));
        }
        row(body, touchCard);

        // Sub-page navigation cards.
        navCard(body, "displays", "显示与画质", game.streamSettings().summary(), this::displays);
        navCard(body, "shortcuts", "快捷组合键", "Win+D · Alt+Tab · Ctrl+Alt+Del · F1~F12", this::shortcutsPanel);
        navCard(body, "shield", "安全与声音", game.streamSettings().hostAudio() ? "被控端同步发声" : "被控端静音运行", this::securityPanel);
        navCard(body, "usb", "外设管理", "手柄 · 键盘 · 鼠标 · USB 驱动", this::peripherals);
    }

    private void displays() {
        LinearLayout body = sheet("显示与画质", "");
        NnStreamSettings current = game.streamSettings();
        int[] resolution = {current.width(), current.height()};
        int[] fps = {current.fps()};
        int[] bitrateVal = {current.bitrate()};
        boolean[] customBitrate = {Arrays.binarySearch(new int[]{4000, 8000, 14000, 30000}, current.bitrate()) < 0};
        EditText bitrateInput = number("码率 kbps", current.bitrate());

        // Card 1: FPS & Bitrate (Screenshots 6 & 7).
        LinearLayout qualityCard = card();
        row(qualityCard, text("帧率", SUBTLE, 12));
        int[] rates = {30, 60, 90, 120, 144};
        int currentRate = Arrays.binarySearch(rates, current.fps());
        segments(qualityCard, new String[]{"30帧", "60帧", "90帧", "120帧", "144帧"}, currentRate,
                index -> fps[0] = rates[index]);

        View spacer = new View(game);
        qualityCard.addView(spacer, new LinearLayout.LayoutParams(MATCH, dp(8)));

        LinearLayout presetBox = column();
        LinearLayout customBox = column();
        boolean[] syncingBitrate = {false};
        TextView customSummary = text(String.format(Locale.US, "目标码率：%.1f Mbps", bitrateVal[0] / 1000.0), INK, 13);
        SeekBar slider = new SeekBar(game);
        int[] bitrates = {4000, 8000, 14000, 30000};
        int currentPreset = Arrays.binarySearch(bitrates, current.bitrate());
        int[] selectedPreset = {currentPreset >= 0 ? currentPreset : 1};
        segments(presetBox, new String[]{"流畅\n4M", "高清\n8M", "超清\n14M", "原画\n30M"}, selectedPreset[0], index -> {
            selectedPreset[0] = index;
            int kbps = bitrates[index];
            bitrateVal[0] = kbps;
            syncingBitrate[0] = true;
            bitrateInput.setText(String.valueOf(kbps));
            syncingBitrate[0] = false;
            slider.setProgress(Math.max(0, Math.min(149, (kbps / 1000) - 1)));
            customSummary.setText(String.format(Locale.US, "目标码率：%.1f Mbps", kbps / 1000.0));
        });

        customSummary.setPadding(0, dp(4), 0, dp(4));
        customBox.addView(customSummary);
        slider.setMax(149);
        slider.setProgress(Math.max(0, Math.min(149, (bitrateVal[0] / 1000) - 1)));
        slider.getProgressDrawable().setTint(ACCENT);
        slider.getThumb().setTint(INK);
        slider.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar seekBar, int progress, boolean fromUser) {
                if (fromUser) {
                    int kbps = (progress + 1) * 1000;
                    bitrateVal[0] = kbps;
                    syncingBitrate[0] = true;
                    bitrateInput.setText(String.valueOf(kbps));
                    syncingBitrate[0] = false;
                    customSummary.setText(String.format(Locale.US, "目标码率：%.1f Mbps", kbps / 1000.0));
                }
            }

            @Override
            public void onStartTrackingTouch(SeekBar seekBar) {}

            @Override
            public void onStopTrackingTouch(SeekBar seekBar) {}
        });
        customBox.addView(slider, new LinearLayout.LayoutParams(MATCH, WRAP));
        customBox.addView(bitrateInput, new LinearLayout.LayoutParams(MATCH, WRAP));
        bitrateInput.addTextChangedListener(new android.text.TextWatcher() {
            @Override
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {}

            @Override
            public void onTextChanged(CharSequence s, int start, int before, int count) {}

            @Override
            public void afterTextChanged(android.text.Editable s) {
                int parsed = value(bitrateInput);
                if (parsed >= 1000 && parsed <= 150000) {
                    bitrateVal[0] = parsed;
                    customSummary.setText(String.format(Locale.US, "目标码率：%.1f Mbps", parsed / 1000.0));
                    if (!syncingBitrate[0]) {
                        slider.setProgress(Math.max(0, Math.min(149, Math.round(parsed / 1000f) - 1)));
                    }
                }
            }
        });

        segments(qualityCard, new String[]{"预设画质", "自定义码率"}, customBitrate[0] ? 1 : 0, idx -> {
            customBitrate[0] = idx == 1;
            if (idx == 0) {
                int kbps = bitrates[selectedPreset[0]];
                bitrateVal[0] = kbps;
                syncingBitrate[0] = true;
                bitrateInput.setText(String.valueOf(kbps));
                syncingBitrate[0] = false;
                slider.setProgress(Math.max(0, Math.min(149, (kbps / 1000) - 1)));
                customSummary.setText(String.format(Locale.US, "目标码率：%.1f Mbps", kbps / 1000.0));
            }
            presetBox.setVisibility(idx == 0 ? View.VISIBLE : View.GONE);
            customBox.setVisibility(idx == 1 ? View.VISIBLE : View.GONE);
        });
        presetBox.setVisibility(customBitrate[0] ? View.GONE : View.VISIBLE);
        customBox.setVisibility(customBitrate[0] ? View.VISIBLE : View.GONE);
        qualityCard.addView(presetBox);
        qualityCard.addView(customBox);
        row(body, qualityCard);

        // Card 2: Multi-display, Resolution & Scaling.
        LinearLayout displayCard = card();
        row(displayCard, text("多显示屏与画面 · 当前 " + current.width() + " × " + current.height(), SUBTLE, 12));
        int[][] sizes = {{1280, 720}, {1920, 1080}, {2560, 1440}, {3840, 2160}};
        int currentSize = -1;
        for (int index = 0; index < sizes.length; index++) {
            if (sizes[index][0] == resolution[0] && sizes[index][1] == resolution[1]) currentSize = index;
        }
        segments(displayCard, new String[]{"720p", "1080p", "1440p", "4K"}, currentSize, index -> {
            resolution[0] = sizes[index][0];
            resolution[1] = sizes[index][1];
        });
        TextView scaleTitle = text("画面适配方式（即时生效）", SUBTLE, 12);
        scaleTitle.setPadding(0, dp(8), 0, dp(4));
        displayCard.addView(scaleTitle);
        segments(displayCard, new String[]{"适应屏幕", "铺满屏幕"}, game.isStretchVideo() ? 1 : 0,
                idx -> game.setStretchVideo(idx == 1));

        addButton(displayCard, "切换主机显示器  ›", this::displayChoices);
        toggleRow(displayCard, "串流诊断悬浮窗", "在左上角显示帧率、码率与计时器",
                game::isDiagnosticsEnabled, game::setDiagnostics);
        row(body, displayCard);

        TextView apply = button("应用画质并重连", INK, () -> {
            int chosenBitrate = customBitrate[0] ? value(bitrateInput) : bitrateVal[0];
            NnStreamSettings chosen = new NnStreamSettings(
                    resolution[0], resolution[1], fps[0], chosenBitrate, current.hostAudio());
            if (!chosen.isValid()) {
                Toast.makeText(game, "码率请输入 1000–150000 kbps", Toast.LENGTH_LONG).show();
            } else if (chosen.equals(current)) {
                closePanel();
            } else {
                finishAction(() -> game.reconnect(chosen, game.isUsbControllerDriverEnabled()));
            }
        });
        apply.setBackground(new RippleDrawable(ColorStateList.valueOf(0x38ffffff), shape(ACCENT, ACCENT, 10), null));
        row(body, apply);
    }

    private void displayChoices() {
        LinearLayout body = sheet("选择显示器", "按主机序号切换屏幕。超出实际数量的序号会切到最后一块屏幕。");
        for (int rowStart = 1; rowStart <= 13; rowStart += 3) {
            LinearLayout gridRow = new LinearLayout(game);
            gridRow.setOrientation(LinearLayout.HORIZONTAL);
            for (int col = 0; col < 3; col++) {
                int target = rowStart + col;
                if (target <= 13) {
                    TextView cell = button("显示器 " + target, INK, () -> finishAction(() -> game.selectSessionDisplay(target)));
                    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, WRAP, 1f);
                    lp.setMargins(dp(3), 0, dp(3), 0);
                    gridRow.addView(cell, lp);
                } else {
                    gridRow.addView(new View(game), new LinearLayout.LayoutParams(0, 1, 1f));
                }
            }
            row(body, gridRow);
        }
    }

    private record ShortcutItem(String label, int keyCode, int modifiers) {}

    private void shortcutsPanel() {
        LinearLayout body = sheet("快捷组合键", "点击直接发送到远程主机");
        if (game.isViewOnly()) {
            row(body, text("当前处于「仅观看模式」，请先在「操作」中恢复控制。", DANGER, 13));
            return;
        }
        LinearLayout winCard = card();
        row(winCard, text("窗口与系统", SUBTLE, 12));
        comboGrid(winCard, new ShortcutItem[]{
                new ShortcutItem("显示桌面\nWin+D", KeyEvent.KEYCODE_D, KeyboardPacket.MODIFIER_META),
                new ShortcutItem("切换窗口\nAlt+Tab", KeyEvent.KEYCODE_TAB, KeyboardPacket.MODIFIER_ALT),
                new ShortcutItem("所有窗口\nWin+Tab", KeyEvent.KEYCODE_TAB, KeyboardPacket.MODIFIER_META),
                new ShortcutItem("任务管理器\nCtrl+Shift+Esc", KeyEvent.KEYCODE_ESCAPE, KeyboardPacket.MODIFIER_CTRL | KeyboardPacket.MODIFIER_SHIFT),
                new ShortcutItem("锁定电脑\nWin+L", KeyEvent.KEYCODE_L, KeyboardPacket.MODIFIER_META),
                new ShortcutItem("Ctrl+Alt+Del", KeyEvent.KEYCODE_FORWARD_DEL, KeyboardPacket.MODIFIER_CTRL | KeyboardPacket.MODIFIER_ALT),
        }, 2);
        row(body, winCard);

        LinearLayout editCard = card();
        row(editCard, text("编辑与常用", SUBTLE, 12));
        comboGrid(editCard, new ShortcutItem[]{
                new ShortcutItem("复制 Ctrl+C", KeyEvent.KEYCODE_C, KeyboardPacket.MODIFIER_CTRL),
                new ShortcutItem("粘贴 Ctrl+V", KeyEvent.KEYCODE_V, KeyboardPacket.MODIFIER_CTRL),
                new ShortcutItem("撤销 Ctrl+Z", KeyEvent.KEYCODE_Z, KeyboardPacket.MODIFIER_CTRL),
                new ShortcutItem("全选 Ctrl+A", KeyEvent.KEYCODE_A, KeyboardPacket.MODIFIER_CTRL),
                new ShortcutItem("保存 Ctrl+S", KeyEvent.KEYCODE_S, KeyboardPacket.MODIFIER_CTRL),
                new ShortcutItem("关闭 Alt+F4", KeyEvent.KEYCODE_F4, KeyboardPacket.MODIFIER_ALT),
        }, 2);
        row(body, editCard);

        LinearLayout fCard = card();
        row(fCard, text("功能键 F1 – F12", SUBTLE, 12));
        ShortcutItem[] fKeys = new ShortcutItem[12];
        for (int i = 0; i < 12; i++) {
            fKeys[i] = new ShortcutItem("F" + (i + 1), KeyEvent.KEYCODE_F1 + i, 0);
        }
        comboGrid(fCard, fKeys, 4);
        row(body, fCard);
    }

    private void comboGrid(LinearLayout parent, ShortcutItem[] items, int columns) {
        for (int i = 0; i < items.length; i += columns) {
            LinearLayout r = new LinearLayout(game);
            r.setOrientation(LinearLayout.HORIZONTAL);
            for (int c = 0; c < columns; c++) {
                int idx = i + c;
                if (idx < items.length) {
                    ShortcutItem item = items[idx];
                    TextView btn = button(item.label(), INK,
                            () -> finishAction(() -> game.sendSessionKeyTap(item.keyCode(), item.modifiers())));
                    btn.setTextSize(12);
                    btn.setPadding(dp(6), dp(8), dp(6), dp(8));
                    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, WRAP, 1f);
                    lp.setMargins(dp(3), 0, dp(3), 0);
                    r.addView(btn, lp);
                } else {
                    r.addView(new View(game), new LinearLayout.LayoutParams(0, 1, 1f));
                }
            }
            row(parent, r);
        }
    }

    private void refreshSecurity() {
        if (!disposed && panelOpen && drawerScroll != null && drawerScroll.getTag() == privacy) {
            securityPanel(true);
        }
    }

    private void securityPanel() {
        securityPanel(false);
    }

    private void securityPanel(boolean keepScroll) {
        LinearLayout body = sheet("安全与声音", "", keepScroll);
        drawerScroll.setTag(privacy);
        NnStreamSettings current = game.streamSettings();

        LinearLayout hostSilentCard = card(0xff2b2b33, 0xff8a6534);
        boolean[] silentHost = {!current.hostAudio()};
        toggleRow(hostSilentCard, "被控端静音运行", "开启后声音仅在当前设备播放；修改需重连生效。",
                () -> silentHost[0], enabled -> {
                    silentHost[0] = enabled;
                    NnStreamSettings updated = new NnStreamSettings(
                            current.width(), current.height(), current.fps(), current.bitrate(), !enabled);
                    if (!updated.equals(current)) {
                        finishAction(() -> game.reconnect(updated, game.isUsbControllerDriverEnabled()));
                    }
                });
        row(body, hostSilentCard);

        LinearLayout controlCard = card();
        toggleRow(controlCard, "仅观看模式", "开启后禁用触控、键盘、鼠标与手柄输入，防止误操作。",
                game::isViewOnly, enabled -> {
                    game.setViewOnly(enabled);
                    refreshSecurity();
                });
        if (!game.isViewOnly()) {
            toggleRow(controlCard, privacy.isStarting() ? "隐私屏 · 连接中" : "隐私屏",
                    "遮黑被控端显示器，断开后恢复。请先在被控设置中允许。",
                    privacy::isEnabled, enabled -> {
                        privacy.setEnabled(enabled);
                        refreshSecurity();
                    });
            toggleRow(controlCard, clipboardSync.isStarting() ? "剪贴板同步 · 连接中" : "剪贴板同步",
                    "双向同步新复制的文本（最多 64 KiB）。请勿复制敏感信息。",
                    clipboardSync::isEnabled, enabled -> {
                        clipboardSync.setEnabled(enabled);
                        refreshSecurity();
                    });
        }
        toggleRow(controlCard, "本机扬声器静音", "仅静音当前手机端的声音输出。",
                game::isLocalMute, game::setLocalMute);
        row(body, controlCard);

        LinearLayout infoCard = card();
        String hostLabel = game.hostDisplayName();
        String hostAddr = game.hostAddress();
        infoCard.addView(text("连接信息", SUBTLE, 12));
        TextView detail = text(
                "主机：" + hostLabel + (hostAddr != null && !hostAddr.equals(hostLabel) ? " (" + hostAddr + ")" : "")
                        + "\n模式：局域网直连（基于主机配对证书）",
                INK,
                13
        );
        detail.setPadding(0, dp(6), 0, dp(2));
        infoCard.addView(detail);
        row(body, infoCard);
    }

    private void peripherals() {
        LinearLayout body = sheet("外设管理", "Android 会转发受支持的键盘、鼠标和手柄输入。仅观看模式会暂停转发。");
        List<String> gamepads = new ArrayList<>();
        List<String> keyboards = new ArrayList<>();
        List<String> mice = new ArrayList<>();
        for (int id : InputDevice.getDeviceIds()) {
            InputDevice device = InputDevice.getDevice(id);
            if (device == null || device.isVirtual()) {
                continue;
            }
            if (device.supportsSource(InputDevice.SOURCE_GAMEPAD) || device.supportsSource(InputDevice.SOURCE_JOYSTICK)) {
                gamepads.add(device.getName());
            }
            if (device.getKeyboardType() == InputDevice.KEYBOARD_TYPE_ALPHABETIC) {
                keyboards.add(device.getName());
            }
            if (device.supportsSource(InputDevice.SOURCE_MOUSE) || device.supportsSource(InputDevice.SOURCE_TOUCHPAD)) {
                mice.add(device.getName());
            }
        }
        UsbManager usb = (UsbManager) game.getSystemService(Context.USB_SERVICE);
        if (usb != null) {
            for (UsbDevice device : usb.getDeviceList().values()) {
                if (UsbDriverService.shouldClaimDevice(device, false) && !UsbDriverService.isRecognizedInputDevice(device)) {
                    String name = device.getProductName();
                    gamepads.add((name == null ? "USB 手柄" : name) + (usb.hasPermission(device) ? " (已授权)" : " (未授权)"));
                }
            }
        }

        LinearLayout deviceCard = card();
        peripheralRow(deviceCard, "gamepad", "手柄", gamepads.isEmpty() ? "未连接" : String.join("、", gamepads));
        peripheralRow(deviceCard, "keyboard", "键盘", keyboards.isEmpty() ? "未连接" : String.join("、", keyboards));
        peripheralRow(deviceCard, "controls", "鼠标／触控板", mice.isEmpty() ? "未连接" : String.join("、", mice));
        row(body, deviceCard);

        LinearLayout driverCard = card();
        toggleRow(driverCard, "屏幕虚拟手柄", "在屏幕上叠加虚拟 Xbox 手柄按键",
                game::isVirtualControllerEnabled, game::setVirtualControllerEnabled);
        if (usb != null && game.getPackageManager().hasSystemFeature(android.content.pm.PackageManager.FEATURE_USB_HOST)) {
            boolean enabled = game.isUsbControllerDriverEnabled();
            addButton(driverCard, "兼容 USB 手柄驱动  ·  " + (enabled ? "开启" : "关闭"), () -> {
                LinearLayout confirm = sheet("兼容 USB 手柄驱动", "重新连接后" + (enabled ? "关闭" : "开启") + "驱动。Android 可能要求授予 USB 访问权限。");
                footer(confirm, "重新连接", () -> finishAction(() -> game.reconnect(game.streamSettings(), !enabled)));
            });
        }
        row(body, driverCard);
        addButton(body, "刷新外设列表", this::peripherals);
    }

    private void peripheralRow(LinearLayout parent, String glyph, String label, String value) {
        LinearLayout r = new LinearLayout(game);
        r.setOrientation(LinearLayout.HORIZONTAL);
        r.setGravity(Gravity.CENTER_VERTICAL);
        r.setPadding(dp(4), dp(9), dp(4), dp(9));
        r.addView(new NnRailIcon(game, glyph, INK), new LinearLayout.LayoutParams(dp(20), dp(20)));
        TextView title = text(label, INK, 14);
        title.setPadding(dp(10), 0, dp(8), 0);
        r.addView(title, new LinearLayout.LayoutParams(WRAP, WRAP));
        TextView val = text(value, SUBTLE, 13);
        val.setGravity(Gravity.END);
        r.addView(val, new LinearLayout.LayoutParams(0, WRAP, 1f));
        parent.addView(r);
    }

    private void desktop() {
        LinearLayout body = sheet("显示主机桌面", "发送所选快捷键。是否显示桌面由主机的快捷键设置决定。");
        addButton(body, "Super / Win + D", () -> finishAction(() -> game.showHostDesktop(false)));
        addButton(body, "Ctrl + Alt + D", () -> finishAction(() -> game.showHostDesktop(true)));
        footer(body, "取消", this::closePanel);
    }

    private void confirmDisconnect() {
        LinearLayout body = sheet("断开连接？", "关闭本机串流。可再次连接主机桌面。");
        footer(body, "断开", () -> finishAction(game::finish));
    }

    private LinearLayout sheet(String title, String description) {
        return sheet(title, description, false);
    }

    private LinearLayout sheet(String title, String description, boolean keepScroll) {
        int savedScrollY = keepScroll && drawerScroll != null ? drawerScroll.getScrollY() : 0;
        keyboard.hide();
        hidePanelInput();
        panelOpen = true;
        mouseControls.releaseAll();
        game.setOverlayInput(true);
        drawer.removeAllViews();
        LinearLayout panel = column();
        FrameLayout heading = new FrameLayout(game);
        TextView back = text("‹", INK, 28);
        back.setGravity(Gravity.CENTER);
        back.setContentDescription("关闭面板");
        back.setOnClickListener(v -> closePanel());
        TextView titleView = text(title, INK, 16);
        titleView.setGravity(Gravity.CENTER);
        titleView.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        if (Build.VERSION.SDK_INT >= 28) titleView.setAccessibilityHeading(true);
        heading.addView(titleView, new FrameLayout.LayoutParams(MATCH, MATCH));
        heading.addView(back, new FrameLayout.LayoutParams(dp(44), MATCH, Gravity.START));
        panel.addView(heading, new LinearLayout.LayoutParams(MATCH, dp(48)));
        LinearLayout body = column();
        body.setPadding(dp(14), dp(2), dp(14), dp(12));
        if (!description.isEmpty()) row(body, text(description, SUBTLE, 12));
        ScrollView scroll = new ScrollView(game);
        scroll.setClipToPadding(false);
        scroll.addView(body, new ScrollView.LayoutParams(MATCH, WRAP));
        drawerScroll = scroll;
        if (savedScrollY > 0) {
            scroll.post(() -> scroll.scrollTo(0, savedScrollY));
        }
        panel.addView(scroll, new LinearLayout.LayoutParams(MATCH, 0, 1));
        drawer.addView(panel, new FrameLayout.LayoutParams(MATCH, MATCH));
        render();
        return body;
    }

    private LinearLayout card() {
        return card(CARD_BG, 0x18ffffff);
    }

    private LinearLayout card(int fill, int stroke) {
        LinearLayout box = column();
        box.setBackground(shape(fill, stroke, 12));
        box.setPadding(dp(12), dp(10), dp(12), dp(10));
        return box;
    }

    private void navCard(LinearLayout body, String glyph, String title, String subtitle, Runnable action) {
        LinearLayout item = new LinearLayout(game);
        item.setOrientation(LinearLayout.HORIZONTAL);
        item.setGravity(Gravity.CENTER_VERTICAL);
        item.setPadding(dp(14), dp(12), dp(12), dp(12));
        item.setBackground(new RippleDrawable(ColorStateList.valueOf(0x33ffffff), shape(CARD_BG, 0x18ffffff, 12), null));
        item.setOnClickListener(v -> action.run());
        item.addView(new NnRailIcon(game, glyph, INK), new LinearLayout.LayoutParams(dp(22), dp(22)));
        LinearLayout textCol = column();
        textCol.setPadding(dp(12), 0, dp(8), 0);
        textCol.addView(text(title, INK, 14.5f));
        TextView sub = text(subtitle, SUBTLE, 11.5f);
        sub.setMaxLines(1);
        textCol.addView(sub);
        item.addView(textCol, new LinearLayout.LayoutParams(0, WRAP, 1f));
        item.addView(text("›", SUBTLE, 20));
        row(body, item);
    }

    private void shortcutTile(LinearLayout bar, String label, String glyph, boolean active, boolean danger, Runnable action) {
        LinearLayout cell = column();
        cell.setGravity(Gravity.CENTER);
        int bg = active ? 0xff2b457a : CONTROL_BG;
        int stroke = active ? ACCENT : 0;
        cell.setBackground(new RippleDrawable(ColorStateList.valueOf(0x33ffffff), shape(bg, stroke, 11), null));
        cell.setOnClickListener(v -> action.run());
        cell.setContentDescription(label);
        cell.addView(new NnRailIcon(game, glyph, danger ? DANGER : INK), new LinearLayout.LayoutParams(dp(22), dp(22)));
        TextView caption = text(label, danger ? DANGER : INK, 11.5f);
        caption.setGravity(Gravity.CENTER);
        caption.setMaxLines(1);
        caption.setPadding(dp(2), dp(4), dp(2), 0);
        caption.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        cell.addView(caption);
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(dp(66), dp(62));
        params.setMargins(dp(3), 0, dp(3), 0);
        bar.addView(cell, params);
    }

    private void toggleRow(LinearLayout parent, String label, String subtitle,
                           java.util.function.BooleanSupplier checked,
                           java.util.function.Consumer<Boolean> change) {
        LinearLayout wrapper = new LinearLayout(game);
        wrapper.setOrientation(LinearLayout.HORIZONTAL);
        wrapper.setGravity(Gravity.CENTER_VERTICAL);
        wrapper.setPadding(dp(2), dp(6), dp(2), dp(6));

        LinearLayout texts = column();
        texts.addView(text(label, INK, 14));
        if (subtitle != null && !subtitle.isEmpty()) {
            TextView sub = text(subtitle, SUBTLE, 11.5f);
            sub.setPadding(0, dp(2), dp(8), 0);
            texts.addView(sub);
        }
        wrapper.addView(texts, new LinearLayout.LayoutParams(0, WRAP, 1f));

        Switch sw = new Switch(game);
        sw.setChecked(checked.getAsBoolean());
        sw.setThumbTintList(ColorStateList.valueOf(INK));
        sw.setTrackTintList(new ColorStateList(new int[][]{{android.R.attr.state_checked}, {}},
                new int[]{ACCENT, 0xff5a5c68}));
        sw.setOnCheckedChangeListener((button, enabled) -> {
            change.accept(enabled);
            render();
        });
        wrapper.setOnClickListener(v -> sw.toggle());
        wrapper.addView(sw);
        parent.addView(wrapper);
    }

    private void segments(LinearLayout body, String[] labels, int initial, java.util.function.IntConsumer onPick) {
        LinearLayout options = new LinearLayout(game);
        options.setBackground(shape(CONTROL_BG, 0, 10));
        options.setPadding(dp(3), dp(3), dp(3), dp(3));
        for (int i = 0; i < labels.length; i++) {
            final int index = i;
            TextView item = text(labels[i], INK, 12.5f);
            item.setGravity(Gravity.CENTER);
            item.setFocusable(true);
            item.setSelected(i == initial);
            if (i == initial) item.setBackground(shape(ACCENT, ACCENT, 8));
            item.setOnClickListener(v -> {
                for (int j = 0; j < options.getChildCount(); j++) {
                    View segment = options.getChildAt(j);
                    segment.setSelected(j == index);
                    segment.setBackground(j == index ? shape(ACCENT, ACCENT, 8) : null);
                }
                onPick.accept(index);
            });
            options.addView(item, new LinearLayout.LayoutParams(0, dp(42), 1));
        }
        row(body, options);
    }

    private void hidePanelInput() {
        View focus = drawer.findFocus();
        if (focus instanceof EditText) {
            android.view.inputmethod.InputMethodManager ime = game.getSystemService(android.view.inputmethod.InputMethodManager.class);
            if (ime != null) {
                ime.hideSoftInputFromWindow(focus.getWindowToken(), 0);
            }
            focus.clearFocus();
        }
    }

    private void finishAction(Runnable action) {
        closePanel();
        action.run();
    }

    private void footer(LinearLayout body, String label, Runnable action) {
        LinearLayout controls = new LinearLayout(game);
        controls.setGravity(Gravity.END);
        if (!label.equals("取消") && !label.equals("关闭")) {
            TextView cancel = button("取消", SUBTLE, this::closePanel);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(WRAP, WRAP);
            lp.setMarginEnd(dp(8));
            controls.addView(cancel, lp);
        }
        TextView confirm = button(label, INK, action);
        confirm.setBackground(new RippleDrawable(ColorStateList.valueOf(0x38ffffff), shape(ACCENT, ACCENT, 9), null));
        controls.addView(confirm);
        row(body, controls);
    }

    private void addButton(LinearLayout body, String label, Runnable action) {
        TextView item = button(label, INK, action);
        item.setGravity(Gravity.CENTER_VERTICAL | Gravity.START);
        item.setPadding(dp(13), 0, dp(9), 0);
        row(body, item);
    }

    private EditText number(String label, int value) {
        EditText field = new EditText(game);
        field.setInputType(InputType.TYPE_CLASS_NUMBER);
        field.setSingleLine();
        field.setHint(label);
        field.setTextColor(INK);
        field.setHintTextColor(SUBTLE);
        field.setText(String.valueOf(value));
        return field;
    }

    private static int value(EditText field) {
        try {
            return Integer.parseInt(field.getText().toString().trim());
        } catch (NumberFormatException ignored) {
            return 0;
        }
    }

    private LinearLayout column() {
        LinearLayout result = new LinearLayout(game);
        result.setOrientation(LinearLayout.VERTICAL);
        return result;
    }

    private void row(LinearLayout parent, View child) {
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(MATCH, WRAP);
        params.bottomMargin = dp(8);
        parent.addView(child, params);
    }

    private TextView text(String label, int color, float size) {
        TextView view = new TextView(game);
        view.setText(label);
        view.setTextColor(color);
        view.setTextSize(size);
        return view;
    }

    private TextView button(String label, int color, Runnable action) {
        TextView view = text(label, color, 13.5f);
        view.setGravity(Gravity.CENTER);
        view.setMinHeight(dp(44));
        view.setPadding(dp(12), dp(6), dp(12), dp(6));
        view.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        view.setFocusable(true);
        view.setBackground(new RippleDrawable(ColorStateList.valueOf(0x32ffffff), shape(CONTROL_BG, CONTROL_BG, 9), null));
        if (action != null) {
            view.setOnClickListener(clicked -> action.run());
        }
        return view;
    }

    private GradientDrawable shape(int fill, int stroke, int radius) {
        GradientDrawable background = new GradientDrawable();
        background.setColor(fill);
        background.setCornerRadius(dp(radius));
        if (stroke != 0) {
            background.setStroke(dp(1), stroke);
        }
        return background;
    }
}
