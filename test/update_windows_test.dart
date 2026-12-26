import 'package:flutter_test/flutter_test.dart';
import 'package:sm_remote/update_windows.dart';

void main() {
  const environment = {
    'SystemRoot': r'C:\Windows',
    'ProgramFiles': r'C:\Program Files',
    'ProgramFiles(x86)': r'C:\Program Files (x86)',
    'ProgramData': r'D:\Shared',
  };

  test('portable paths stay literal and match system directory boundaries', () {
    for (final path in [
      r"D:\Shared files\SM 远程 [1] & O'Brien\sm_remote.exe",
      r'C:\Users\测试\$tools (x64)\SM_REMOTE.EXE',
    ]) {
      expect(windowsInstallAllowed(path, environment), isTrue, reason: path);
    }
    for (final path in [
      r'C:\sm_remote.exe',
      r'\\server\share\sm_remote.exe',
      r'\\?\C:\portable\sm_remote.exe',
      r'C:\portable\renamed.exe',
      r'D:\src\build\windows\x64\runner\Release\sm_remote.exe',
      r'c:\PROGRAM FILES\portable\sm_remote.exe',
      r'C:\PROGRA~1\portable\sm_remote.exe',
      r'C:\Windows\Temp\sm_remote.exe',
      r'D:\shared\app\sm_remote.exe',
      r'D:\app\..\Shared\sm_remote.exe',
    ]) {
      expect(windowsInstallAllowed(path, environment), isFalse, reason: path);
    }
  });

  test('accepts the flat Flutter ZIP and nested bundled runtimes', () {
    for (final name in [
      'sm_remote.exe',
      'flutter_windows.dll',
      'url_launcher_windows_plugin.dll',
      r'data\app.so',
      r'data\icudtl.dat',
      r'data\flutter_assets\AssetManifest.bin',
      'libexec\\',
      'libexec\\sunshine\\assets\\',
      r'libexec\moonlight\licenses\依赖项 [Qt] 6.12\COPYING',
      r'libexec\sunshine\sm-host-supervisor.exe',
    ]) {
      expect(windowsReleaseEntryAllowed(name), isTrue, reason: name);
    }
  });

  test('rejects traversal, device aliases, streams and unrelated files', () {
    for (final name in [
      r'..\sm_remote.exe',
      r'\flutter_windows.dll',
      r'C:\flutter_windows.dll',
      r'data\flutter_assets\..\..\notes.txt',
      r'libexec\sunshine\x/../../sm_remote.exe',
      r'libexec\sunshine\x.\file',
      r'libexec\sunshine\x \file',
      r'libexec\sunshine\\file',
      r'libexec\moonlight\readme.txt:hidden',
      r'libexec\moonlight\COM¹.txt',
      r'libexec\moonlight\AUX .txt',
      r'libexec\moonlight\LICENS~1\notice',
      r'libexec\moonlight\NUL',
      'libexec\\moonlight\\bad\x00name',
      r'Release\sm_remote.exe',
      r'data\notes.txt',
      r'libexec\other\app.exe',
      'update.cmd',
      'readme.txt',
    ]) {
      expect(windowsReleaseEntryAllowed(name), isFalse, reason: name);
    }
  });
}
