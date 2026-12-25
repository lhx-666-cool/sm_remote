// SPDX-License-Identifier: GPL-3.0-or-later
// In-window floating toolbar rendered via Moonlight's OverlayManager.
// Works across X11, Wayland, Windows, and macOS in windowed and fullscreen modes.
#pragma once

#include <QColor>
#include <QFont>
#include <QFontMetrics>
#include <QGuiApplication>
#include <QImage>
#include <QJsonObject>
#include <QPainter>
#include <QPainterPath>
#include <QRect>
#include <QString>
#include <QVector>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <functional>

#include "SDL_compat.h"
#include <SDL_vulkan.h>
#ifdef Q_OS_DARWIN
#include <SDL_metal.h>
#endif

#include <Limelight.h>
#include "settings/streamingpreferences.h"
#include "backend/nvaddress.h"
#include "session_tool.h"

class DesktopToolbar {
public:
    struct Callbacks {
        std::function<void()> toggleFullscreen;
        std::function<void(StreamingPreferences::WindowMode)> setDisplayMode;
        std::function<StreamingPreferences::WindowMode()> getDisplayMode;
        std::function<bool()> isFullscreen;
        std::function<bool()> isAudioMuted;
        std::function<void(bool)> setAudioMuted;
        std::function<bool()> isViewOnly;
        std::function<void(bool)> setViewOnly;
        std::function<bool()> isAbsoluteMouse;
        std::function<void()> toggleMouseMode;
        std::function<bool()> isStatsOverlayEnabled;
        std::function<void(bool)> setStatsOverlayEnabled;
        std::function<void()> takeScreenshot;
        std::function<void()> pasteClipboard;
        std::function<void(short vkCode, char modifiers)> sendKeyCombo;
        std::function<void()> minimizeWindow;
        std::function<void()> disconnect;
        std::function<void(const QJsonObject& settings)> reconnectWithSettings;
        std::function<void(SDL_Surface* surface)> pushOverlaySurface;
        std::function<void(bool)> setCursorOverride;
    };

    DesktopToolbar(SDL_Window* window, StreamingPreferences* prefs, const NvAddress& address,
                   const QSslCertificate& pin, Callbacks callbacks)
        : m_Address(address), m_Pin(pin),
          m_Window(window),
          m_Prefs(prefs),
          m_Callbacks(std::move(callbacks)),
          m_ActiveWidth(prefs ? prefs->width : 1920),
          m_ActiveHeight(prefs ? prefs->height : 1080),
          m_ActiveFps(prefs ? prefs->fps : 60),
          m_ActiveBitrate(prefs ? prefs->bitrateKbps : 8000),
          m_ActivePlayHostAudio(prefs ? prefs->playAudioOnHost : false)
    {
        syncDraftFromActive();
        render();
    }

    ~DesktopToolbar()
    {
        setCursorOverride(false);
        if (m_Callbacks.pushOverlaySurface) {
            m_Callbacks.pushOverlaySurface(nullptr);
        }
    }

    void onWindowChanged()
    {
        render();
    }

    void showToast(const QString& text, bool isError = false, Uint32 durationMs = 2600)
    {
        m_ToastText = text;
        m_ToastError = isError;
        m_ToastUntilMs = SDL_GetTicks() + durationMs;
        render();
    }

    void tick()
    {
        for (auto* tool : {&m_Privacy, &m_Clipboard}) {
            const auto message = tool->tick();
            if (!message.isEmpty()) showToast(message, !tool->active());
        }
        if (!m_ToastText.isEmpty() && SDL_TICKS_PASSED(SDL_GetTicks(), m_ToastUntilMs)) {
            m_ToastText.clear();
            render();
        }
    }

    void toggleFromHotkey()
    {
        if (!m_Expanded) {
            m_Expanded = true;
            m_OpenPanel = Panel::None;
            setCursorOverride(true);
        } else {
            m_Expanded = false;
            m_OpenPanel = Panel::None;
            m_HoveredId = -1;
            setCursorOverride(false);
        }
        render();
    }

    bool handleKeyEvent(const SDL_KeyboardEvent* event)
    {
        if (event->type == SDL_KEYDOWN && event->keysym.sym == SDLK_ESCAPE) {
            if (m_OpenPanel != Panel::None) {
                m_OpenPanel = Panel::None;
                m_HoveredId = -1;
                if (!m_HoveringUi) {
                    setCursorOverride(false);
                }
                render();
                return true;
            }
        }
        return false;
    }

    bool handleMouseMotion(const SDL_MouseMotionEvent* event)
    {
        if (SDL_GetRelativeMouseMode() == SDL_TRUE) {
            return false;
        }
        // Dragging a remote window across the bar must still reach the host.
        if (event->state & ~m_UiButtons) return false;
        int lx = event->x - m_OriginX;
        int ly = event->y - m_OriginY;
        bool inside = isPointInUi(lx, ly);
        int hovered = inside ? hitTest(lx, ly) : -1;

        bool cursorNeeded = inside || m_OpenPanel != Panel::None;
        setCursorOverride(cursorNeeded);

        if (inside != m_HoveringUi || hovered != m_HoveredId) {
            m_HoveringUi = inside;
            m_HoveredId = hovered;
            render();
        }
        return inside || m_OpenPanel != Panel::None || (event->state & m_UiButtons);
    }

