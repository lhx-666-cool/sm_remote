import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_theme.dart';
import 'app_update.dart';
import 'update_download.dart';

typedef DesktopInstaller = Future<void> Function(UpdateDownload download);

Future<void> showUpdateDialog(
  BuildContext context, {
  DesktopInstaller? installDesktop,
  Abi? abi,
}) {
  late final check = AppUpdate.check(abi: abi);
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialog) => FutureBuilder<AppUpdate>(
      future: check,
      builder: (context, snapshot) {
        final update = snapshot.data;
        if (update != null && update.available) {
          return _UpdateOffer(update, installDesktop);
        }
        return AlertDialog(
          title: const Text('检查更新'),
          scrollable: true,
          content: Text(switch (update) {
            null when snapshot.hasError => '检查更新失败，请稍后重试或前往 GitHub 查看。',
            null => '正在检查更新…',
            AppUpdate(:final current) => '当前版本 v$current，已是最新版本。',
          }),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('关闭'),
            ),
            if (snapshot.hasError)
              FilledButton(
                onPressed: () => _openReleases(dialog),
                child: const Text('前往 GitHub'),
              ),
          ],
        );
      },
    ),
  );
}

enum _Stage { ready, downloading, installing, submitted, installed }

class _UpdateOffer extends StatefulWidget {
  const _UpdateOffer(this.update, this.installDesktop);

  final AppUpdate update;
  final DesktopInstaller? installDesktop;

  @override
  State<_UpdateOffer> createState() => _UpdateOfferState();
}

class _UpdateOfferState extends State<_UpdateOffer> {
  static const _android = MethodChannel('dev.smremote/update');
  _Stage _stage = _Stage.ready;
  UpdateDownload? _download;
  int _percent = 0;
  bool _shizuku = false;
  String? _error;

  @override
  void dispose() {
    unawaited(_download?.discard());
    super.dispose();
  }

  Future<void> _install(UpdateAsset asset) async {
    if (_stage != _Stage.ready) return;
    final task = _download ??= UpdateDownload(asset);
    setState(() {
      _stage = task.file == null ? _Stage.downloading : _Stage.installing;
      _error = null;
      _percent = 0;
    });
    try {
      if (task.file == null) {
        await task.run((bytes) {
          final percent = bytes * 100 ~/ asset.size;
          if (mounted && !task.cancelled && percent != _percent) {
            setState(() => _percent = percent);
          }
        });
        if (!mounted || task.cancelled) return;
        setState(() => _stage = _Stage.installing);
      }
      if (asset.isApk) {
        final status = await _android.invokeMethod<String>('install', {
          'path': task.file!.path,
          'version': widget.update.latest.toString(),
          'sha256': asset.digest,
          'shizuku': _shizuku,
        });
        if (!mounted) return;
        setState(
          () => _stage = switch (status) {
            'submitted' => _Stage.submitted,
            'installed' => _Stage.installed,
            _ => throw StateError('安装器没有返回有效结果。'),
          },
        );
      } else {
        await widget.installDesktop!(task);
      }
    } catch (error) {
      if (!mounted || (task.cancelled && _stage == _Stage.downloading)) return;
      final code = error is PlatformException ? error.code : null;
      final fallback = code?.startsWith('shizuku_') ?? false;
      final reuseApk =
          fallback ||
          code == 'install_denied' ||
          code == 'installer_unavailable';
      final message = switch (error) {
        PlatformException(:final message) => message ?? '无法启动安装器。',
        FormatException(:final message) => message,
        StateError(:final message) => message,
        TimeoutException() => '操作超时，请检查网络后重试。',
        http.ClientException() => '下载失败，请检查网络或前往 GitHub 下载。',
        FileSystemException() => '无法写入更新文件，请检查剩余空间和目录权限。',
        ProcessException() => '无法运行系统安装工具，请前往 GitHub 手动安装。',
        _ => '更新失败，请重试或前往 GitHub 手动安装。',
      };
      if (!reuseApk) {
        _download = null;
        unawaited(task.discard());
      }
      setState(() {
        if (fallback) _shizuku = false;
        _stage = _Stage.ready;
        _error = fallback ? '$message\n可改用系统安装器，无需重新下载。' : message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final update = widget.update;
    final asset = update.asset;
    final downloading = _stage == _Stage.downloading;
    final installing = _stage == _Stage.installing;
    final ready = _stage == _Stage.ready;
    final canInstall =
        asset != null && (asset.isApk || widget.installDesktop != null);
    return PopScope<void>(
      canPop: !installing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _download?.cancel();
      },
      child: AlertDialog(
        title: const Text('检查更新'),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Text('发现新版本 v${update.latest}\n当前版本 v${update.current}'),
              if (!canInstall)
                const Text('当前安装方式不支持自动更新，或没有可校验的匹配安装包。请前往 GitHub 查看。')
              else ...[
                Text(
                  '${asset.name}  ·  ${(asset.size / (1024 * 1024)).toStringAsFixed(1)}\u00a0MiB',
                  style: context.caption,
                ),
                if (ready && asset.isApk)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _shizuku,
                    onChanged: (value) => setState(() => _shizuku = value),
                    title: const Text('使用 Shizuku 安装'),
                    subtitle: Text(
                      _shizuku ? '需先启动 Shizuku 并授权本应用。' : '使用系统安装器，按系统提示确认。',
                    ),
                  )
                else if (ready)
                  const Text('安装会重启 SM 远程，并断开本机被控连接。'),
                if (downloading) ...[
                  LinearProgressIndicator(value: _percent / 100),
                  Text(_percent == 100 ? '正在校验安装包…' : '正在下载… $_percent%'),
                ],
                if (installing)
                  Text(asset.isApk ? '正在请求安装，请按提示操作…' : '正在准备安装，完成后将自动重启…'),
                if (_stage == _Stage.submitted)
                  const Text('已打开系统安装器，请按系统提示完成安装。'),
                if (_stage == _Stage.installed) const Text('安装完成，请重新打开应用。'),
                if (_error case final message?)
                  Text(message, style: TextStyle(color: context.colors.error)),
              ],
            ],
          ),
        ),
        actions: [
          if (ready)
            TextButton(
              onPressed: () => _openReleases(context),
              child: const Text('前往 GitHub'),
            ),
          if (!installing)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(downloading ? '取消下载' : '关闭'),
            ),
          if (ready && canInstall)
            FilledButton(
              onPressed: () => _install(asset),
              child: Text(_download?.file == null ? '下载并安装' : '安装已下载的更新'),
            ),
        ],
      ),
    );
  }
}

Future<void> _openReleases(BuildContext context) async {
  try {
    if (await launchUrl(releasesPage, mode: LaunchMode.externalApplication)) {
      return;
    }
  } on Exception {
    // Keep the URL accessible when there is no browser handler.
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('无法打开浏览器，请复制链接'),
      scrollable: true,
      content: SelectableText(releasesPage.toString()),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
