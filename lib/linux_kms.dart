import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

enum KmsState { absent, ready, outdated, blocked, unavailable }

enum KmsAction { status, install, remove }

class LinuxKms {
  const LinuxKms._(this.state, [this.directory]);

  final KmsState state;
  final Directory? directory;

  static Directory get bundle => Directory.fromUri(
    File(Platform.resolvedExecutable).parent.uri.resolve('libexec/sunshine'),
  );

  @Native<Int32 Function()>(symbol: 'sm_kms_installer_fd')
  external static int _installerFd();

  static const _pkexec = '/usr/bin/pkexec';
  static const _unavailable = '无法使用内置 KMS 组件。请检查安装包完整性和系统权限。';

  factory LinuxKms.fromStatus(int code, String output) => switch (code) {
    0 when RegExp(r'^/opt/sm-remote-kms/[0-9]+$').hasMatch(output.trim()) =>
      LinuxKms._(KmsState.ready, Directory(output.trim())),
    10 => const LinuxKms._(KmsState.absent),
    11 => const LinuxKms._(KmsState.outdated),
    12 => const LinuxKms._(KmsState.blocked),
    _ => const LinuxKms._(KmsState.unavailable),
  };

  Directory? forCapture(String capture) {
    if (capture == 'kms' && state != KmsState.ready) {
      throw StateError(switch (state) {
        KmsState.unavailable => _unavailable,
        KmsState.blocked => '系统禁止使用 KMS 权限。请检查 /opt 挂载选项和应用沙箱限制。',
        KmsState.outdated => 'KMS 组件需要更新。请打开「被控设置」重新授权并保存。',
        _ => 'KMS 尚未授权。请打开「被控设置」授权并保存，或将捕获方式改为自动。',
      });
    }
    return capture.isEmpty || capture == 'kms' ? directory : null;
  }

  // Only the settings page requests a change. Startup never calls pkexec.
  static Future<LinuxKms> run(KmsAction action) async {
    final fd = _installerFd();
    final helper = '/proc/$pid/fd/$fd';
    try {
      if (fd < 0) return const LinuxKms._(KmsState.unavailable);
      if (action != KmsAction.status) {
        await _authorize(helper, action == KmsAction.install);
      }
      final result = await Process.run(helper, ['status']);
      final status = LinuxKms.fromStatus(
        result.exitCode,
        result.stdout as String,
      );
      if ((action == KmsAction.install && status.state != KmsState.ready) ||
          (action == KmsAction.remove && status.state != KmsState.absent)) {
        throw StateError(_unavailable);
      }
      return status;
    } on ProcessException {
      if (action == KmsAction.status) {
        return const LinuxKms._(KmsState.unavailable);
      }
      throw StateError('无法启动 KMS 授权程序。请检查 polkit 和安装包。');
    } on FileSystemException {
      throw StateError('无法读取内置 KMS 组件，请检查安装包是否完整。');
    }
  }

  static Future<void> _authorize(String helper, bool install) async {
    if (!await File(_pkexec).exists()) {
      throw StateError('系统缺少 pkexec。请安装 polkit 并启用桌面认证代理，或使用自动捕获。');
    }
    final process = await Process.start(_pkexec, [
      '--disable-internal-agent',
      helper,
      install ? 'install-sm-remote-kms' : 'remove-sm-remote-kms',
    ]);
    final errors = process.stderr.drain<void>();
    final output = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    final input = process.stdin;
    // A rejected payload may close the pipe during a write. The installer's
    // exit status distinguishes a bad digest from an authorization failure.
    final closed = input.done.then<void>((_) {}, onError: (Object _) {});
    try {
      await for (final line in output) {
        if (install && line == 'ready') {
          await input.addStream(_payload(helper));
          break;
        }
      }
    } on SocketException {
      // Read the result below.
    } finally {
      await input.close().catchError((Object _) {});
      await closed;
      await errors;
    }
    final code = await process.exitCode;
    if (code != 0) throw StateError(authorizationError(code));
  }

  static String authorizationError(int code) => switch (code) {
    126 => '已取消 KMS 授权。',
    127 => '系统未批准 KMS 授权。请检查管理员权限和桌面认证代理。',
    12 => '/opt 不允许执行程序或授予文件权限，无法安装 KMS 组件。',
    13 => 'KMS 组件校验失败，请重新下载完整安装包。',
    _ => '无法更新 KMS 授权。请检查 /opt 是否可写并支持文件权限和 ACL。',
  };

  // Read the FUSE mount as its owner. The installer independently verifies
  // file names, sizes and digests from the manifest compiled into its image.
  static Stream<List<int>> _payload(String helper) async* {
    final result = await Process.run(helper, ['files']);
    if (result.exitCode != 0) throw StateError(_unavailable);
    final root = bundle.path;
    for (final path in const LineSplitter().convert(result.stdout as String)) {
      final file = File('$root/$path');
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await file.resolveSymbolicLinks() != file.path) {
        throw StateError(authorizationError(13));
      }
      yield* file.openRead();
    }
  }
}
