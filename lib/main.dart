import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'autostart.dart';
import 'device.dart';
import 'desktop_lifecycle.dart';
import 'device_ui.dart';
import 'host_runtime.dart';
import 'host_settings.dart';
import 'host_ui.dart';
import 'session.dart';
import 'stream_settings.dart';

void main(List<String> args) =>
    runApp(MainApp(autostart: args.contains('--autostart')));

class MainApp extends StatelessWidget {
  const MainApp({this.autostart = false, super.key});

  final bool autostart;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SM 远程',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: AppColors.accent),
        fontFamilyFallback: const [
          'PingFang SC',
          'Microsoft YaHei',
          'Noto Sans CJK SC',
          'sans-serif',
        ],
      ),
      home: _Library(autostart: autostart),
    );
  }
}

class _Library extends StatefulWidget {
  const _Library({required this.autostart});

  final bool autostart;

  @override
  State<_Library> createState() => _LibraryState();
}

class _LibraryState extends State<_Library> {
  final _store = DeviceStore();
  final _session = Session();
  final _host = Platform.isLinux || Platform.isWindows || Platform.isMacOS
      ? HostRuntime()
      : null;
  List<Device>? _devices;
  Object? _loadError;
  Future<void> _saveQueue = Future.value();
  DesktopLifecycle? _desktop;

  @override
  void initState() {
    super.initState();
    final host = _host;
    if (host != null) {
      _desktop = DesktopLifecycle(host, () => context);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(
            _desktop!.initialize().catchError((Object error) {
              if (mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text('后台运行初始化失败：$error')));
              }
            }),
          );
        }
      });
      if (Platform.isLinux && !widget.autostart) {
        unawaited(
          AutoStart.repairLinuxEntry().catchError((Object error) {
            _startupError('修复开机自启失败：$error');
          }),
        );
      }
      unawaited(_maybeAutoStartHost(host));
    }
    _load();
  }

  void _startupError(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _maybeAutoStartHost(HostRuntime host) async {
    try {
      if (!widget.autostart && !(await HostSettings.load()).autoStartHost) {
        return;
      }
      if (mounted) await host.start();
    } catch (error) {
      _startupError('自动开启被控失败：${host.lastError ?? error}');
    }
  }

  @override
  void dispose() {
    _desktop?.dispose();
    _host?.dispose();
    super.dispose();
  }

  Future<void> _openSettings() async {
    try {
      final settings = await StreamSettings.load();
      if (!mounted) return;
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => StreamSettingsDialog(initial: settings),
      );
      if (mounted) setState(() {});
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('暂时无法读取串流设置')));
      }
    }
  }

  Future<void> _load() async {
    try {
      final devices = await _store.load();
      if (mounted) {
        setState(() {
          _devices = devices;
          _loadError = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _loadError = error);
    }
  }

  Future<void> _mutateDevices(
    List<Device> Function(List<Device> current) transform,
  ) {
    final task = _saveQueue.then((_) async {
      final current = _devices ?? const <Device>[];
      final next = transform(current);
      await _store.save(next);
      if (mounted) setState(() => _devices = next);
    });
    _saveQueue = task.catchError((_) {});
    return task;
  }

  Future<void> _updateDevice(Device updated, {String? previousKey}) async {
    final key = previousKey ?? updated.targetKey;
    await _mutateDevices((current) {
      if (key != updated.targetKey &&
          current.any((d) => d.targetKey == updated.targetKey)) {
        throw const FormatException('目标地址与端口已存在');
      }
      return [for (final d in current) d.targetKey == key ? updated : d];
    });
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices;
    if (devices == null) {
      return Scaffold(
        body: Center(
          child: _loadError == null
              ? const CircularProgressIndicator()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('暂时无法读取本机设备列表'),
                    TextButton(onPressed: _load, child: const Text('重试')),
                  ],
                ),
        ),
      );
    }
    return DeviceHome(
      devices: devices,
      onAdd: (device) => _mutateDevices((current) {
        if (current.any((d) => d.targetKey == device.targetKey)) {
          throw const FormatException('该设备已添加');
        }
        return [...current, device];
      }),
      onUpdate: _updateDevice,
      onRemove: (device) => _mutateDevices(
        (current) =>
            current.where((d) => d.targetKey != device.targetKey).toList(),
      ),
      onConnect:
          (
            device, {
            required appName,
            required viewOnly,
            required onStreamingChanged,
          }) => _session.connect(
            Navigator.of(context),
            device,
            appName: appName,
            viewOnly: viewOnly,
            onStreamingChanged: onStreamingChanged,
          ),
      onSettings: _openSettings,
      hostStatus: _host,
      hostEnabled: () => _host?.running ?? false,
      onHost: switch (_host) {
        final HostRuntime host => () => Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => HostPage(runtime: host)),
        ),
        null => null,
      },
    );
  }
}
