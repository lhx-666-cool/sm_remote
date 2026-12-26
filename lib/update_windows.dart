import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode, visibleForTesting;

@visibleForTesting
bool windowsInstallAllowed(String executable, Map<String, String> environment) {
  final path = executable.toLowerCase();
  if (!RegExp(r'^[a-z]:\\.+\\sm_remote\.exe$').hasMatch(path) ||
      path.endsWith(r'\build\windows\x64\runner\release\sm_remote.exe') ||
      path.split('\\').skip(1).any(_unsafeComponent)) {
    return false;
  }
  for (final key in const [
    'SystemRoot',
    'ProgramFiles',
    'ProgramFiles(x86)',
    'ProgramW6432',
    'ProgramData',
  ]) {
    final system = environment[key];
    if (system != null && path.startsWith('${system.toLowerCase()}\\')) {
      return false;
    }
  }
  return true;
}

// Win32 normalizes trailing spaces/dots and accepts device and 8.3 aliases.
final _invalidName = RegExp(r'[\x00-\x1f<>:"/|?*]|[. ]$|~[0-9]');
final _deviceName = RegExp(
  r'^(con|prn|aux|nul|conin\$|conout\$|(?:com|lpt)[0-9¹²³]) *(\.|$)',
  caseSensitive: false,
);

bool _unsafeComponent(String name) =>
    name.isEmpty || _invalidName.hasMatch(name) || _deviceName.hasMatch(name);

@visibleForTesting
bool windowsReleaseEntryAllowed(String name) {
  final parts = name.split('\\');
  final directory = parts.last.isEmpty;
  if (directory) parts.removeLast();
  if (parts.isEmpty || parts.any(_unsafeComponent)) return false;
  if (parts.length == 1) {
    return directory
        ? name == 'data\\' || name == 'libexec\\'
        : name == 'sm_remote.exe' || name.toLowerCase().endsWith('.dll');
  }
  if (name == r'data\app.so' || name == r'data\icudtl.dat') return true;
  return (directory || parts.length > 2) &&
      ((parts.first == 'data' && parts[1] == 'flutter_assets') ||
          (parts.first == 'libexec' &&
              (parts[1] == 'sunshine' || parts[1] == 'moonlight')));
}

const _manual = 'Windows 自动更新不可用，请手动安装';
const _invalidZip = 'Windows 更新包内容无效，请手动安装';

/// Hands off only after the helper has closed the ZIP, staged the complete
/// release and opened a handle to this process. The caller can then exit.
Future<void> installWindowsUpdate(
  File package, {
  required Future<void> Function() beforeRestart,
}) async {
  final env = Platform.environment;
  final windows = env['SystemRoot'];
  final executable = Platform.resolvedExecutable;
  if (!kReleaseMode ||
      Abi.current() != Abi.windowsX64 ||
      windows == null ||
      !windowsInstallAllowed(executable, env)) {
    throw StateError('仅支持安装在可写目录的 Windows x64 便携正式版，请手动安装');
  }

  final system = '$windows\\System32';
  final Process helper;
  try {
    helper = await Process.start(
      '$system\\WindowsPowerShell\\v1.0\\powershell.exe',
      ['-NoLogo', '-NoProfile', '-NonInteractive', '-Command', _installer],
      workingDirectory: system,
      mode: ProcessStartMode.detachedWithStdio,
    );
  } on ProcessException {
    throw StateError('无法启动 Windows PowerShell，请手动安装');
  }

  // Send paths as data over the pipe. Even the archive names are checked
  // before the helper uses any of them as filesystem paths.
  final lines = StreamIterator(
    helper.stdout.transform(ascii.decoder).transform(const LineSplitter()),
  );
  helper.stderr.drain<void>().ignore();
  helper.stdin.done.ignore();
  Future<String> readStatus() async {
    if (!await lines.moveNext()) throw StateError(_manual);
    return switch (lines.current) {
      'layout' => throw StateError('便携版安装目录不完整或包含链接，请手动安装'),
      'archive' => throw StateError(_invalidZip),
      'access' => throw StateError('更新目录不可写或空间不足，请手动安装'),
      final status => status,
    };
  }

  Future<void> prepare() async {
    helper.stdin
      ..writeln(pid)
      ..writeln(base64Encode(utf8.encode(executable)))
      ..writeln(base64Encode(utf8.encode(package.absolute.path)));
    while (true) {
      final status = await readStatus();
      if (status == 'listed') break;
      if (!status.startsWith('entry ')) throw StateError(_manual);
      final name = utf8.decode(base64Decode(status.substring(6)));
      if (!windowsReleaseEntryAllowed(name)) throw StateError(_invalidZip);
    }
    helper.stdin.writeln('extract');
    if (await readStatus() != 'ready') throw StateError(_manual);
  }

  try {
    await prepare().timeout(
      const Duration(minutes: 5),
      onTimeout: () => throw StateError('准备 Windows 更新超时，请手动安装'),
    );
    await beforeRestart();
    helper.stdin.writeln('commit');
    if (await readStatus().timeout(
          const Duration(seconds: 10),
          onTimeout: () => throw StateError(_manual),
        ) !=
        'waiting') {
      throw StateError(_manual);
    }
  } finally {
    // EOF before commit cancels the transaction, including a failed host stop.
    helper.stdin.close().ignore();
    await lines.cancel();
  }
}

