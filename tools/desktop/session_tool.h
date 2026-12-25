// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "backend/identitymanager.h"
#include "SDL_compat.h"
#include <QMutex>
#include <QSslSocket>
#include <QThread>
#include <QTimer>
#include <QtEndian>
#include <atomic>

// Session::exec runs the SDL loop instead of the Qt event loop. Keep TLS and
// its timers on a worker, but use the SDL clipboard only on the window thread.
class DesktopSessionTool {
public:
    enum Mode { Privacy = -1, Clipboard = -2 };

    explicit DesktopSessionTool(Mode mode) : m_Mode(mode) {}
    ~DesktopSessionTool() { stop(); }
    bool active() const { return m_Active; }
    bool pending() const { return m_Thread.isRunning() && !m_Active; }

    void start(const QString& address, int port, const QSslCertificate& pin)
    {
        if (port > 65535 || pin.isNull()) {
            notify(QStringLiteral("主机端口或配对证书无效"));
            return;
        }
        auto config = IdentityManager::get()->getSslConfig();
        auto* worker = new QObject();
        worker->moveToThread(&m_Thread);
        QObject::connect(&m_Thread, &QThread::finished, worker, &QObject::deleteLater);
        m_Thread.start();
        QMetaObject::invokeMethod(worker, [this, worker, config, address, port, pin] {
            auto* socket = new QSslSocket(worker);
            auto* timeout = new QTimer(socket);
            auto* poll = new QTimer(socket);
            timeout->setSingleShot(true);
            poll->setSingleShot(true);
            auto fail = [this, socket](const QString& error) {
                if (!m_Failed) {
                    m_Failed = true;
                    socket->abort();
                    notify(error);
                }
            };
            auto lost = [fail] { fail(QStringLiteral("连接中断，请检查被控设置与会话工具端口")); };
            QObject::connect(timeout, &QTimer::timeout, socket, lost);
            QObject::connect(socket, &QSslSocket::errorOccurred, socket, lost);
            QObject::connect(socket, &QSslSocket::disconnected, socket, lost);
            socket->setSslConfiguration(config);
            socket->setReadBufferSize(MaxBytes + 4);
            QObject::connect(socket, &QSslSocket::sslErrors, socket, [socket, pin] {
                if (socket->peerCertificate() == pin) socket->ignoreSslErrors();
            });
            QObject::connect(socket, &QSslSocket::encrypted, socket, [this, socket, pin, timeout, fail] {
                if (socket->peerCertificate() != pin) {
                    fail(QStringLiteral("主机配对证书不匹配"));
                    return;
                }
                socket->setSocketOption(QAbstractSocket::LowDelayOption, 1);
                send(socket, m_Mode);
                timeout->start(6500);
            });
            QObject::connect(poll, &QTimer::timeout, socket, [this, socket, timeout] {
                QByteArray text;
                if (m_Mode == Clipboard) {
                    QMutexLocker lock(&m_Lock);
                    text.swap(m_Outgoing);
                }
                send(socket, text.size());
                if (!text.isEmpty()) socket->write(text);
                timeout->start(6500);
            });
            QObject::connect(socket, &QSslSocket::readyRead, socket, [this, socket, poll, timeout, fail] {
                if (socket->bytesAvailable() < 4) return;
                const auto size = qFromBigEndian<qint32>(socket->peek(4).constData());
                if (size < 0 || size > MaxBytes || (size && (!m_Ready || m_Mode != Clipboard))) {
                    fail(size == -3 ? QStringLiteral("已有设备在使用此功能") :
                         size == -2 ? QStringLiteral("当前显示器或桌面不支持隐私屏") :
                                      QStringLiteral("请先在被控设置中允许此功能"));
                    return;
                }
                if (socket->bytesAvailable() < size + 4) return;
                socket->read(4);
                timeout->stop();
                if (!m_Ready) {
                    m_Ready = true;
                    notify({});
                } else if (size) {
                    QMutexLocker lock(&m_Lock);
                    m_Incoming = socket->read(size);
                    m_Changed = true;
                }
                poll->start(m_Mode == Clipboard ? 600 : 2000);
            });
            timeout->start(5000);
            socket->connectToHostEncrypted(address, port);
        }, Qt::QueuedConnection);
    }

    void stop()
    {
        if (m_Thread.isRunning()) {
            m_Thread.quit();
            m_Thread.wait();
        }
        m_Ready = m_Failed = m_Active = false;
        m_Changed = false;
        m_Error.clear();
        m_Outgoing.clear();
        m_Incoming.clear();
        m_Last.clear();
    }

    // Returns a status message only when the toolbar needs updating.
    QString tick()
    {
        if (!m_Active && !m_Changed) return {};
        const auto now = SDL_GetTicks();
        if (!m_Changed && (m_Mode != Clipboard || !SDL_TICKS_PASSED(now, m_NextRead))) return {};
        m_NextRead = now + 400;
        QString error;
        QByteArray incoming;
        {
            QMutexLocker lock(&m_Lock);
            error = m_Error;
            incoming.swap(m_Incoming);
            m_Changed = false;
        }
        if (!error.isEmpty()) {
            stop();
            return error;
        }
        if (m_Mode == Clipboard) {
            char* text = SDL_GetClipboardText();
            QByteArray local(text);
            SDL_free(text);
            if (local != m_Last && m_Active) {
                QMutexLocker lock(&m_Lock);
                m_Outgoing = local.size() <= MaxBytes ? local : QByteArray();
            } else if (!incoming.isEmpty() && SDL_SetClipboardText(incoming.constData()) == 0) {
                local = incoming;
            }
            m_Last = local;
        }
        if (m_Active) return {};
        m_Active = true;
        return m_Mode == Clipboard ? QStringLiteral("已开启双向文本同步，请勿复制敏感信息") :
                                     QStringLiteral("隐私屏已启动，请确认本机遮挡效果");
    }

private:
    static constexpr int MaxBytes = 65536;
    static void send(QSslSocket* socket, qint32 value)
    {
        const qint32 header = qToBigEndian(value);
        socket->write(reinterpret_cast<const char*>(&header), sizeof(header));
    }
    void notify(const QString& error)
    {
        QMutexLocker lock(&m_Lock);
        m_Error = error;
        m_Changed = true;
    }

    const Mode m_Mode;
    QThread m_Thread;
    QMutex m_Lock;
    std::atomic<bool> m_Changed{false};
    QByteArray m_Outgoing, m_Incoming;
    QString m_Error;
    bool m_Ready = false, m_Failed = false; // worker only
    bool m_Active = false; // SDL only
    Uint32 m_NextRead = 0;
    QByteArray m_Last;
};
