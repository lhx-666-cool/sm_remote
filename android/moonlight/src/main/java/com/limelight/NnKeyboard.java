package com.limelight;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Rect;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.view.Gravity;
import android.view.HapticFeedbackConstants;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewTreeObserver;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import com.limelight.nvstream.input.KeyboardPacket;

import java.util.ArrayList;
import java.util.List;

/**
 * Dual-mode virtual PC keyboard + native IME text sender + function/combo pad.
 * Supports multi-level transparency (including translucent key caps), Fn row toggle (F1-F12),
 * and synchronized sticky modifiers across both the PC keyboard and function-key pages.
 */
final class NnKeyboard {
    private static final int MODE_PC = 0;
    private static final int MODE_IME = 1;
    private static final int MODE_FN = 2;

    // Transparency levels: 0 = 半透 (~38%), 1 = 高透 (~20%), 2 = 实色 (~92%)
    private static final int OPACITY_HALF = 0;
    private static final int OPACITY_GHOST = 1;
    private static final int OPACITY_SOLID = 2;
    private static final String[] OPACITY_LABELS = {"半透", "高透", "实色"};
    private static final int[] PANEL_COLORS = {0x58101218, 0x2a101218, 0xec171921};
    private static final int[] KEY_NORMAL_COLORS = {0x662d3240, 0x38282d3b, 0xf02f3340};
    private static final int[] KEY_MOD_COLORS = {0x66202430, 0x381d212c, 0xf0252935};
    private static final int[] KEY_ACCENT_COLORS = {0xa83b7bf6, 0x803b7bf6, 0xff3b7bf6};
    private static final int[] KEY_STROKE_COLORS = {0x48ffffff, 0x3cffffff, 0x26ffffff};

    private static final int ACCENT = 0xff3b7bf6;
    private static final int INK = 0xfff7f8fc;
    private static final int SUBTLE = 0xffc4c8d4;

    private final Game game;
    private final FrameLayout root;
    private final LinearLayout bar;
    private final LinearLayout pcPage;
    private final LinearLayout imePage;
    private final LinearLayout fnPage;
    private final TextView[] modeTabs = new TextView[3];
    private final TextView alphaButton;
    private final EditText imeInput;
    private final InputMethodManager ime;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Rect visibleFrame = new Rect();
    private final int[] rootLocation = new int[2];

    private Runnable onVisibilityChanged;
    private boolean shown;
    private int opacityMode = OPACITY_HALF;
    private boolean symbolMode;
    private boolean fnMode;
    private boolean capsLock;
    private int mode = MODE_PC;
    private int armedModifiers;
    private int lockedModifiers;
    private int activeHeldKey = KeyEvent.KEYCODE_UNKNOWN;
    private int previousSoftInputMode;
    private boolean previousFullscreen;

    private TextView capsBtn;
    private TextView symBtn;
    private TextView fnBtn;

    private final List<KeyBinding> styledKeys = new ArrayList<>();
    private final List<ModButton> modButtons = new ArrayList<>();
    private final List<KeySlot> pcKeys = new ArrayList<>();

    private final ViewTreeObserver.OnGlobalLayoutListener imeLayoutListener = this::updateImeInset;

    private static final class KeySpec {
        final String normal;
        final String shifted;
        final String symbol;
        final String fnLabel;
        final int normalCode;
        final int symbolCode;
        final int fnCode;
        final boolean symbolNeedsShift;
        final float weight;

        KeySpec(String normal, String shifted, int code, float weight) {
            this(normal, shifted, shifted, null, code, code, KeyEvent.KEYCODE_UNKNOWN, true, weight);
        }

        KeySpec(String normal, String shifted, String fnLabel, int code, int fnCode, float weight) {
            this(normal, shifted, shifted, fnLabel, code, code, fnCode, true, weight);
        }

        KeySpec(String normal, String shifted, String symbol, String fnLabel,
                int normalCode, int symbolCode, int fnCode, boolean symbolNeedsShift, float weight) {
            this.normal = normal;
            this.shifted = shifted;
            this.symbol = symbol;
            this.fnLabel = fnLabel;
            this.normalCode = normalCode;
            this.symbolCode = symbolCode;
            this.fnCode = fnCode;
            this.symbolNeedsShift = symbolNeedsShift;
            this.weight = weight;
        }
    }

    private static final class KeySlot {
        final TextView view;
        final KeySpec spec;

        KeySlot(TextView view, KeySpec spec) {
            this.view = view;
            this.spec = spec;
        }
    }

    private static final class KeyBinding {
        final TextView view;
        final int kind; // 0 = normal, 1 = mod/subtle, 2 = primary accent

        KeyBinding(TextView view, int kind) {
            this.view = view;
            this.kind = kind;
        }
    }

    private static final class ModButton {
        final TextView view;
        final int flag;

        ModButton(TextView view, int flag) {
            this.view = view;
            this.flag = flag;
        }
    }

    NnKeyboard(Game game, FrameLayout root) {
        this.game = game;
        this.root = root;
        this.ime = (InputMethodManager) game.getSystemService(Context.INPUT_METHOD_SERVICE);

        bar = new LinearLayout(game);
        bar.setOrientation(LinearLayout.VERTICAL);
        bar.setClickable(true);
        bar.setElevation(dp(8));
        bar.setPadding(dp(6), dp(5), dp(6), dp(6));
        bar.setVisibility(View.GONE);

        FrameLayout.LayoutParams barParams = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL
        );
        root.addView(bar, barParams);

        // Header bar: Mode tabs + transparency cycle + close button.
        LinearLayout header = new LinearLayout(game);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setPadding(0, 0, 0, dp(4));