// Keep the same ZIP open from listing through extraction. The helper never
// evaluates a path as PowerShell code or as a wildcard pattern.
const _installer = r'''
$ErrorActionPreference = 'Stop'
$runner = 'sm_remote.exe'
$failure = 'layout'

function Assert-Bundle($directory) {
  foreach ($name in @($runner, 'flutter_windows.dll', 'data\app.so',
      'data\icudtl.dat', 'data\flutter_assets\AssetManifest.bin',
      'libexec\moonlight\Moonlight.exe', 'libexec\sunshine\sunshine.exe',
      'libexec\sunshine\sm-host-supervisor.exe', 'libexec\sunshine\sm-privacy.exe',
      'libexec\sunshine\zlib1.dll')) {
    $file = [IO.FileInfo]::new([IO.Path]::Combine($directory, $name))
    if (!$file.Exists -or !$file.Length) { throw 'missing file' }
  }
  $exe = [IO.Path]::Combine($directory, $runner)
  $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
  if ($info.IsDebug -or $info.CompanyName -ne 'dev.smremote' -or
      $info.ProductName -ne 'sm_remote') { throw 'wrong application' }
  $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($exe))
  try {
    $reader.BaseStream.Position = 60
    $reader.BaseStream.Position = $reader.ReadUInt32()
    if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne 0x8664) {
      throw 'not x64'
    }
  } finally { $reader.Dispose() }
}

function Assert-Target($name) {
  $target = [IO.Path]::Combine($root, $name)
  $path = $root
  foreach ($part in $name.Split('\')) {
    $path = [IO.Path]::Combine($path, $part)
    try { $attr = [IO.File]::GetAttributes($path) }
    catch [IO.FileNotFoundException] { return }
    catch [IO.DirectoryNotFoundException] { return }
    if ($attr -band [IO.FileAttributes]::ReparsePoint) { throw 'link' }
    if ($attr -band [IO.FileAttributes]::ReadOnly) { throw 'read only' }
    if ([bool]($attr -band [IO.FileAttributes]::Directory) -eq ($path -eq $target)) {
      throw 'conflicting path'
    }
  }
}

function Move-File($source, $destination) {
  for ($attempt = 0; ; $attempt++) {
    try { [IO.File]::Move($source, $destination); return }
    catch {
      $code = $_.Exception.GetBaseException().HResult -band 0xffff
      if ($attempt -ge 20 -or $code -notin 5,32,33) { throw }
      [Threading.Thread]::Sleep(250)
    }
  }
}

try {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  Add-Type -AssemblyName System.Windows.Forms
  $parent = [Diagnostics.Process]::GetProcessById([int][Console]::ReadLine())
  $null = $parent.Handle
  $exe = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([Console]::ReadLine()))
  if (![string]::Equals($parent.MainModule.FileName, $exe, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'unexpected parent'
  }
  $root = [IO.Path]::GetDirectoryName($exe)
  $package = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([Console]::ReadLine()))
  $folder = [IO.DirectoryInfo]::new($root)
  if ([IO.DriveInfo]::new($folder.Root.FullName).DriveType -notin 'Fixed','Removable') {
    throw 'non-local volume'
  }
  while ($folder) {
    if ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'link' }
    $folder = $folder.Parent
  }
  Assert-Bundle $root
  $failure = 'access'
  if ([IO.File]::GetAttributes($root) -band [IO.FileAttributes]::ReadOnly) { throw 'read only' }
  $candidate = [IO.Path]::Combine($root, '.sm-' + [IO.Path]::GetRandomFileName())
  if ([IO.Directory]::Exists($candidate)) { throw 'conflicting directory' }
  $work = [IO.Directory]::CreateDirectory($candidate).FullName
  $stage = [IO.Path]::Combine($work, 'new')
  $backup = [IO.Path]::Combine($work, 'old')
  $null = [IO.Directory]::CreateDirectory($stage)
  $null = [IO.Directory]::CreateDirectory($backup)
  $files = [Collections.Generic.List[string]]::new()
  $failure = 'archive'
  $zip = [IO.Compression.ZipFile]::OpenRead($package)
  try {
    if ($zip.Entries.Count -gt 30000) { throw 'too many entries' }
    $total = 0L
    $limit = 2147483648 # 2 GiB
    foreach ($entry in $zip.Entries) {
      $total += $entry.Length
      $kind = ($entry.ExternalAttributes -shr 16) -band 0xf000
      if ($total -gt $limit -or ($entry.ExternalAttributes -band 0x400) -or
          $kind -notin 0,0x4000,0x8000) { throw 'invalid entry' }
      $name = $entry.FullName.Replace('/','\')
      [Console]::WriteLine('entry ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($name)))
    }
    [Console]::WriteLine('listed')
    if ([Console]::ReadLine() -ne 'extract') { return }
    # Enforce the size limit while inflating, even for forged ZIP metadata.
    $buffer = [byte[]]::new(262144)
    foreach ($entry in $zip.Entries) {
      $name = $entry.FullName.Replace('/','\')
      if ($name.EndsWith('\')) { continue }
      $failure = 'access'
      Assert-Target $name
      $out = [IO.Path]::Combine($stage, $name)
      $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($out))
      $stream = [IO.File]::Open($out, 'CreateNew', 'Write')
      try {
        $source = $entry.Open()
        try {
          while (($count = $source.Read($buffer, 0, $buffer.Length)) -gt 0) {
            if ($stream.Position + $count -gt $entry.Length) { throw 'overflow' }
            $stream.Write($buffer, 0, $count)
          }
          if ($stream.Position -ne $entry.Length) { throw 'short entry' }
        } finally { $source.Dispose() }
      } finally { $stream.Dispose() }
      if ($name -ne $runner) { $files.Add($name) }
    }
  } finally { $zip.Dispose() }
  $failure = 'archive'
  Assert-Bundle $stage
  [Console]::WriteLine('ready')
  if ([Console]::ReadLine() -ne 'commit') { return }
  [Console]::WriteLine('waiting')
  $committed = $true
  if (!$parent.WaitForExit(60000)) { throw 'parent still running' }

  # Take the runner offline first and restore it last. Only paths from this
  # ZIP participate, so neighboring user files never enter the transaction.
  $saved = [Collections.Generic.Stack[string]]::new()
  $placed = [Collections.Generic.Stack[string]]::new()
  $files.Insert(0, $runner)
  foreach ($name in $files) {
    $target = [IO.Path]::Combine($root, $name)
    Assert-Target $name
    if ([IO.File]::Exists($target)) {
      $old = [IO.Path]::Combine($backup, $name)
      $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($old))
      Move-File $target $old
      $saved.Push($name)
    }
  }
  $files.Reverse()
  foreach ($name in $files) {
    Assert-Target $name
    $target = [IO.Path]::Combine($root, $name)
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
    Move-File ([IO.Path]::Combine($stage, $name)) $target
    $placed.Push($name)
  }
  $launch = [Diagnostics.ProcessStartInfo]::new([IO.Path]::Combine($root, $runner))
  $launch.UseShellExecute = $false
  $launch.WorkingDirectory = $root
  $app = [Diagnostics.Process]::Start($launch)
  if ($app.WaitForExit(3000)) { throw 'startup failed' }
} catch {
  if (!$committed) { [Console]::WriteLine($failure); return }
  foreach ($name in $placed) {
    try { Move-File ([IO.Path]::Combine($root, $name)) ([IO.Path]::Combine($stage, $name)) }
    catch { $keep = $true }
  }
  foreach ($name in $saved) {
    try { Move-File ([IO.Path]::Combine($backup, $name)) ([IO.Path]::Combine($root, $name)) }
    catch { $keep = $true }
  }
  $message = '更新失败，已保留原版本。请关闭占用程序后重试或手动安装。'
  if ($keep) { $message = '更新失败，无法完全还原。请手动安装，备份位于 ' + $backup }
  $null = [Windows.Forms.MessageBox]::Show($message, 'SM 远程')
} finally {
  if ($work -and !$keep -and [IO.Directory]::Exists($work)) {
    [IO.Directory]::Delete($work, $true)
  }
}
''';