    bool handleMouseButton(const SDL_MouseButtonEvent* event)
    {
        if (event->button < SDL_BUTTON_LEFT || event->button > SDL_BUTTON_X2) return false;
        const Uint32 button = SDL_BUTTON(event->button);
        const int lx = event->x - m_OriginX;
        const int ly = event->y - m_OriginY;

        // Route the release to whoever received the press, even if the pointer
        // crossed the bar or the press itself dismissed a panel.
        if (event->type == SDL_MOUSEBUTTONUP) {
            if (!(m_UiButtons & button)) return false;
            m_UiButtons &= ~button;
            if (event->button == SDL_BUTTON_LEFT && m_PressedId >= 0) {
                const int pressedId = m_PressedId;
                m_PressedId = -1;
                if (SDL_GetRelativeMouseMode() == SDL_FALSE && hitTest(lx, ly) == pressedId) {
                    triggerAction(pressedId);
                } else {
                    render();
                }
            }
            return true;
        }

        m_UiButtons &= ~button;
        if (event->button == SDL_BUTTON_LEFT) m_PressedId = -1;
        if (SDL_GetRelativeMouseMode() == SDL_TRUE) return false;

        if (!isPointInUi(lx, ly)) {
            const bool dismissPanel = m_OpenPanel != Panel::None;
            if (dismissPanel) m_UiButtons |= button;
            if (dismissPanel || (m_Expanded && !m_Pinned)) {
                m_OpenPanel = Panel::None;
                if (!m_Pinned) m_Expanded = false;
                m_HoveredId = -1;
                m_HoveringUi = false;
                setCursorOverride(false);
                render();
            }
            // Outside clicks pass through when only the bar is visible.
            return dismissPanel;
        }

        m_UiButtons |= button;
        if (event->button == SDL_BUTTON_LEFT) {
            m_PressedId = hitTest(lx, ly);
            render();
        }
        return true;
    }

    bool handleMouseWheel(const SDL_MouseWheelEvent*)
    {
        return m_HoveringUi || m_OpenPanel != Panel::None;
    }

    void handleMouseLeave()
    {
        if (m_HoveringUi || m_HoveredId != -1 || m_PressedId != -1) {
            m_HoveringUi = false;
            m_HoveredId = -1;
            m_PressedId = -1;
            if (m_OpenPanel == Panel::None) {
                setCursorOverride(false);
            }
            render();
        }
    }

private:
    enum class Panel {
        None,
        Quality,
        Shortcuts,
    };

    enum ActionId {
        ActExpand = 1,
        ActCollapse,
        ActToggleQualityPanel,
        ActToggleFullscreen,
        ActToggleMute,
        ActToggleViewOnly,
        ActScreenshot,
        ActToggleShortcutsPanel,
        ActDisconnect,

        // Quality panel actions
        ActPresetSmooth,
        ActPresetHd,
        ActPresetUhd,
        ActPresetOriginal,
        ActRes720,
        ActRes1080,
        ActRes1440,
        ActRes4K,
        ActFps30,
        ActFps60,
        ActFps90,
        ActFps120,
        ActFps144,
        ActModeWindowed,
        ActModeBorderless,
        ActModeFullscreen,
        ActToggleHostAudio,
        ActApplyQuality,

        // Shortcuts & tools panel actions
        ActKeyCtrlAltDel,
        ActKeyWinD,
        ActKeyAltTab,
        ActKeyTaskMgr,
        ActKeyWinL,
        ActPasteClipboard,
        ActPrivacy,
        ActClipboardSync,
        ActToggleMouseMode,
        ActToggleStats,
        ActMinimize,
        ActTogglePin,
    };

    struct HitItem {
        int id = 0;
        QRect rect;
        bool enabled = true;
    };

    void syncDraftFromActive()
    {
        m_DraftWidth = m_ActiveWidth;
        m_DraftHeight = m_ActiveHeight;
        m_DraftFps = m_ActiveFps;
        m_DraftBitrate = m_ActiveBitrate;
        m_DraftPlayHostAudio = m_ActivePlayHostAudio;
    }

    bool hasQualityChanges() const
    {
        return m_DraftWidth != m_ActiveWidth ||
               m_DraftHeight != m_ActiveHeight ||
               m_DraftFps != m_ActiveFps ||
               m_DraftBitrate != m_ActiveBitrate ||
               m_DraftPlayHostAudio != m_ActivePlayHostAudio;
    }

    QString resolutionLabel(int w, int h) const
    {
        if (w == 1280 && h == 720) return QStringLiteral("720p");
        if (w == 1920 && h == 1080) return QStringLiteral("1080p");
        if (w == 2560 && h == 1440) return QStringLiteral("1440p");
        if (w == 3840 && h == 2160) return QStringLiteral("4K");
        return QStringLiteral("%1x%2").arg(w).arg(h);
    }

    QString bitrateLabel(int kbps) const
    {
        if (kbps % 1000 == 0) {
            return QStringLiteral("%1M").arg(kbps / 1000);
        }
        return QStringLiteral("%1M").arg(QString::number(kbps / 1000.0, 'f', 1));
    }

    QString displayModeCliValue(StreamingPreferences::WindowMode mode) const
    {
        switch (mode) {
        case StreamingPreferences::WM_FULLSCREEN:
            return QStringLiteral("fullscreen");
        case StreamingPreferences::WM_FULLSCREEN_DESKTOP:
            return QStringLiteral("borderless");
        case StreamingPreferences::WM_WINDOWED:
        default:
            return QStringLiteral("windowed");
        }
    }

    QString videoDecoderCliValue() const
    {
        if (!m_Prefs) return QStringLiteral("auto");
        switch (m_Prefs->videoDecoderSelection) {
        case StreamingPreferences::VDS_FORCE_HARDWARE:
            return QStringLiteral("hardware");
        case StreamingPreferences::VDS_FORCE_SOFTWARE:
            return QStringLiteral("software");
        case StreamingPreferences::VDS_AUTO:
        default:
            return QStringLiteral("auto");
        }
    }

    void setCursorOverride(bool active)
    {
        if (m_CursorOverride != active) {
            m_CursorOverride = active;
            if (m_Callbacks.setCursorOverride) {
                m_Callbacks.setCursorOverride(active);
            }
        }
    }

