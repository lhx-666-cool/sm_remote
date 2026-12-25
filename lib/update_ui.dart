import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_theme.dart';
import 'app_update.dart';

class StartupCheck extends StatefulWidget {
  const StartupCheck({required this.child, super.key});

  final Widget child;

  @override
  State<StartupCheck> createState() => _StartupCheckState();
}

class _StartupCheckState extends State<StartupCheck> {
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    AppUpdate? update;
    try {
      update = await AppUpdate.check(timeout: const Duration(seconds: 3));
    } catch (_) {
      // LAN access and unattended host startup must work offline.
    }
    if (!mounted) return;
    setState(() => _checking = false);
    if (update != null && update.available) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('发现新版本 v${update.latest}'),
          duration: const Duration(seconds: 12),
          persist: false,
          action: SnackBarAction(
            label: '前往 GitHub',
            onPressed: () => _openReleases(context),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_checking) return widget.child;
    return const Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppBrand(),
            SizedBox(height: 22),
            SizedBox(
              width: 164,
              child: LinearProgressIndicator(
                minHeight: 3,
                borderRadius: AppRadii.control,
                backgroundColor: AppColors.line,
              ),
            ),
            SizedBox(height: 12),
            Text('正在检查更新…', style: AppStyles.caption),
          ],
        ),
      ),
    );
  }
}

Future<void> showUpdateDialog(BuildContext context) {
  late final check = AppUpdate.check();
  return showDialog<void>(
    context: context,
    builder: (dialog) => FutureBuilder<AppUpdate>(
      future: check,
      builder: (context, snapshot) {
        final update = snapshot.data;
        final message = switch (update) {
          null when snapshot.hasError => '检查更新失败，请稍后重试或前往 GitHub 查看。',
          null => '正在检查更新…',
          AppUpdate(:final current, :final latest, available: true) =>
            '发现新版本 v$latest\n当前版本 v$current',
          AppUpdate(:final current) => '当前版本 v$current，已是最新版本。',
        };
        return AlertDialog(
          title: const Text('检查更新'),
          scrollable: true,
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('关闭'),
            ),
            if (snapshot.hasError || update?.available == true)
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
