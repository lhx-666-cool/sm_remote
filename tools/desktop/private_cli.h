// SPDX-License-Identifier: GPL-3.0-or-later
// Included by the pinned Moonlight-Qt main.cpp. Reuse upstream host discovery,
// PIN pairing, certificate pinning, app selection and streaming.
#pragma once

#include <QJsonDocument>
#include <QJsonObject>
#include <QTimer>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <thread>
#ifdef Q_OS_WIN
#include <io.h>
#else
#include <unistd.h>
#endif

namespace PrivateCli {

// All protocol callbacks use the Qt application thread.
static bool reportedError = false;
static std::atomic<bool> pairingActive{false};

inline void event(const QByteArray& line)
{
    std::fprintf(stdout, "%s\n", line.constData());
    std::fflush(stdout);
}

inline void error(const QString& message)
{
    // One record even when the translated message contains newlines.
    reportedError = true;
    event("ERROR " + message.toUtf8().toBase64());
}

inline void fail(const QString& message)
{
    error(message);
    QCoreApplication::exit(1);
}

inline void done()
{
    event("OK");
    QCoreApplication::exit(0);
}

inline void emitReconnect(const QJsonObject& settings)
{
    const QByteArray json = QJsonDocument(settings).toJson(QJsonDocument::Compact);
    event("RECONNECT " + json.toBase64());
}

inline void watchParent()
{
    // Dart holds stdin open for the lifetime of this command. Closing the
    // runner, including a crash, closes the pipe. The Qt thread may currently
    // be inside the blocking SDL input loop, so wake both event loops.
    if (qEnvironmentVariableIsSet("SM_REMOTE_PARENT_PIPE")) {
        std::thread([] {
            // Do not hold stdin's FILE lock while the C runtime exits.
            char ignored;
#ifdef Q_OS_WIN
            (void)_read(0, &ignored, 1);
#else
            (void)::read(STDIN_FILENO, &ignored, 1);
#endif
            LiInterruptConnection();
            SDL_Event quit{};
            quit.type = SDL_QUIT;
            SDL_PushEvent(&quit);
            QMetaObject::invokeMethod(qApp, "quit", Qt::QueuedConnection);
            if (pairingActive.load(std::memory_order_relaxed)) {
                std::this_thread::sleep_for(std::chrono::milliseconds(300));
            }
            else {
                std::this_thread::sleep_for(std::chrono::seconds(5));
            }
            std::_Exit(1);
        }).detach();
    }
}

inline void start(QGuiApplication& app, GlobalCommandLineParser::ParseResult action,
                  ComputerManager& computers, QQuickWindow& window)
{
    auto* prefs = StreamingPreferences::get();
    app.setQuitOnLastWindowClosed(false);
    if (action == GlobalCommandLineParser::PairRequested) {
        pairingActive.store(true, std::memory_order_relaxed);
        PairCommandLineParser parser;
        parser.parse(app.arguments());
        auto* pair = new CliPair::Launcher(parser.getHost(), parser.getPredefinedPin(), &app);
        QObject::connect(pair, &CliPair::Launcher::pairing, &app,
                         [](QString, QString pin) { event("PIN " + pin.toLatin1()); });
        QObject::connect(pair, &CliPair::Launcher::failed, &app, fail);
        QObject::connect(pair, &CliPair::Launcher::success, &app, done);
        QTimer::singleShot(0, pair, [pair, &computers] { pair->execute(&computers); });
    }
    else if (action == GlobalCommandLineParser::StreamRequested) {
        StreamCommandLineParser parser;
        parser.parse(app.arguments(), prefs);
        LiSetInputStreamEnabled(!parser.isViewOnly());
        auto* launcher = new CliStartStream::Launcher(parser.getHost(), parser.getAppName(), prefs, &app);
        QObject::connect(launcher, &CliStartStream::Launcher::failed, &app, fail);
        QObject::connect(launcher, &CliStartStream::Launcher::appQuitRequired, &app,
                         [](QString name) { fail(QObject::tr("Quit %1 on the host before starting another app.").arg(name)); });
        QObject::connect(launcher, &CliStartStream::Launcher::sessionCreated, &app,
                         [&app, &window](QString, Session* session) {
            session->setParent(&app);
            QObject::connect(session, &Session::displayLaunchError, &app, error);
            QObject::connect(session, &Session::connectionStarted, &app, [] { event("CONNECTED"); });
            QObject::connect(session, &Session::reconnectRequested, &app, emitReconnect);
            QObject::connect(session, &Session::stageFailed, &app,
                             [](QString stage, int code, QString ports) {
                error(QObject::tr("%1 failed (%2). Check ports %3.").arg(stage).arg(code).arg(ports));
            });
            // DeferredSessionCleanupTask emits this after LiStopConnection().
            QObject::connect(session, &Session::readyForDeletion, &app, [] {
                if (reportedError) QCoreApplication::exit(1);
                else done();
            }, Qt::QueuedConnection);
            if (session->initialize(&window)) {
                session->start();
            }
            else {
                // A more specific displayLaunchError may already have been sent.
                if (reportedError) QCoreApplication::exit(1);
                else fail(QObject::tr("Cannot initialize streaming on this computer."));
            }
        });
        QTimer::singleShot(0, launcher, [launcher, &computers] { launcher->execute(&computers); });
    }
    else {
        QTimer::singleShot(0, &app, [] { fail(QStringLiteral("Expected pair or stream")); });
    }
    watchParent();
}

} // namespace PrivateCli