    void queryWindowMetrics(int& winW, int& winH, double& dpr) const
    {
        winW = 1280;
        winH = 720;
        dpr = 1.0;
        if (!m_Window) {
            return;
        }
        SDL_GetWindowSize(m_Window, &winW, &winH);
        int drawW = winW;
        int drawH = winH;
        Uint32 flags = SDL_GetWindowFlags(m_Window);
        if (flags & SDL_WINDOW_OPENGL) {
            SDL_GL_GetDrawableSize(m_Window, &drawW, &drawH);
        } else if (flags & SDL_WINDOW_VULKAN) {
            SDL_Vulkan_GetDrawableSize(m_Window, &drawW, &drawH);
#ifdef Q_OS_DARWIN
        } else if (flags & SDL_WINDOW_METAL) {
            SDL_Metal_GetDrawableSize(m_Window, &drawW, &drawH);
#endif
        } else if (SDL_Renderer* r = SDL_GetRenderer(m_Window)) {
            SDL_GetRendererOutputSize(r, &drawW, &drawH);
        }
        if (winW > 0 && drawW > 0) {
            dpr = std::clamp(static_cast<double>(drawW) / static_cast<double>(winW), 1.0, 4.0);
        }
    }

    bool isPointInUi(int lx, int ly) const
    {
        if (m_BarRect.contains(lx, ly)) return true;
        if (!m_PanelRect.isNull() && m_PanelRect.contains(lx, ly)) return true;
        return false;
    }

    int hitTest(int lx, int ly) const
    {
        for (const auto& item : m_Hits) {
            if (item.enabled && item.rect.contains(lx, ly)) {
                return item.id;
            }
        }
        return -1;
    }

    void triggerAction(int id)
    {
        switch (id) {
        case ActExpand:
            m_Expanded = true;
            m_OpenPanel = Panel::None;
            render();
            return;
        case ActCollapse:
            m_Expanded = false;
            m_OpenPanel = Panel::None;
            m_HoveredId = -1;
            m_HoveringUi = false;
            setCursorOverride(false);
            render();
            return;
        case ActToggleQualityPanel:
            if (m_OpenPanel == Panel::Quality) {
                m_OpenPanel = Panel::None;
            } else {
                syncDraftFromActive();
                m_OpenPanel = Panel::Quality;
            }
            render();
            return;
        case ActToggleShortcutsPanel:
            m_OpenPanel = (m_OpenPanel == Panel::Shortcuts) ? Panel::None : Panel::Shortcuts;
            render();
            return;
        case ActToggleFullscreen:
            m_OpenPanel = Panel::None;
            if (m_Callbacks.toggleFullscreen) {
                m_Callbacks.toggleFullscreen();
            }
            render();
            return;
        case ActToggleMute:
            if (m_Callbacks.isAudioMuted && m_Callbacks.setAudioMuted) {
                bool next = !m_Callbacks.isAudioMuted();
                m_Callbacks.setAudioMuted(next);
                showToast(next ? QStringLiteral("已静音本机声音") : QStringLiteral("已恢复本机声音"));
            }
            return;
        case ActToggleViewOnly:
            if (m_Callbacks.isViewOnly && m_Callbacks.setViewOnly) {
                bool next = !m_Callbacks.isViewOnly();
                if (next) {
                    m_Privacy.stop();
                    m_Clipboard.stop();
                }
                m_Callbacks.setViewOnly(next);
                showToast(next ? QStringLiteral("已切换至仅观看模式") : QStringLiteral("已恢复远程控制"));
            }
            return;
        case ActScreenshot:
            m_OpenPanel = Panel::None;
            if (m_Callbacks.takeScreenshot) {
                m_Callbacks.takeScreenshot();
            }
            render();
            return;
        case ActDisconnect:
            m_OpenPanel = Panel::None;
            if (m_Callbacks.disconnect) {
                m_Callbacks.disconnect();
            }
            return;

        // Quality draft controls
        case ActPresetSmooth:   m_DraftBitrate = 4000;  render(); return;
        case ActPresetHd:       m_DraftBitrate = 8000;  render(); return;
        case ActPresetUhd:      m_DraftBitrate = 14000; render(); return;
        case ActPresetOriginal: m_DraftBitrate = 30000; render(); return;

        case ActRes720:  m_DraftWidth = 1280; m_DraftHeight = 720;  render(); return;
        case ActRes1080: m_DraftWidth = 1920; m_DraftHeight = 1080; render(); return;
        case ActRes1440: m_DraftWidth = 2560; m_DraftHeight = 1440; render(); return;
        case ActRes4K:   m_DraftWidth = 3840; m_DraftHeight = 2160; render(); return;

        case ActFps30:  m_DraftFps = 30;  render(); return;
        case ActFps60:  m_DraftFps = 60;  render(); return;
        case ActFps90:  m_DraftFps = 90;  render(); return;
        case ActFps120: m_DraftFps = 120; render(); return;
        case ActFps144: m_DraftFps = 144; render(); return;

        case ActModeWindowed:
            if (m_Callbacks.setDisplayMode) {
                m_Callbacks.setDisplayMode(StreamingPreferences::WM_WINDOWED);
            }
            render();
            return;
        case ActModeBorderless:
            if (m_Callbacks.setDisplayMode) {
                m_Callbacks.setDisplayMode(StreamingPreferences::WM_FULLSCREEN_DESKTOP);
            }
            render();
            return;
        case ActModeFullscreen:
            if (m_Callbacks.setDisplayMode) {
                m_Callbacks.setDisplayMode(StreamingPreferences::WM_FULLSCREEN);
            }
            render();
            return;

        case ActToggleHostAudio:
            m_DraftPlayHostAudio = !m_DraftPlayHostAudio;
            render();
            return;

        case ActApplyQuality: {
            if (!hasQualityChanges()) {
                m_OpenPanel = Panel::None;
                render();
                return;
            }
            QJsonObject payload;
            payload[QStringLiteral("width")] = m_DraftWidth;
            payload[QStringLiteral("height")] = m_DraftHeight;
            payload[QStringLiteral("fps")] = m_DraftFps;
            payload[QStringLiteral("bitrate")] = m_DraftBitrate;
            payload[QStringLiteral("playHostAudio")] = m_DraftPlayHostAudio;
            payload[QStringLiteral("absoluteMouse")] = m_Callbacks.isAbsoluteMouse ? m_Callbacks.isAbsoluteMouse() : true;
            payload[QStringLiteral("viewOnly")] = m_Callbacks.isViewOnly ? m_Callbacks.isViewOnly() : false;
            StreamingPreferences::WindowMode mode = m_Callbacks.getDisplayMode
                ? m_Callbacks.getDisplayMode()
                : StreamingPreferences::WM_WINDOWED;
            payload[QStringLiteral("displayMode")] = displayModeCliValue(mode);
            payload[QStringLiteral("videoDecoder")] = videoDecoderCliValue();
            payload[QStringLiteral("diagnostics")] = m_Callbacks.isStatsOverlayEnabled
                ? m_Callbacks.isStatsOverlayEnabled()
                : false;
            m_OpenPanel = Panel::None;
            if (m_Callbacks.reconnectWithSettings) {
                m_Callbacks.reconnectWithSettings(payload);
            }
            return;
        }

        // Shortcuts & tools
        case ActKeyCtrlAltDel:
            sendRemoteCombo(0x2E, MODIFIER_CTRL | MODIFIER_ALT | MODIFIER_EXTENDED, QStringLiteral("Ctrl+Alt+Del"));
            return;
        case ActKeyWinD:
            sendRemoteCombo(0x44, MODIFIER_META, QStringLiteral("Win+D"));
            return;
        case ActKeyAltTab:
            sendRemoteCombo(0x09, MODIFIER_ALT, QStringLiteral("Alt+Tab"));
            return;
        case ActKeyTaskMgr:
            sendRemoteCombo(0x1B, MODIFIER_CTRL | MODIFIER_SHIFT, QStringLiteral("Ctrl+Shift+Esc"));
            return;
        case ActKeyWinL:
            sendRemoteCombo(0x4C, MODIFIER_META, QStringLiteral("Win+L"));
            return;
        case ActPrivacy:
        case ActClipboardSync: {
            if (m_Callbacks.isViewOnly && m_Callbacks.isViewOnly()) return;
            auto& tool = id == ActPrivacy ? m_Privacy : m_Clipboard;
            if (tool.pending() || tool.active()) {
                tool.stop();
            } else {
                tool.start(m_Address.address(), m_Address.port() + 2, m_Pin);
            }
            render();
            return;
        }
        case ActPasteClipboard:
            if (m_Callbacks.isViewOnly && m_Callbacks.isViewOnly()) {
                showToast(QStringLiteral("仅观看模式下无法发送剪贴板"), true);
                return;
            }
            m_OpenPanel = Panel::None;
            if (m_Callbacks.pasteClipboard) {
                m_Callbacks.pasteClipboard();
            }
            showToast(QStringLiteral("已发送剪贴板文本"));
            return;
        case ActToggleMouseMode:
            if (m_Callbacks.toggleMouseMode) {
                m_Callbacks.toggleMouseMode();
                bool abs = m_Callbacks.isAbsoluteMouse && m_Callbacks.isAbsoluteMouse();
                showToast(abs ? QStringLiteral("鼠标模式：绝对坐标") : QStringLiteral("鼠标模式：相对锁定 (Ctrl+Alt+Shift+Z 释放)"));
            }
            return;
        case ActToggleStats:
            if (m_Callbacks.isStatsOverlayEnabled && m_Callbacks.setStatsOverlayEnabled) {
                bool next = !m_Callbacks.isStatsOverlayEnabled();
                m_Callbacks.setStatsOverlayEnabled(next);
                render();
            }
            return;
        case ActMinimize:
            m_OpenPanel = Panel::None;
            if (!m_Pinned) {
                m_Expanded = false;
            }
            setCursorOverride(false);
            render();
            if (m_Callbacks.minimizeWindow) {
                m_Callbacks.minimizeWindow();
            }
            return;
        case ActTogglePin:
            m_Pinned = !m_Pinned;
            showToast(m_Pinned ? QStringLiteral("已固定工具栏") : QStringLiteral("已取消固定工具栏"));
            return;
        default:
            return;
        }
    }