        modeTabs[MODE_PC] = headerChip("PC 键盘", () -> switchMode(MODE_PC));
        modeTabs[MODE_IME] = headerChip("中文输入", () -> switchMode(MODE_IME));
        modeTabs[MODE_FN] = headerChip("功能/组合", () -> switchMode(MODE_FN));
        for (TextView tab : modeTabs) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(30), 1f);
            lp.setMargins(dp(2), 0, dp(2), 0);
            header.addView(tab, lp);
        }

        alphaButton = headerChip(OPACITY_LABELS[opacityMode], () -> {
            opacityMode = (opacityMode + 1) % OPACITY_LABELS.length;
            refreshOpacity();
        });
        LinearLayout.LayoutParams alphaLp = new LinearLayout.LayoutParams(dp(54), dp(30));
        alphaLp.setMarginStart(dp(6));
        header.addView(alphaButton, alphaLp);

        TextView closeBtn = headerChip("⌄", this::hide);
        closeBtn.setTextSize(16);
        closeBtn.setContentDescription("收起键盘");
        LinearLayout.LayoutParams closeLp = new LinearLayout.LayoutParams(dp(42), dp(30));
        closeLp.setMarginStart(dp(4));
        header.addView(closeBtn, closeLp);
        styledKeys.add(new KeyBinding(closeBtn, 1));

        bar.addView(header, new LinearLayout.LayoutParams(-1, -2));

        // Page 1: Full PC Virtual Keyboard
        pcPage = new LinearLayout(game);
        pcPage.setOrientation(LinearLayout.VERTICAL);
        buildPcKeyboard(pcPage);
        bar.addView(pcPage, new LinearLayout.LayoutParams(-1, -2));

        // Page 2: Clean Native IME Input Sender
        imePage = new LinearLayout(game);
        imePage.setOrientation(LinearLayout.VERTICAL);
        imePage.setVisibility(View.GONE);
        imeInput = new EditText(game);
        buildImePage(imePage);
        bar.addView(imePage, new LinearLayout.LayoutParams(-1, -2));

        // Page 3: F1-F12 & Common Combos (with synchronized modifiers!)
        fnPage = new LinearLayout(game);
        fnPage.setOrientation(LinearLayout.VERTICAL);
        fnPage.setVisibility(View.GONE);
        buildFnPage(fnPage);
        bar.addView(fnPage, new LinearLayout.LayoutParams(-1, -2));

        bar.setOnApplyWindowInsetsListener((view, insets) -> {
            if (shown && mode == MODE_IME) {
                view.post(this::updateImeInset);
            }
            return insets;
        });

        refreshOpacity();
        refreshKeyLabels();
        game.registerSessionKeyboard(this);
    }

    void setOnVisibilityChanged(Runnable listener) {
        onVisibilityChanged = listener;
    }

    boolean isShown() {
        return shown;
    }

    boolean isImeInputActive() {
        return shown && mode == MODE_IME;
    }

    void show() {
        if (shown || !root.isShown() || !game.canSendSessionInput()) {
            return;
        }
        shown = true;
        Window window = game.getWindow();
        previousSoftInputMode = window.getAttributes().softInputMode;
        previousFullscreen = (window.getAttributes().flags & WindowManager.LayoutParams.FLAG_FULLSCREEN) != 0;
        bar.setVisibility(View.VISIBLE);
        switchMode(mode);
        if (onVisibilityChanged != null) {
            onVisibilityChanged.run();
        }
    }

    void hide() {
        if (!shown) {
            return;
        }
        shown = false;
        handler.removeCallbacksAndMessages(null);
        releaseHeldKey();
        hideSystemIme();
        root.getViewTreeObserver().removeOnGlobalLayoutListener(imeLayoutListener);
        armedModifiers = 0;
        lockedModifiers = 0;
        renderModifierButtons();
        refreshKeyLabels();
        setBottomMargin(0);
        bar.setVisibility(View.GONE);
        Window window = game.getWindow();
        window.setSoftInputMode(previousSoftInputMode);
        if (previousFullscreen) {
            window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
        }
        game.setImeInputActive(false);
        game.restoreSessionFocus();
        if (onVisibilityChanged != null) {
            onVisibilityChanged.run();
        }
    }

    private void switchMode(int nextMode) {
        releaseHeldKey();
        mode = nextMode;
        pcPage.setVisibility(mode == MODE_PC ? View.VISIBLE : View.GONE);
        imePage.setVisibility(mode == MODE_IME ? View.VISIBLE : View.GONE);
        fnPage.setVisibility(mode == MODE_FN ? View.VISIBLE : View.GONE);
        refreshHeaderTabs();

        Window window = game.getWindow();
        if (mode == MODE_IME) {
            game.setImeInputActive(true);
            window.clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
            window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
            root.getViewTreeObserver().removeOnGlobalLayoutListener(imeLayoutListener);
            root.getViewTreeObserver().addOnGlobalLayoutListener(imeLayoutListener);
            imeInput.requestFocus();
            imeInput.post(() -> {
                if (shown && mode == MODE_IME) {
                    ime.showSoftInput(imeInput, InputMethodManager.SHOW_IMPLICIT);
                }
            });
            root.requestApplyInsets();
        } else {
            hideSystemIme();
            root.getViewTreeObserver().removeOnGlobalLayoutListener(imeLayoutListener);
            setBottomMargin(0);
            window.setSoftInputMode(previousSoftInputMode);
            if (previousFullscreen) {
                window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
            }
            game.setImeInputActive(false);
            game.restoreSessionFocus();
        }
    }

    private void hideSystemIme() {
        ime.hideSoftInputFromWindow(imeInput.getWindowToken(), 0);
        imeInput.clearFocus();
    }

    private void updateImeInset() {
        if (!shown || mode != MODE_IME || root.getHeight() == 0) {
            return;
        }
        WindowInsets insets = root.getRootWindowInsets();
        root.getLocationOnScreen(rootLocation);
        int rootBottom = rootLocation[1] + root.getHeight();
        int bottom;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && insets != null) {
            int windowBottom = game.getWindowManager().getCurrentWindowMetrics().getBounds().bottom;
            bottom = windowBottom - insets.getInsets(WindowInsets.Type.ime() | WindowInsets.Type.systemBars()).bottom;
        } else {
            root.getWindowVisibleDisplayFrame(visibleFrame);
            bottom = visibleFrame.bottom;
        }
        setBottomMargin(Math.max(0, rootBottom - bottom));
    }

    private void setBottomMargin(int bottomMargin) {
        FrameLayout.LayoutParams params = (FrameLayout.LayoutParams) bar.getLayoutParams();
        if (params.bottomMargin != bottomMargin) {
            params.bottomMargin = bottomMargin;
            bar.setLayoutParams(params);
        }
    }

    private void refreshOpacity() {
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(PANEL_COLORS[opacityMode]);
        bg.setCornerRadii(new float[]{dp(14), dp(14), dp(14), dp(14), 0, 0, 0, 0});
        bg.setStroke(dp(1), KEY_STROKE_COLORS[opacityMode]);
        bar.setBackground(bg);

        alphaButton.setText(OPACITY_LABELS[opacityMode]);
        alphaButton.setBackground(chipBg(KEY_MOD_COLORS[opacityMode], KEY_STROKE_COLORS[opacityMode], 8));
        alphaButton.setTextColor(INK);

        float shadowRadius = opacityMode == OPACITY_SOLID ? 0f : 3.5f;
        int shadowColor = opacityMode == OPACITY_SOLID ? Color.TRANSPARENT : 0xd0000000;
        for (KeyBinding kb : styledKeys) {
            int fill = switch (kb.kind) {
                case 1 -> KEY_MOD_COLORS[opacityMode];
                case 2 -> KEY_ACCENT_COLORS[opacityMode];
                default -> KEY_NORMAL_COLORS[opacityMode];
            };
            kb.view.setBackground(keyBg(fill, KEY_STROKE_COLORS[opacityMode]));
            kb.view.setShadowLayer(shadowRadius, 0f, 1f, shadowColor);
        }
        imeInput.setBackground(chipBg(
                opacityMode == OPACITY_SOLID ? 0xff262934 : KEY_MOD_COLORS[opacityMode],
                KEY_STROKE_COLORS[opacityMode],
                10
        ));
        refreshHeaderTabs();
        renderModifierButtons();
        refreshKeyLabels();
    }

    private void refreshHeaderTabs() {
        float shadowRadius = opacityMode == OPACITY_SOLID ? 0f : 3f;
        int shadowColor = opacityMode == OPACITY_SOLID ? Color.TRANSPARENT : 0xd0000000;
        for (int i = 0; i < modeTabs.length; i++) {
            boolean active = i == mode;
            modeTabs[i].setBackground(chipBg(
                    active ? KEY_ACCENT_COLORS[opacityMode] : KEY_MOD_COLORS[opacityMode],
                    active ? ACCENT : KEY_STROKE_COLORS[opacityMode],
                    8
            ));
            modeTabs[i].setTextColor(active ? Color.WHITE : SUBTLE);
            modeTabs[i].setShadowLayer(shadowRadius, 0f, 1f, shadowColor);
        }
        alphaButton.setShadowLayer(shadowRadius, 0f, 1f, shadowColor);
    }

    private void buildPcKeyboard(LinearLayout parent) {
        // Row 0: Utility, Fn toggle (F1-F12), Symbol toggle, Arrows, Del
        LinearLayout row0 = keyRow();
        row0.addView(tapKey("Esc", KeyEvent.KEYCODE_ESCAPE, true), keyLp(1f));
        row0.addView(tapKey("Tab", KeyEvent.KEYCODE_TAB, true), keyLp(1f));
        capsBtn = actionKey("Caps", () -> {
            capsLock = !capsLock;
            game.sendSessionKeyTap(KeyEvent.KEYCODE_CAPS_LOCK, 0);
            refreshKeyLabels();
        });
        row0.addView(capsBtn, keyLp(1f));
        fnBtn = actionKey("Fn", () -> {
            fnMode = !fnMode;
            if (fnMode) symbolMode = false;
            refreshKeyLabels();
        });
        row0.addView(fnBtn, keyLp(0.95f));
        symBtn = actionKey("符号", () -> {
            symbolMode = !symbolMode;
            if (symbolMode) fnMode = false;
            refreshKeyLabels();
        });
        row0.addView(symBtn, keyLp(1f));
        row0.addView(holdKey("←", KeyEvent.KEYCODE_DPAD_LEFT, true), keyLp(0.9f));
        row0.addView(holdKey("↑", KeyEvent.KEYCODE_DPAD_UP, true), keyLp(0.9f));
        row0.addView(holdKey("↓", KeyEvent.KEYCODE_DPAD_DOWN, true), keyLp(0.9f));
        row0.addView(holdKey("→", KeyEvent.KEYCODE_DPAD_RIGHT, true), keyLp(0.9f));
        row0.addView(holdKey("Del", KeyEvent.KEYCODE_FORWARD_DEL, true), keyLp(1f));
        parent.addView(row0, rowLp());

        // Row 1: Numbers / shifted symbols / F1-F12 when Fn active!
        addSpecRow(parent, new KeySpec[]{
                new KeySpec("1", "!", "F1", KeyEvent.KEYCODE_1, KeyEvent.KEYCODE_F1, 1f),
                new KeySpec("2", "@", "F2", KeyEvent.KEYCODE_2, KeyEvent.KEYCODE_F2, 1f),
                new KeySpec("3", "#", "F3", KeyEvent.KEYCODE_3, KeyEvent.KEYCODE_F3, 1f),
                new KeySpec("4", "$", "F4", KeyEvent.KEYCODE_4, KeyEvent.KEYCODE_F4, 1f),
                new KeySpec("5", "%", "F5", KeyEvent.KEYCODE_5, KeyEvent.KEYCODE_F5, 1f),
                new KeySpec("6", "^", "F6", KeyEvent.KEYCODE_6, KeyEvent.KEYCODE_F6, 1f),
                new KeySpec("7", "&", "F7", KeyEvent.KEYCODE_7, KeyEvent.KEYCODE_F7, 1f),
                new KeySpec("8", "*", "F8", KeyEvent.KEYCODE_8, KeyEvent.KEYCODE_F8, 1f),
                new KeySpec("9", "(", "F9", KeyEvent.KEYCODE_9, KeyEvent.KEYCODE_F9, 1f),
                new KeySpec("0", ")", "F10", KeyEvent.KEYCODE_0, KeyEvent.KEYCODE_F10, 1f),
                new KeySpec("-", "_", "F11", KeyEvent.KEYCODE_MINUS, KeyEvent.KEYCODE_F11, 1f),
                new KeySpec("=", "+", "F12", KeyEvent.KEYCODE_EQUALS, KeyEvent.KEYCODE_F12, 1f),
        });

        // Row 2: Q..P or symbols
        addSpecRow(parent, new KeySpec[]{
                new KeySpec("q", "Q", "`", null, KeyEvent.KEYCODE_Q, KeyEvent.KEYCODE_GRAVE, 0, false, 1f),
                new KeySpec("w", "W", "~", null, KeyEvent.KEYCODE_W, KeyEvent.KEYCODE_GRAVE, 0, true, 1f),
                new KeySpec("e", "E", "[", null, KeyEvent.KEYCODE_E, KeyEvent.KEYCODE_LEFT_BRACKET, 0, false, 1f),
                new KeySpec("r", "R", "]", null, KeyEvent.KEYCODE_R, KeyEvent.KEYCODE_RIGHT_BRACKET, 0, false, 1f),
                new KeySpec("t", "T", "{", null, KeyEvent.KEYCODE_T, KeyEvent.KEYCODE_LEFT_BRACKET, 0, true, 1f),
                new KeySpec("y", "Y", "}", null, KeyEvent.KEYCODE_Y, KeyEvent.KEYCODE_RIGHT_BRACKET, 0, true, 1f),
                new KeySpec("u", "U", "\\", null, KeyEvent.KEYCODE_U, KeyEvent.KEYCODE_BACKSLASH, 0, false, 1f),
                new KeySpec("i", "I", "|", null, KeyEvent.KEYCODE_I, KeyEvent.KEYCODE_BACKSLASH, 0, true, 1f),
                new KeySpec("o", "O", ";", null, KeyEvent.KEYCODE_O, KeyEvent.KEYCODE_SEMICOLON, 0, false, 1f),
                new KeySpec("p", "P", ":", null, KeyEvent.KEYCODE_P, KeyEvent.KEYCODE_SEMICOLON, 0, true, 1f),
        });

        // Row 3: A..L + '
        addSpecRow(parent, new KeySpec[]{
                new KeySpec("a", "A", "'", null, KeyEvent.KEYCODE_A, KeyEvent.KEYCODE_APOSTROPHE, 0, false, 1f),
                new KeySpec("s", "S", "\"", null, KeyEvent.KEYCODE_S, KeyEvent.KEYCODE_APOSTROPHE, 0, true, 1f),
                new KeySpec("d", "D", ",", null, KeyEvent.KEYCODE_D, KeyEvent.KEYCODE_COMMA, 0, false, 1f),
                new KeySpec("f", "F", ".", null, KeyEvent.KEYCODE_F, KeyEvent.KEYCODE_PERIOD, 0, false, 1f),
                new KeySpec("g", "G", "<", null, KeyEvent.KEYCODE_G, KeyEvent.KEYCODE_COMMA, 0, true, 1f),
                new KeySpec("h", "H", ">", null, KeyEvent.KEYCODE_H, KeyEvent.KEYCODE_PERIOD, 0, true, 1f),
                new KeySpec("j", "J", "/", null, KeyEvent.KEYCODE_J, KeyEvent.KEYCODE_SLASH, 0, false, 1f),
                new KeySpec("k", "K", "?", null, KeyEvent.KEYCODE_K, KeyEvent.KEYCODE_SLASH, 0, true, 1f),
                new KeySpec("l", "L", "-", null, KeyEvent.KEYCODE_L, KeyEvent.KEYCODE_MINUS, 0, false, 1f),
                new KeySpec("'", "\"", "+", null, KeyEvent.KEYCODE_APOSTROPHE, KeyEvent.KEYCODE_EQUALS, 0, true, 1f),
        });

        // Row 4: Shift + Z..M + , . + Backspace
        LinearLayout row4 = keyRow();
        row4.addView(modifierKey("Shift", KeyboardPacket.MODIFIER_SHIFT, KeyEvent.KEYCODE_SHIFT_LEFT), keyLp(1.4f));
        KeySpec[] r4Specs = {
                new KeySpec("z", "Z", "(", null, KeyEvent.KEYCODE_Z, KeyEvent.KEYCODE_9, 0, true, 1f),
                new KeySpec("x", "X", ")", null, KeyEvent.KEYCODE_X, KeyEvent.KEYCODE_0, 0, true, 1f),
                new KeySpec("c", "C", "_", null, KeyEvent.KEYCODE_C, KeyEvent.KEYCODE_MINUS, 0, true, 1f),
                new KeySpec("v", "V", "=", null, KeyEvent.KEYCODE_V, KeyEvent.KEYCODE_EQUALS, 0, false, 1f),
                new KeySpec("b", "B", "!", null, KeyEvent.KEYCODE_B, KeyEvent.KEYCODE_1, 0, true, 1f),
                new KeySpec("n", "N", "@", null, KeyEvent.KEYCODE_N, KeyEvent.KEYCODE_2, 0, true, 1f),
                new KeySpec("m", "M", "#", null, KeyEvent.KEYCODE_M, KeyEvent.KEYCODE_3, 0, true, 1f),
                new KeySpec(",", "<", "$", null, KeyEvent.KEYCODE_COMMA, KeyEvent.KEYCODE_4, 0, true, 1f),
                new KeySpec(".", ">", "%", null, KeyEvent.KEYCODE_PERIOD, KeyEvent.KEYCODE_5, 0, true, 1f),
        };
        for (KeySpec spec : r4Specs) {
            row4.addView(specKey(spec), keyLp(spec.weight));
        }
        row4.addView(holdKey("⌫", KeyEvent.KEYCODE_DEL, true), keyLp(1.5f));
        parent.addView(row4, rowLp());

        // Row 5: Ctrl Win Alt Space / Enter
        LinearLayout row5 = keyRow();
        row5.addView(modifierKey("Ctrl", KeyboardPacket.MODIFIER_CTRL, KeyEvent.KEYCODE_CTRL_LEFT), keyLp(1.25f));
        row5.addView(modifierKey("Win", KeyboardPacket.MODIFIER_META, KeyEvent.KEYCODE_META_LEFT), keyLp(1.1f));
        row5.addView(modifierKey("Alt", KeyboardPacket.MODIFIER_ALT, KeyEvent.KEYCODE_ALT_LEFT), keyLp(1.1f));
        row5.addView(holdKey("空格", KeyEvent.KEYCODE_SPACE, false), keyLp(3.8f));
        row5.addView(specKey(new KeySpec("/", "?", "&", null, KeyEvent.KEYCODE_SLASH, KeyEvent.KEYCODE_7, 0, true, 1f)), keyLp(0.95f));
        row5.addView(accentTapKey("↵ 回车", KeyEvent.KEYCODE_ENTER), keyLp(1.8f));
        parent.addView(row5, new LinearLayout.LayoutParams(-1, dp(36)));
    }

    private void addSpecRow(LinearLayout parent, KeySpec[] specs) {
        LinearLayout row = keyRow();
        for (KeySpec spec : specs) {
            row.addView(specKey(spec), keyLp(spec.weight));
        }
        parent.addView(row, rowLp());
    }

    private void buildImePage(LinearLayout parent) {
        LinearLayout inputRow = new LinearLayout(game);
        inputRow.setOrientation(LinearLayout.HORIZONTAL);
        inputRow.setGravity(Gravity.CENTER_VERTICAL);
        inputRow.setPadding(0, dp(4), 0, dp(6));

        imeInput.setTextSize(14);
        imeInput.setTextColor(INK);
        imeInput.setHintTextColor(SUBTLE);
        imeInput.setHint("用系统输入法输入中文或长文本，点右侧发送");
        imeInput.setPadding(dp(12), dp(8), dp(12), dp(8));
        imeInput.setSingleLine(true);
        imeInput.setInputType(InputType.TYPE_CLASS_TEXT);
        imeInput.setImeOptions(EditorInfo.IME_ACTION_SEND | EditorInfo.IME_FLAG_NO_EXTRACT_UI | EditorInfo.IME_FLAG_NO_FULLSCREEN);
        imeInput.setOnEditorActionListener((v, actionId, event) -> {
            if (event != null && event.getAction() != KeyEvent.ACTION_DOWN) {
                return true;
            }
            if (actionId == EditorInfo.IME_ACTION_SEND || actionId == EditorInfo.IME_ACTION_DONE) {
                sendImeText(false);
                return true;
            }
            return false;
        });

        LinearLayout.LayoutParams editLp = new LinearLayout.LayoutParams(0, dp(42), 1f);
        editLp.setMarginEnd(dp(6));
        inputRow.addView(imeInput, editLp);

        TextView sendBtn = accentActionKey("发送", () -> sendImeText(false));
        LinearLayout.LayoutParams sendLp = new LinearLayout.LayoutParams(dp(64), dp(42));
        sendLp.setMarginEnd(dp(5));
        inputRow.addView(sendBtn, sendLp);

        TextView sendEnterBtn = accentActionKey("发送+↵", () -> sendImeText(true));
        inputRow.addView(sendEnterBtn, new LinearLayout.LayoutParams(dp(70), dp(42)));
        parent.addView(inputRow, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout tools = keyRow();
        tools.addView(actionKey("发送手机剪贴板", this::sendClipboard), keyLp(1.8f));
        tools.addView(holdKey("远端 ⌫", KeyEvent.KEYCODE_DEL, true), keyLp(1f));
        tools.addView(tapKey("远端 ↵", KeyEvent.KEYCODE_ENTER, true), keyLp(1f));
        tools.addView(tapKey("Tab", KeyEvent.KEYCODE_TAB, true), keyLp(0.8f));
        tools.addView(tapKey("Esc", KeyEvent.KEYCODE_ESCAPE, true), keyLp(0.8f));
        tools.addView(actionKey("清空", () -> imeInput.getText().clear()), keyLp(0.8f));
        parent.addView(tools, new LinearLayout.LayoutParams(-1, dp(36)));
    }

    private void buildFnPage(LinearLayout parent) {
        // Row 0 on Fn page: Synchronized sticky modifiers so Ctrl+F1, Alt+F2, Ctrl+Shift+F5 work directly here too!
        LinearLayout modRow = keyRow();
        modRow.addView(modifierKey("Ctrl", KeyboardPacket.MODIFIER_CTRL, KeyEvent.KEYCODE_CTRL_LEFT), keyLp(1f));
        modRow.addView(modifierKey("Alt", KeyboardPacket.MODIFIER_ALT, KeyEvent.KEYCODE_ALT_LEFT), keyLp(1f));
        modRow.addView(modifierKey("Shift", KeyboardPacket.MODIFIER_SHIFT, KeyEvent.KEYCODE_SHIFT_LEFT), keyLp(1f));
        modRow.addView(modifierKey("Win", KeyboardPacket.MODIFIER_META, KeyEvent.KEYCODE_META_LEFT), keyLp(1f));
        modRow.addView(tapKey("Esc", KeyEvent.KEYCODE_ESCAPE, true), keyLp(1f));
        modRow.addView(tapKey("Tab", KeyEvent.KEYCODE_TAB, true), keyLp(1f));
        parent.addView(modRow, rowLp());

        LinearLayout f1 = keyRow();
        for (int i = 1; i <= 6; i++) {
            f1.addView(tapKey("F" + i, KeyEvent.KEYCODE_F1 + i - 1, false), keyLp(1f));
        }
        parent.addView(f1, rowLp());

        LinearLayout f2 = keyRow();
        for (int i = 7; i <= 12; i++) {
            f2.addView(tapKey("F" + i, KeyEvent.KEYCODE_F1 + i - 1, false), keyLp(1f));
        }
        parent.addView(f2, rowLp());

        LinearLayout nav = keyRow();
        nav.addView(tapKey("Ins", KeyEvent.KEYCODE_INSERT, true), keyLp(1f));
        nav.addView(holdKey("Del", KeyEvent.KEYCODE_FORWARD_DEL, true), keyLp(1f));
        nav.addView(tapKey("Home", KeyEvent.KEYCODE_MOVE_HOME, true), keyLp(1f));
        nav.addView(tapKey("End", KeyEvent.KEYCODE_MOVE_END, true), keyLp(1f));
        nav.addView(tapKey("PgUp", KeyEvent.KEYCODE_PAGE_UP, true), keyLp(1f));
        nav.addView(tapKey("PgDn", KeyEvent.KEYCODE_PAGE_DOWN, true), keyLp(1f));
        nav.addView(tapKey("PrtSc", KeyEvent.KEYCODE_SCREENSHOT, true), keyLp(1f));
        parent.addView(nav, rowLp());

        LinearLayout edit = keyRow();
        edit.addView(comboKey("复制", KeyEvent.KEYCODE_C, KeyboardPacket.MODIFIER_CTRL), keyLp(1f));
        edit.addView(comboKey("粘贴", KeyEvent.KEYCODE_V, KeyboardPacket.MODIFIER_CTRL), keyLp(1f));
        edit.addView(comboKey("剪切", KeyEvent.KEYCODE_X, KeyboardPacket.MODIFIER_CTRL), keyLp(1f));
        edit.addView(comboKey("撤销", KeyEvent.KEYCODE_Z, KeyboardPacket.MODIFIER_CTRL), keyLp(1f));
        edit.addView(comboKey("全选", KeyEvent.KEYCODE_A, KeyboardPacket.MODIFIER_CTRL), keyLp(1f));
        edit.addView(comboKey("保存", KeyEvent.KEYCODE_S, KeyboardPacket.MODIFIER_CTRL), keyLp(1f));
        parent.addView(edit, rowLp());

        LinearLayout sys = keyRow();
        sys.addView(comboKey("桌面 Win+D", KeyEvent.KEYCODE_D, KeyboardPacket.MODIFIER_META), keyLp(1f));
        sys.addView(comboKey("切换 Alt+Tab", KeyEvent.KEYCODE_TAB, KeyboardPacket.MODIFIER_ALT), keyLp(1f));
        sys.addView(comboKey("窗口 Win+Tab", KeyEvent.KEYCODE_TAB, KeyboardPacket.MODIFIER_META), keyLp(1f));
        sys.addView(comboKey("关闭 Alt+F4", KeyEvent.KEYCODE_F4, KeyboardPacket.MODIFIER_ALT), keyLp(1f));
        sys.addView(comboKey("任务管理", KeyEvent.KEYCODE_ESCAPE, KeyboardPacket.MODIFIER_CTRL | KeyboardPacket.MODIFIER_SHIFT), keyLp(1f));
        sys.addView(comboKey("Ctrl+Alt+Del", KeyEvent.KEYCODE_FORWARD_DEL, KeyboardPacket.MODIFIER_CTRL | KeyboardPacket.MODIFIER_ALT), keyLp(1f));
        parent.addView(sys, new LinearLayout.LayoutParams(-1, dp(35)));
    }

    private void sendImeText(boolean withEnter) {
        String text = imeInput.getText().toString();
        if (!text.isEmpty()) {
            game.sendSessionText(text);
            imeInput.getText().clear();
        }
        if (withEnter) {
            game.sendSessionKeyTap(KeyEvent.KEYCODE_ENTER, 0);
        }
    }

    private void sendClipboard() {
        ClipboardManager cb = (ClipboardManager) game.getSystemService(Context.CLIPBOARD_SERVICE);
        if (cb == null || !cb.hasPrimaryClip()) {
            Toast.makeText(game, "剪贴板为空", Toast.LENGTH_SHORT).show();
            return;
        }
        ClipData clip = cb.getPrimaryClip();
        if (clip == null || clip.getItemCount() == 0) {
            Toast.makeText(game, "剪贴板为空", Toast.LENGTH_SHORT).show();
            return;
        }
        CharSequence seq = clip.getItemAt(0).coerceToText(game);
        String text = seq == null ? "" : seq.toString();
        if (text.isEmpty()) {
            Toast.makeText(game, "剪贴板无可用文本", Toast.LENGTH_SHORT).show();
            return;
        }
        String[] lines = text.replace("\r\n", "\n").replace('\r', '\n').split("\n", -1);
        if (lines.length <= 40) {
            for (int i = 0; i < lines.length; i++) {
                if (!lines[i].isEmpty()) {
                    game.sendSessionText(lines[i]);
                }
                if (i + 1 < lines.length) {
                    game.sendSessionKeyTap(KeyEvent.KEYCODE_ENTER, 0);
                }
            }
            Toast.makeText(game, "已发送剪贴板文本", Toast.LENGTH_SHORT).show();
            return;
        }
        // Pace multi-line pastes so moonlight-common-c's 150-packet input queue never overflows.
        Toast.makeText(game, "正在分批发送剪贴板文本…", Toast.LENGTH_SHORT).show();
        final int[] index = {0};
        Runnable pump = new Runnable() {
            @Override
            public void run() {
                if (!game.canSendSessionInput()) {
                    return;
                }
                int sent = 0;
                while (index[0] < lines.length && sent < 15) {
                    int i = index[0]++;
                    if (!lines[i].isEmpty()) {
                        game.sendSessionText(lines[i]);
                    }
                    if (i + 1 < lines.length) {
                        game.sendSessionKeyTap(KeyEvent.KEYCODE_ENTER, 0);
                    }
                    sent++;
                }
                if (index[0] < lines.length) {
                    handler.postDelayed(this, 800);
                } else {
                    Toast.makeText(game, "已发送剪贴板文本", Toast.LENGTH_SHORT).show();
                }
            }
        };
        handler.post(pump);
    }

    private TextView specKey(KeySpec spec) {
        TextView btn = makeKeyView(spec.normal, 0);
        pcKeys.add(new KeySlot(btn, spec));

        btn.setOnTouchListener((v, event) -> {
            int action = event.getActionMasked();
            if (action == MotionEvent.ACTION_DOWN) {
                v.setPressed(true);
                v.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP);
                int activeMods = armedModifiers | lockedModifiers;
                if (fnMode && spec.fnLabel != null && spec.fnCode != KeyEvent.KEYCODE_UNKNOWN) {
                    game.sendSessionKeyTap(spec.fnCode, activeMods);
                    consumeArmedModifiers();
                } else if (symbolMode) {
                    int mods = activeMods | (spec.symbolNeedsShift ? KeyboardPacket.MODIFIER_SHIFT : 0);
                    game.sendSessionKeyTap(spec.symbolCode, mods);
                    consumeArmedModifiers();
                } else if (activeMods != 0) {
                    game.sendSessionKeyTap(spec.normalCode, activeMods);
                    consumeArmedModifiers();
                } else {
                    releaseHeldKey();
                    activeHeldKey = spec.normalCode;
                    game.sendSessionKeyDown(spec.normalCode);
                }
                return true;
            }
            if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
                v.setPressed(false);
                if (activeHeldKey == spec.normalCode) {
                    game.sendSessionKeyUp(spec.normalCode);
                    activeHeldKey = KeyEvent.KEYCODE_UNKNOWN;
                }
                return true;
            }
            return true;
        });
        return btn;
    }

    private TextView holdKey(String label, int keyCode, boolean subtle) {
        TextView btn = makeKeyView(label, subtle ? 1 : 0);
        final Runnable[] repeater = new Runnable[1];
        repeater[0] = () -> {
            if (btn.isPressed() && shown) {
                game.sendSessionKeyTap(keyCode, armedModifiers | lockedModifiers);
                handler.postDelayed(repeater[0], 65);
            }
        };
        btn.setOnTouchListener((v, event) -> {
            switch (event.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    v.setPressed(true);
                    v.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP);
                    game.sendSessionKeyTap(keyCode, armedModifiers | lockedModifiers);
                    consumeArmedModifiers();
                    handler.postDelayed(repeater[0], 360);
                    return true;
                case MotionEvent.ACTION_UP:
                case MotionEvent.ACTION_CANCEL:
                    v.setPressed(false);
                    handler.removeCallbacks(repeater[0]);
                    return true;
                default:
                    return true;
            }
        });
        return btn;
    }

    private TextView tapKey(String label, int keyCode, boolean subtle) {
        TextView btn = makeKeyView(label, subtle ? 1 : 0);
        btn.setOnClickListener(v -> {
            v.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP);
            game.sendSessionKeyTap(keyCode, armedModifiers | lockedModifiers);
            consumeArmedModifiers();
        });
        return btn;
    }

    private TextView accentTapKey(String label, int keyCode) {
        TextView btn = makeKeyView(label, 2);
        btn.setOnClickListener(v -> {
            v.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP);
            game.sendSessionKeyTap(keyCode, armedModifiers | lockedModifiers);
            consumeArmedModifiers();
        });
        return btn;
    }

    private TextView comboKey(String label, int keyCode, int comboMods) {
        TextView btn = makeKeyView(label, 1);
        btn.setTextSize(11.5f);
        btn.setOnClickListener(v -> {
            v.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP);
            game.sendSessionKeyTap(keyCode, comboMods);
        });
        return btn;
    }

    private TextView actionKey(String label, Runnable action) {
        TextView btn = makeKeyView(label, 1);
        btn.setOnClickListener(v -> {
            v.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP);
            action.run();
        });
        return btn;
    }

    private TextView accentActionKey(String label, Runnable action) {
        TextView btn = makeKeyView(label, 2);
        btn.setOnClickListener(v -> {
            v.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP);
            action.run();
        });
        return btn;
    }

    private TextView modifierKey(String label, int flag, int keyCode) {
        TextView btn = makeKeyView(label, 1);
        modButtons.add(new ModButton(btn, flag));
        final long[] lastTapMs = {0L};
        btn.setOnClickListener(v -> {
            v.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP);
            long now = System.currentTimeMillis();
            if ((lockedModifiers & flag) != 0) {
                lockedModifiers &= ~flag;
                armedModifiers &= ~flag;
            } else if ((armedModifiers & flag) != 0 && (now - lastTapMs[0]) < 380) {
                armedModifiers &= ~flag;
                lockedModifiers |= flag;
            } else {
                armedModifiers ^= flag;
            }
            lastTapMs[0] = now;
            renderModifierButtons();
            refreshKeyLabels();
        });
        btn.setOnLongClickListener(v -> {
            v.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);
            armedModifiers &= ~flag;
            lockedModifiers &= ~flag;
            renderModifierButtons();
            refreshKeyLabels();
            game.sendSessionKeyTap(keyCode, 0);
            return true;
        });
        return btn;
    }

    private void consumeArmedModifiers() {
        if (armedModifiers != 0) {
            armedModifiers = 0;
            renderModifierButtons();
            refreshKeyLabels();
        }
    }

    private void releaseHeldKey() {
        if (activeHeldKey != KeyEvent.KEYCODE_UNKNOWN) {
            game.sendSessionKeyUp(activeHeldKey);
            activeHeldKey = KeyEvent.KEYCODE_UNKNOWN;
        }
    }

    private void renderModifierButtons() {
        for (ModButton mb : modButtons) {
            boolean locked = (lockedModifiers & mb.flag) != 0;
            boolean armed = (armedModifiers & mb.flag) != 0;
            if (locked) {
                mb.view.setBackground(keyBg(KEY_ACCENT_COLORS[opacityMode], Color.WHITE));
                mb.view.setTextColor(Color.WHITE);
            } else if (armed) {
                mb.view.setBackground(keyBg(KEY_ACCENT_COLORS[opacityMode], ACCENT));
                mb.view.setTextColor(Color.WHITE);
            } else {
                mb.view.setBackground(keyBg(KEY_MOD_COLORS[opacityMode], KEY_STROKE_COLORS[opacityMode]));
                mb.view.setTextColor(INK);
            }
        }
    }

    private void refreshKeyLabels() {
        boolean shiftActive = ((armedModifiers | lockedModifiers) & KeyboardPacket.MODIFIER_SHIFT) != 0;
        for (KeySlot slot : pcKeys) {
            if (fnMode && slot.spec.fnLabel != null) {
                slot.view.setText(slot.spec.fnLabel);
            } else if (symbolMode) {
                slot.view.setText(slot.spec.symbol);
            } else {
                boolean isLetter = slot.spec.normal.length() == 1
                        && Character.isLetter(slot.spec.normal.charAt(0));
                boolean useShifted = isLetter ? (capsLock ^ shiftActive) : shiftActive;
                slot.view.setText(useShifted ? slot.spec.shifted : slot.spec.normal);
            }
        }
        if (capsBtn != null) {
            capsBtn.setBackground(keyBg(
                    capsLock ? KEY_ACCENT_COLORS[opacityMode] : KEY_MOD_COLORS[opacityMode],
                    capsLock ? Color.WHITE : KEY_STROKE_COLORS[opacityMode]
            ));
        }
        if (fnBtn != null) {
            fnBtn.setBackground(keyBg(
                    fnMode ? KEY_ACCENT_COLORS[opacityMode] : KEY_MOD_COLORS[opacityMode],
                    fnMode ? Color.WHITE : KEY_STROKE_COLORS[opacityMode]
            ));
        }
        if (symBtn != null) {
            symBtn.setBackground(keyBg(
                    symbolMode ? KEY_ACCENT_COLORS[opacityMode] : KEY_MOD_COLORS[opacityMode],
                    symbolMode ? Color.WHITE : KEY_STROKE_COLORS[opacityMode]
            ));
        }
    }

    private TextView headerChip(String label, Runnable action) {
        TextView view = new TextView(game);
        view.setText(label);
        view.setTextColor(INK);
        view.setTextSize(12);
        view.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        view.setGravity(Gravity.CENTER);
        view.setOnClickListener(v -> action.run());
        return view;
    }

    private TextView makeKeyView(String label, int kind) {
        TextView view = new TextView(game);
        view.setText(label);
        view.setTextColor(INK);
        view.setTextSize(kind == 1 ? 11.5f : 13.5f);
        view.setTypeface(Typeface.DEFAULT, kind != 0 ? Typeface.BOLD : Typeface.NORMAL);
        view.setGravity(Gravity.CENTER);
        view.setMaxLines(1);
        view.setFocusable(false);
        styledKeys.add(new KeyBinding(view, kind));
        return view;
    }

    private LinearLayout keyRow() {
        LinearLayout row = new LinearLayout(game);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        return row;
    }

    private LinearLayout.LayoutParams rowLp() {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, dp(35));
        lp.bottomMargin = dp(4);
        return lp;
    }

    private LinearLayout.LayoutParams keyLp(float weight) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, weight);
        lp.setMargins(dp(2), 0, dp(2), 0);
        return lp;
    }

    private RippleDrawable keyBg(int fill, int stroke) {
        return new RippleDrawable(ColorStateList.valueOf(0x44ffffff), chipBg(fill, stroke, 7), null);
    }

    private GradientDrawable chipBg(int fill, int stroke, int radiusDp) {
        GradientDrawable gd = new GradientDrawable();
        gd.setColor(fill);
        gd.setCornerRadius(dp(radiusDp));
        if (stroke != 0) {
            gd.setStroke(dp(1), stroke);
        }
        return gd;
    }

    private int dp(int value) {
        return Math.round(value * game.getResources().getDisplayMetrics().density);
    }
}
