import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'desktop_session.dart';
import 'device.dart';
import 'stream_settings.dart';

class Session {
  static const _native = MethodChannel('dev.smremote/session');
  bool _active = false;

  Future<void> connect(
    NavigatorState navigator,
    Device device, {
    required bool viewOnly,
    required String appName,
    required ValueChanged<bool> onStreamingChanged,
  }) async {
    if (_active) throw StateError('已有连接正在进行');
    _active = true;
    DialogRoute<void>? pinRoute;
    void hidePin() {
      final route = pinRoute;
      if (route != null && route.isActive) navigator.removeRoute(route);
      pinRoute = null;
    }

    try {
      final settings = device.streamOverride ?? await StreamSettings.load();
      final targetApp = appName.trim().isEmpty ? 'Desktop' : appName.trim();
      if (Platform.isAndroid) {
        _native.setMethodCallHandler((call) async {
          if (call.method == 'streamingChanged') {
            onStreamingChanged(call.arguments as bool);
          }
        });
        await _native.invokeMethod<void>('connect', {
          'host': device.host,
          'port': device.port,
          'hostName': device.name,
          'appName': targetApp,
          ...settings.options,
          'viewOnly': viewOnly,
        });
      } else {
        await connectDesktop(
          device.host,
          (pin) async {
            hidePin();
            if (!navigator.mounted) {
              cancelDesktopPairing();
              return;
            }
            final route = DialogRoute<void>(
              context: navigator.context,
              barrierDismissible: false,
              builder: (context) {
                final colors = context.colors;
                return PopScope(
                  canPop: false,
                  child: AlertDialog(
                    title: const Text('配对此设备'),
                    scrollable: true,
                    content: SizedBox(
                      width: 360,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '在「${device.name}」上打开 SM 远程的「本机被控」，选择配对请求并输入以下配对码。',
                          ),
                          const SizedBox(height: 18),
                          Container(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: AppRadii.card,
                            ),
                            child: SelectableText(
                              pin,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colors.primary,
                                fontSize: 32,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 8,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () {
                          cancelDesktopPairing();
                          hidePin();
                        },
                        child: const Text('取消配对'),
                      ),
                    ],
                  ),
                );
              },
            );
            pinRoute = route;
            unawaited(navigator.push(route));
          },
          hidePin: hidePin,
          onStreamingChanged: onStreamingChanged,
          port: device.port,
          width: settings.width,
          height: settings.height,
          fps: settings.fps,
          bitrate: settings.bitrate,
          playHostAudio: settings.playHostAudio,
          absoluteMouse: settings.absoluteMouse,
          viewOnly: viewOnly,
          appName: targetApp,
          displayMode: settings.displayMode.cliValue,
          videoDecoder: settings.videoDecoder.cliValue,
          diagnostics: settings.diagnostics,
        );
      }
    } on PlatformException catch (error) {
      throw Exception(error.message ?? '连接失败');
    } finally {
      if (Platform.isAndroid) _native.setMethodCallHandler(null);
      hidePin();
      _active = false;
    }
  }
}