    void sendRemoteCombo(short vk, char mods, const QString& label)
    {
        if (m_Callbacks.isViewOnly && m_Callbacks.isViewOnly()) {
            showToast(QStringLiteral("仅观看模式下无法发送按键"), true);
            return;
        }
        m_OpenPanel = Panel::None;
        if (!m_Pinned) {
            m_Expanded = false;
            setCursorOverride(false);
        }
        if (m_Callbacks.sendKeyCombo) {
            m_Callbacks.sendKeyCombo(vk, mods);
        }
        showToast(QStringLiteral("已发送 %1").arg(label));
    }

    QFont uiFont(int pixelSize, QFont::Weight weight = QFont::Normal) const
    {
        QFont font = QGuiApplication::font();
        font.setPixelSize(pixelSize);
        font.setWeight(weight);
        return font;
    }

    void drawPillButton(QPainter& p, const QRect& rect, int id, const QString& label,
                        bool active = false, bool danger = false, bool warn = false,
                        bool enabled = true, int radius = 8)
    {
        m_Hits.push_back({id, rect, enabled});
        bool hovered = enabled && (m_HoveredId == id);
        bool pressed = enabled && (m_PressedId == id);

        QColor bg(0, 0, 0, 0);
        QColor border(0, 0, 0, 0);
        QColor fg(238, 241, 248);

        if (!enabled) {
            fg = QColor(120, 126, 140);
            bg = QColor(42, 45, 56, 120);
        } else if (danger) {
            fg = QColor(255, 130, 136);
            bg = pressed ? QColor(170, 42, 50, 220)
               : hovered ? QColor(140, 38, 46, 180)
                         : QColor(110, 32, 40, 95);
            border = QColor(255, 120, 126, hovered ? 120 : 60);
        } else if (active) {
            fg = QColor(255, 255, 255);
            bg = pressed ? QColor(44, 102, 214, 245)
               : hovered ? QColor(74, 136, 250, 245)
                         : QColor(59, 123, 246, 235);
            border = QColor(126, 174, 255, 160);
        } else if (warn) {
            fg = QColor(255, 214, 128);
            bg = pressed ? QColor(135, 92, 24, 210)
               : hovered ? QColor(120, 82, 22, 185)
                         : QColor(96, 66, 20, 145);
            border = QColor(245, 180, 68, 120);
        } else {
            bg = pressed ? QColor(72, 78, 96, 235)
               : hovered ? QColor(62, 67, 82, 215)
                         : QColor(44, 48, 60, 175);
            border = QColor(255, 255, 255, hovered ? 52 : 20);
        }

        p.setPen(border.alpha() > 0 ? QPen(border, 1.0) : Qt::NoPen);
        p.setBrush(bg);
        p.drawRoundedRect(rect, radius, radius);

        p.setPen(fg);
        p.setFont(uiFont(12, active || danger ? QFont::DemiBold : QFont::Medium));
        p.drawText(rect, Qt::AlignCenter, label);
    }

