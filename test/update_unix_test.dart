import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sm_remote/update_unix.dart';

void main() {
  test(
    'migration accepts old ad hoc builds but never drops a stable requirement',
    () {
      const requirement =
          'identifier "dev.smremote.smRemote" and anchor apple generic '
          'and certificate leaf[subject.OU] = "A123456789"';
      expect(
        macUpdateRequirement('Signature=adhoc\n# designated => cdhash H"abcd"'),
        isNull,
      );
      for (final prefix in ['', '# ']) {
        expect(
          macUpdateRequirement(
            'Executable=/Applications/SM Remote\n'
            '${prefix}designated => $requirement\nTeamIdentifier=A123456789',
          ),
          requirement,
        );
      }
      expect(
        () => macUpdateRequirement('TeamIdentifier=A123456789'),
        throwsStateError,
      );
      expect(
        () => macUpdateRequirement('Identifier=Signature=adhoc'),
        throwsStateError,
      );
    },
  );

  test(
    'self-signed updates retain the leaf certificate pin without a Team ID',
    () {
      const pin =
          'identifier "dev.smremote.smRemote" and certificate leaf = '
          'H"0123456789abcdef0123456789abcdef01234567"';
      const info = 'Authority=SM Remote Code Signing\nTeamIdentifier=not set';
      expect(macUpdateRequirement('$info\ndesignated => $pin\n'), pin);
      expect(() => macUpdateRequirement(info), throwsStateError);
    },
  );

  test('codesign rejects a different signed application and allows ad hoc migration', () async {
    const installed = '/bin/ls';
    const other = '/bin/cat';
    await verifyMacUpdateIdentity(installed, installed);
    await expectLater(
      verifyMacUpdateIdentity(installed, other),
      throwsStateError,
    );
    final folder = await Directory.systemTemp.createTemp('sm-signature-');
    addTearDown(() => folder.delete(recursive: true));
    final legacy = await File(installed).copy('${folder.path}/old app');
    final signed = await Process.run('/usr/bin/codesign', [
      '--force',
      '--sign',
      '-',
      legacy.path,
    ]);
    expect(signed.exitCode, 0, reason: '${signed.stderr}');
    await expectLater(
      verifyMacUpdateIdentity(installed, legacy.path),
      throwsStateError,
    );
    await verifyMacUpdateIdentity(legacy.path, other);
  }, skip: !Platform.isMacOS);

  group('Linux installer', () {
    late Directory sandbox;
    late Directory installed;
    late Directory release;
    late File package;

    // Standalone system utilities let the real helper exercise exec and its
    // failure path without ever starting SM Remote or using the test executable.
    Future<void> bundle(Directory dir, String utility, String version) async {
      await dir.create();
      await File('/bin/$utility').copy('${dir.path}/sm_remote');
      for (final path in const [
        'lib/libapp.so',
        'lib/libflutter_linux_gtk.so',
        'data/icudtl.dat',
        'data/flutter_assets/AssetManifest.bin',
        'libexec/moonlight/usr/bin/moonlight',
        'libexec/sunshine/usr/bin/sunshine',
        'libexec/sunshine/sm-host-supervisor',
        'libexec/sunshine/sm-privacy',
      ]) {
        final file = File('${dir.path}/$path');
        await file.parent.create(recursive: true);
        await file.writeAsString(version);
      }
    }

    setUp(() async {
      sandbox = await Directory.systemTemp.createTemp('sm-update-test-');
      installed = Directory('${sandbox.path}/SM "\$HOME"; user\'s app');
      release = Directory('${sandbox.path}/bundle');
      package = File('${sandbox.path}/download/update.tar.gz');
      await package.parent.create();
      await bundle(installed, 'true', 'old');
    });
    tearDown(() => sandbox.delete(recursive: true));

    Future<Process> run({
      String? appImage,
      required Future<void> Function() beforeRestart,
    }) async {
      if (appImage == null) {
        final packed = await Process.run('/bin/tar', [
          '-C',
          release.path,
          '-czf',
          package.path,
          '.',
        ]);
        expect(packed.exitCode, 0, reason: '${packed.stderr}');
      }
      return startUnixInstaller(
        package,
        executable: '${installed.path}/sm_remote',
        appImage: appImage,
        beforeRestart: beforeRestart,
        parentPid: 0x7fffffff, // Above Linux pid_max.
        mode: ProcessStartMode.normal,
      );
    }

    Future<void> checkVersion(String version) async {
      for (final path in const [
        'data/icudtl.dat',
        'lib/libapp.so',
        'libexec/sunshine/sm-host-supervisor',
      ]) {
        expect(await File('${installed.path}/$path').readAsString(), version);
      }
      final leftovers = installed.list().where(
        (entry) => entry.path.contains('/.sm-remote-update-'),
      );
      expect(await leftovers.isEmpty, isTrue);
    }

    test(
      'replaces only bundle files and launches in the install folder',
      () async {
        await bundle(release, 'pwd', 'new');
        final notes = File('${installed.path}/notes.txt');
        await notes.writeAsString('keep');
        final process = await run(
          beforeRestart: () async {
            final app = File('${installed.path}/lib/libapp.so');
            expect(await app.readAsString(), 'old');
            await package.parent.delete(recursive: true);
          },
        );
        final cwd = await utf8.decoder.bind(process.stdout).join();
        expect(
          await process.exitCode,
          0,
          reason: await utf8.decoder.bind(process.stderr).join(),
        );
        expect(cwd.trim(), installed.path);
        expect(await notes.readAsString(), 'keep');
        await checkVersion('new');
      },
    );

    test('restores all entries if launching the replacement fails', () async {
      await bundle(release, 'false', 'new');
      final process = await run(beforeRestart: () async {});
      expect(await process.exitCode, isNot(0));
      expect(
        await File('${installed.path}/sm_remote').readAsBytes(),
        await File('/bin/true').readAsBytes(),
      );
      await checkVersion('old');
    });

    test('aborts and cleans up when the host cannot stop', () async {
      await bundle(release, 'pwd', 'new');
      const failure = FileSystemException('host did not stop');
      await expectLater(
        run(beforeRestart: () async => throw failure),
        throwsA(same(failure)),
      );
      await checkVersion('old');
    });

    test('refuses an empty host helper before stopping the host', () async {
      await bundle(release, 'pwd', 'new');
      await File('${release.path}/libexec/sunshine/sm-privacy')
          .writeAsString('');
      await expectLater(
        run(beforeRestart: () async => fail('incomplete bundle')),
        throwsStateError,
      );
      await checkVersion('old');
    });

    test('rejects an archive link before stopping the host', () async {
      await bundle(release, 'pwd', 'new');
      await Link('${release.path}/data/link').create('../../outside');
      await expectLater(
        run(beforeRestart: () async => fail('unsafe archive')),
        throwsStateError,
      );
      await checkVersion('old');
    });

    test('preserves unrelated files inside a shared data folder', () async {
      await bundle(release, 'pwd', 'new');
      final extra = File('${installed.path}/data/personal.txt');
      await extra.writeAsString('keep');
      await expectLater(
        run(beforeRestart: () async => fail('ambiguous bundle')),
        throwsStateError,
      );
      expect(await extra.readAsString(), 'keep');
      await checkVersion('old');
    });

    test(
      'updates a renamed AppImage without touching its mounted executable',
      () async {
        final target = await File('/bin/true')
            .copy('${sandbox.path}/SM 远程.AppImage');
        final original = await target.readAsBytes();
        original.setAll(8, [65, 73, 2]);
        await target.writeAsBytes(original);
        final replacement = await File('/bin/pwd').readAsBytes();
        replacement.setAll(8, [65, 73, 2]);
        await package.writeAsBytes(replacement);
        final process = await run(
          appImage: target.path,
          beforeRestart: () async {
            expect(await target.readAsBytes(), original);
            await package.parent.delete(recursive: true);
          },
        );
        final cwd = await utf8.decoder.bind(process.stdout).join();
        expect(
          await process.exitCode,
          0,
          reason: await utf8.decoder.bind(process.stderr).join(),
        );
        expect(cwd.trim(), sandbox.path);
        expect(await target.readAsBytes(), replacement);
        await checkVersion('old');
      },
    );

    test('rejects normal executables and AppImage aliases', () async {
      final target = await File('/bin/true')
          .copy('${sandbox.path}/SM.AppImage');
      final bytes = await target.readAsBytes();
      bytes.setAll(8, [65, 73, 2]);
      await package.writeAsBytes(bytes);
      await expectLater(
        run(
          appImage: target.path,
          beforeRestart: () async => fail('not an AppImage'),
        ),
        throwsStateError,
      );
      expect((await target.readAsBytes())[8], isNot(65));
      await target.writeAsBytes(bytes);
      final alias = await Link('${sandbox.path}/alias').create(target.path);
      await expectLater(
        run(
          appImage: alias.path,
          beforeRestart: () async => fail('symbolic link'),
        ),
        throwsStateError,
      );
      final stopped = StateError('stop before launching the fixture');
      await expectLater(
        run(appImage: target.path, beforeRestart: () async => throw stopped),
        throwsA(same(stopped)),
      );
    });
  }, skip: !Platform.isLinux);
}