    void drawBarButton(QPainter& p, const QRect& rect, int id, const QString& label,
                       bool active = false, bool danger = false, bool warn = false)
    {
        m_Hits.push_back({id, rect, true});
        bool hovered = (m_HoveredId == id);
        bool pressed = (m_PressedId == id);

        QColor bg(0, 0, 0, 0);
        QColor fg(235, 238, 246);
        if (danger) {
            fg = QColor(255, 132, 138);
            if (pressed) bg = QColor(170, 42, 50, 210);
            else if (hovered) bg = QColor(142, 38, 46, 170);
        } else if (active) {
            fg = QColor(255, 255, 255);
            bg = pressed ? QColor(45, 102, 214, 240)
               : hovered ? QColor(74, 136, 250, 235)
                         : QColor(59, 123, 246, 215);
        } else if (warn) {
            fg = QColor(255, 210, 120);
            bg = pressed ? QColor(135, 92, 24, 200)
               : hovered ? QColor(115, 78, 22, 175)
                         : QColor(92, 64, 20, 130);
        } else if (pressed) {
            bg = QColor(255, 255, 255, 45);
        } else if (hovered) {
            bg = QColor(255, 255, 255, 28);
        }

        if (bg.alpha() > 0) {
            p.setPen(Qt::NoPen);
            p.setBrush(bg);
            p.drawRoundedRect(rect, 8, 8);
        }
        p.setPen(fg);
        p.setFont(uiFont(12, active || danger ? QFont::DemiBold : QFont::Medium));
        p.drawText(rect, Qt::AlignCenter, label);
    }

    void render()
    {
        if (!m_Callbacks.pushOverlaySurface) {
            return;
        }

        int winW = 1280;
        int winH = 720;
        double dpr = 1.0;
        queryWindowMetrics(winW, winH, dpr);

        m_Hits.clear();
        m_BarRect = QRect();
        m_PanelRect = QRect();

        const bool viewOnly = m_Callbacks.isViewOnly && m_Callbacks.isViewOnly();
        const bool isFs = m_Callbacks.isFullscreen && m_Callbacks.isFullscreen();
        const bool muted = m_Callbacks.isAudioMuted && m_Callbacks.isAudioMuted();
        const bool statsOn = m_Callbacks.isStatsOverlayEnabled && m_Callbacks.isStatsOverlayEnabled();
        const bool absMouse = !m_Callbacks.isAbsoluteMouse || m_Callbacks.isAbsoluteMouse();
        const bool hasToast = !m_ToastText.isEmpty() && !SDL_TICKS_PASSED(SDL_GetTicks(), m_ToastUntilMs);

        // Compute dynamic layout dimensions in logical pixels.
        int logicalW = 0;
        int logicalH = 0;

        const bool compact = winW < 760;
        int barW = 0;
        int barH = 0;
        int barTop = 0;

        struct BarSpec {
            int id;
            QString label;
            int width;
            bool active;
            bool danger;
            bool warn;
        };
        QVector<BarSpec> barSpecs;

        if (!m_Expanded) {
            barW = 112;
            barH = 24;
            barTop = 0;
        } else {
            QFont f = uiFont(12, QFont::Medium);
            QFontMetrics fm(f);
            auto measure = [&](const QString& text, int minW) {
                return std::max(minW, fm.horizontalAdvance(text) + (compact ? 14 : 20));
            };
            const QString qualText = compact
                ? QStringLiteral("画质 ▾")
                : QStringLiteral("画质 %1·%2 ▾").arg(resolutionLabel(m_ActiveWidth, m_ActiveHeight)).arg(m_ActiveFps);
            barSpecs = {
                {ActToggleQualityPanel, qualText, measure(qualText, compact ? 58 : 112), m_OpenPanel == Panel::Quality, false, false},
                {ActToggleFullscreen, isFs ? QStringLiteral("退出全屏") : QStringLiteral("全屏"), measure(isFs ? QStringLiteral("退出全屏") : QStringLiteral("全屏"), 54), isFs, false, false},
                {ActToggleMute, muted ? QStringLiteral("已静音") : QStringLiteral("声音"), measure(muted ? QStringLiteral("已静音") : QStringLiteral("声音"), 50), false, false, muted},
                {ActToggleViewOnly, viewOnly ? QStringLiteral("仅观看") : QStringLiteral("控制中"), measure(viewOnly ? QStringLiteral("仅观看") : QStringLiteral("控制中"), 58), false, false, viewOnly},
                {ActScreenshot, QStringLiteral("截图"), measure(QStringLiteral("截图"), 46), false, false, false},
                {ActToggleShortcutsPanel, QStringLiteral("更多 ▾"), measure(QStringLiteral("更多 ▾"), 58), m_OpenPanel == Panel::Shortcuts, false, false},
                {ActDisconnect, QStringLiteral("断开"), measure(QStringLiteral("断开"), 48), false, true, false},
                {ActCollapse, QStringLiteral("▴"), 28, false, false, false},
            };
            barW = 24; // left padding + status dot + right padding
            for (const auto& spec : barSpecs) {
                barW += spec.width + 4;
            }
            barW = std::min(barW, std::max(320, winW - 16));
            barH = 38;
            barTop = 8;
        }

        int panelW = 0;
        int panelH = 0;
        if (m_Expanded && m_OpenPanel == Panel::Quality) {
            panelW = std::min(430, std::max(320, winW - 24));
            panelH = 318;
        } else if (m_Expanded && m_OpenPanel == Panel::Shortcuts) {
            panelW = std::min(390, std::max(300, winW - 24));
            panelH = 286;
        }

        int toastW = 0;
        int toastH = 0;
        if (hasToast) {
            QFontMetrics fm(uiFont(12, QFont::Medium));
            toastW = std::clamp(fm.horizontalAdvance(m_ToastText) + 32, 120, std::max(240, winW - 24));
            toastH = 30;
        }

        logicalW = std::max({barW, panelW, toastW}) + 16;
        logicalW = std::min(logicalW, std::max(120, winW));
        logicalH = barTop + barH + 6;
        if (panelH > 0) {
            logicalH += 8 + panelH + 6;
        }
        if (toastH > 0) {
            logicalH += 6 + toastH + 6;
        }
        logicalH = std::min(logicalH, std::max(32, winH));

        m_OriginX = std::max(0, (winW - logicalW) / 2);
        m_OriginY = 0;

        int physW = std::max(1, static_cast<int>(std::lround(logicalW * dpr)));
        int physH = std::max(1, static_cast<int>(std::lround(logicalH * dpr)));

        QImage image(physW, physH, QImage::Format_ARGB32);
        image.setDevicePixelRatio(dpr);
        image.fill(Qt::transparent);

        QPainter p(&image);
        p.setRenderHint(QPainter::Antialiasing, true);
        p.setRenderHint(QPainter::TextAntialiasing, true);

        const QColor bgPanel(22, 24, 32, 238);
        const QColor borderColor(255, 255, 255, 42);
        const QColor mutedInk(158, 165, 182);
        const QColor ink(240, 243, 250);
        const QColor dotColor = viewOnly ? QColor(255, 204, 110) : QColor(73, 223, 136);

        if (!m_Expanded) {
            int x = (logicalW - barW) / 2;
            m_BarRect = QRect(x, 0, barW, barH);
            m_Hits.push_back({ActExpand, m_BarRect, true});

            QPainterPath path;
            path.moveTo(x, 0);
            path.lineTo(x + barW, 0);
            path.lineTo(x + barW, barH - 10);
            path.quadTo(x + barW, barH, x + barW - 10, barH);
            path.lineTo(x + 10, barH);
            path.quadTo(x, barH, x, barH - 10);
            path.closeSubpath();

            bool hovered = (m_HoveredId == ActExpand);
            p.setPen(QPen(QColor(255, 255, 255, hovered ? 80 : 38), 1.0));
            p.setBrush(hovered ? QColor(34, 38, 50, 240) : QColor(20, 22, 30, 198));
            p.drawPath(path);

            p.setPen(Qt::NoPen);
            p.setBrush(dotColor);
            p.drawEllipse(QRectF(x + 14, (barH - 7) / 2.0, 7, 7));

            p.setPen(hovered ? QColor(255, 255, 255) : QColor(224, 228, 238));
            p.setFont(uiFont(11, QFont::Medium));
            p.drawText(QRect(x + 24, 0, barW - 28, barH), Qt::AlignCenter, QStringLiteral("工具栏 ▾"));
        } else {
            int bx = (logicalW - barW) / 2;
            m_BarRect = QRect(bx, barTop, barW, barH);
            p.setPen(QPen(borderColor, 1.0));
            p.setBrush(bgPanel);
            p.drawRoundedRect(m_BarRect, 12, 12);

            // Status dot on left
            p.setPen(Qt::NoPen);
            p.setBrush(dotColor);
            p.drawEllipse(QRectF(bx + 10, barTop + (barH - 7) / 2.0, 7, 7));

            int cx = bx + 22;
            const int btnH = 28;
            const int btnY = barTop + (barH - btnH) / 2;
            for (const auto& spec : barSpecs) {
                if (cx + spec.width > bx + barW - 4) break;
                QRect r(cx, btnY, spec.width, btnH);
                drawBarButton(p, r, spec.id, spec.label, spec.active, spec.danger, spec.warn);
                cx += spec.width + 4;
            }
        }

        int nextY = barTop + barH + 8;

        if (m_Expanded && m_OpenPanel == Panel::Quality && panelW > 0) {
            int px = (logicalW - panelW) / 2;
            m_PanelRect = QRect(px, nextY, panelW, panelH);
            p.setPen(QPen(borderColor, 1.0));
            p.setBrush(bgPanel);
            p.drawRoundedRect(m_PanelRect, 14, 14);

            const int pad = 16;
            const int innerW = panelW - pad * 2;
            int y = nextY + 14;

            // Header
            p.setPen(ink);
            p.setFont(uiFont(13, QFont::DemiBold));
            p.drawText(QRect(px + pad, y, innerW, 20), Qt::AlignLeft | Qt::AlignVCenter, QStringLiteral("画质与显示"));
            p.setPen(mutedInk);
            p.setFont(uiFont(11, QFont::Normal));
            QString curSummary = QStringLiteral("当前 %1 · %2fps · %3")
                .arg(resolutionLabel(m_ActiveWidth, m_ActiveHeight))
                .arg(m_ActiveFps)
                .arg(bitrateLabel(m_ActiveBitrate));
            p.drawText(QRect(px + pad, y, innerW, 20), Qt::AlignRight | Qt::AlignVCenter, curSummary);
            y += 28;

            // Bitrate presets
            p.setPen(mutedInk);
            p.setFont(uiFont(11, QFont::Medium));
            p.drawText(QRect(px + pad, y, innerW, 16), Qt::AlignLeft | Qt::AlignVCenter, QStringLiteral("画质预设（码率）"));
            y += 20;
            struct Choice { int id; QString label; bool selected; };
            QVector<Choice> presets = {
                {ActPresetSmooth,   QStringLiteral("流畅 4M"),  m_DraftBitrate == 4000},
                {ActPresetHd,       QStringLiteral("高清 8M"),  m_DraftBitrate == 8000},
                {ActPresetUhd,      QStringLiteral("超清 14M"), m_DraftBitrate == 14000},
                {ActPresetOriginal, QStringLiteral("原画 30M"), m_DraftBitrate == 30000},
            };
            drawRow(p, px + pad, y, innerW, 30, presets);
            y += 38;

            // Resolution
            p.setPen(mutedInk);
            p.setFont(uiFont(11, QFont::Medium));
            p.drawText(QRect(px + pad, y, innerW, 16), Qt::AlignLeft | Qt::AlignVCenter, QStringLiteral("分辨率"));
            y += 20;
            QVector<Choice> resolutions = {
                {ActRes720,  QStringLiteral("720p"),  m_DraftWidth == 1280 && m_DraftHeight == 720},
                {ActRes1080, QStringLiteral("1080p"), m_DraftWidth == 1920 && m_DraftHeight == 1080},
                {ActRes1440, QStringLiteral("1440p"), m_DraftWidth == 2560 && m_DraftHeight == 1440},
                {ActRes4K,   QStringLiteral("4K"),    m_DraftWidth == 3840 && m_DraftHeight == 2160},
            };
            drawRow(p, px + pad, y, innerW, 28, resolutions);
            y += 36;

            // FPS
            p.setPen(mutedInk);
            p.setFont(uiFont(11, QFont::Medium));
            p.drawText(QRect(px + pad, y, innerW, 16), Qt::AlignLeft | Qt::AlignVCenter, QStringLiteral("帧率"));
            y += 20;
            QVector<Choice> rates = {
                {ActFps30,  QStringLiteral("30"),  m_DraftFps == 30},
                {ActFps60,  QStringLiteral("60"),  m_DraftFps == 60},
                {ActFps90,  QStringLiteral("90"),  m_DraftFps == 90},
                {ActFps120, QStringLiteral("120"), m_DraftFps == 120},
                {ActFps144, QStringLiteral("144"), m_DraftFps == 144},
            };
            drawRow(p, px + pad, y, innerW, 28, rates);
            y += 36;

            // Display mode (immediate)
            p.setPen(mutedInk);
            p.setFont(uiFont(11, QFont::Medium));
            p.drawText(QRect(px + pad, y, innerW, 16), Qt::AlignLeft | Qt::AlignVCenter, QStringLiteral("窗口与全屏（即时生效）"));
            y += 20;
            StreamingPreferences::WindowMode curMode = m_Callbacks.getDisplayMode
                ? m_Callbacks.getDisplayMode()
                : StreamingPreferences::WM_WINDOWED;
            QVector<Choice> modes = {
                {ActModeWindowed,   QStringLiteral("窗口模式"),   curMode == StreamingPreferences::WM_WINDOWED},
                {ActModeBorderless, QStringLiteral("无边框全屏"), curMode == StreamingPreferences::WM_FULLSCREEN_DESKTOP},
                {ActModeFullscreen, QStringLiteral("独占全屏"),   curMode == StreamingPreferences::WM_FULLSCREEN},
            };
            drawRow(p, px + pad, y, innerW, 28, modes);
            y += 38;

            // Footer: host audio toggle + apply button
            int audioW = (innerW - 8) / 2;
            int applyW = innerW - 8 - audioW;
            drawPillButton(
                p, QRect(px + pad, y, audioW, 34), ActToggleHostAudio,
                m_DraftPlayHostAudio ? QStringLiteral("被控端：同步发声") : QStringLiteral("被控端：静音运行"),
                m_DraftPlayHostAudio);
            bool dirty = hasQualityChanges();
            drawPillButton(
                p, QRect(px + pad + audioW + 8, y, applyW, 34), ActApplyQuality,
                dirty ? QStringLiteral("应用画质并重连") : QStringLiteral("已应用当前画质"),
                dirty, false, false, true);

            nextY += panelH + 6;
        } else if (m_Expanded && m_OpenPanel == Panel::Shortcuts && panelW > 0) {
            int px = (logicalW - panelW) / 2;
            m_PanelRect = QRect(px, nextY, panelW, panelH);
            p.setPen(QPen(borderColor, 1.0));
            p.setBrush(bgPanel);
            p.drawRoundedRect(m_PanelRect, 14, 14);

            const int pad = 16;
            const int innerW = panelW - pad * 2;
            int y = nextY + 14;

            p.setPen(ink);
            p.setFont(uiFont(13, QFont::DemiBold));
            p.drawText(QRect(px + pad, y, innerW, 20), Qt::AlignLeft | Qt::AlignVCenter, QStringLiteral("快捷组合键与工具"));
            if (viewOnly) {
                p.setPen(QColor(255, 204, 110));
                p.setFont(uiFont(11, QFont::Normal));
                p.drawText(QRect(px + pad, y, innerW, 20), Qt::AlignRight | Qt::AlignVCenter, QStringLiteral("仅观看模式"));
            }
            y += 28;

            p.setPen(mutedInk);
            p.setFont(uiFont(11, QFont::Medium));
            p.drawText(QRect(px + pad, y, innerW, 16), Qt::AlignLeft | Qt::AlignVCenter, QStringLiteral("发送组合键到远程主机"));
            y += 20;

            struct KeySpec { int id; QString label; };
            const QVector<KeySpec> row1 = {
                {ActKeyCtrlAltDel, QStringLiteral("Ctrl+Alt+Del")},
                {ActKeyWinD,       QStringLiteral("显示桌面 Win+D")},
                {ActKeyAltTab,     QStringLiteral("切换窗口 Alt+Tab")},
            };
            const QVector<KeySpec> row2 = {
                {ActKeyTaskMgr,     QStringLiteral("任务管理器")},
                {ActKeyWinL,        QStringLiteral("锁定电脑 Win+L")},
                {ActPasteClipboard, QStringLiteral("粘贴剪贴板")},
            };
            auto drawKeyRow = [&](const QVector<KeySpec>& items) {
                int gap = 6;
                int w = (innerW - gap * (items.size() - 1)) / items.size();
                for (int i = 0; i < items.size(); ++i) {
                    drawPillButton(p, QRect(px + pad + i * (w + gap), y, w, 32), items[i].id, items[i].label,
                                   false, false, false, !viewOnly);
                }
                y += 38;
            };
            drawKeyRow(row1);
            drawKeyRow(row2);

            y += 4;
            p.setPen(mutedInk);
            p.setFont(uiFont(11, QFont::Medium));
            p.drawText(QRect(px + pad, y, innerW, 16), Qt::AlignLeft | Qt::AlignVCenter, QStringLiteral("窗口与输入设置"));
            y += 20;

            int gap = 6;
            int halfW = (innerW - gap) / 2;
            drawPillButton(p, QRect(px + pad, y, halfW, 32), ActToggleMouseMode,
                           absMouse ? QStringLiteral("鼠标：绝对坐标") : QStringLiteral("鼠标：相对锁定"),
                           !absMouse);
            drawPillButton(p, QRect(px + pad + halfW + gap, y, halfW, 32), ActToggleStats,
                           statsOn ? QStringLiteral("性能监控：开启") : QStringLiteral("性能监控：关闭"),
                           statsOn);
            y += 38;
            drawPillButton(p, QRect(px + pad, y, halfW, 32), ActTogglePin,
                           m_Pinned ? QStringLiteral("工具栏：已固定") : QStringLiteral("工具栏：自动收起"),
                           m_Pinned);
            drawPillButton(p, QRect(px + pad + halfW + gap, y, halfW, 32), ActMinimize,
                           QStringLiteral("最小化窗口"));
            y += 38;
            auto drawTool = [&](int x, int id, const QString& name, const DesktopSessionTool& tool) {
                const auto status = tool.pending() ? QStringLiteral("连接中") :
                    tool.active() ? QStringLiteral("开") : QStringLiteral("关");
                drawPillButton(p, QRect(x, y, halfW, 32), id, name + QStringLiteral("：") + status,
                               tool.active(), false, false, !viewOnly);
            };
            drawTool(px + pad, ActPrivacy, QStringLiteral("隐私屏"), m_Privacy);
            drawTool(px + pad + halfW + gap, ActClipboardSync, QStringLiteral("剪贴板同步"), m_Clipboard);

            nextY += panelH + 6;
        }

        if (hasToast && toastW > 0) {
            int tx = (logicalW - toastW) / 2;
            QRect toastRect(tx, nextY, toastW, toastH);
            p.setPen(QPen(m_ToastError ? QColor(255, 120, 126, 150) : QColor(73, 223, 136, 130), 1.0));
            p.setBrush(QColor(22, 24, 32, 232));
            p.drawRoundedRect(toastRect, 15, 15);
            p.setPen(m_ToastError ? QColor(255, 160, 164) : QColor(235, 245, 240));
            p.setFont(uiFont(12, QFont::Medium));
            p.drawText(toastRect, Qt::AlignCenter, m_ToastText);
        }

        p.end();

        // Copy ARGB32 pixels directly into SDL_PIXELFORMAT_ARGB8888 (identical bit layout).
        SDL_Surface* surface = SDL_CreateRGBSurfaceWithFormat(
            0, image.width(), image.height(), 32, SDL_PIXELFORMAT_ARGB8888);
        if (!surface) {
            return;
        }
        const int rowBytes = image.width() * 4;
        for (int row = 0; row < image.height(); ++row) {
            std::memcpy(
                static_cast<uint8_t*>(surface->pixels) + row * surface->pitch,
                image.constScanLine(row),
                static_cast<size_t>(rowBytes));
        }
        m_Callbacks.pushOverlaySurface(surface);
    }

    template <typename ChoiceList>
    void drawRow(QPainter& p, int x, int y, int totalW, int height, const ChoiceList& items)
    {
        if (items.isEmpty()) return;
        const int gap = 6;
        const int w = (totalW - gap * (items.size() - 1)) / items.size();
        for (int i = 0; i < items.size(); ++i) {
            int bx = x + i * (w + gap);
            int bw = (i == items.size() - 1) ? (x + totalW - bx) : w;
            drawPillButton(p, QRect(bx, y, bw, height), items[i].id, items[i].label, items[i].selected);
        }
    }

    const NvAddress m_Address;
    const QSslCertificate m_Pin;
    DesktopSessionTool m_Privacy{DesktopSessionTool::Privacy};
    DesktopSessionTool m_Clipboard{DesktopSessionTool::Clipboard};
    SDL_Window* m_Window = nullptr;
    StreamingPreferences* m_Prefs = nullptr;
    Callbacks m_Callbacks;

    int m_ActiveWidth = 1920;
    int m_ActiveHeight = 1080;
    int m_ActiveFps = 60;
    int m_ActiveBitrate = 8000;
    bool m_ActivePlayHostAudio = false;

    int m_DraftWidth = 1920;
    int m_DraftHeight = 1080;
    int m_DraftFps = 60;
    int m_DraftBitrate = 8000;
    bool m_DraftPlayHostAudio = false;

    bool m_Expanded = false;
    bool m_Pinned = false;
    Panel m_OpenPanel = Panel::None;

    bool m_HoveringUi = false;
    bool m_CursorOverride = false;
    Uint32 m_UiButtons = 0;
    int m_HoveredId = -1;
    int m_PressedId = -1;

    int m_OriginX = 0;
    int m_OriginY = 0;
    QRect m_BarRect;
    QRect m_PanelRect;
    QVector<HitItem> m_Hits;

    QString m_ToastText;
    bool m_ToastError = false;
    Uint32 m_ToastUntilMs = 0;
};
