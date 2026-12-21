import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late File installer;
  late File apk;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('aura_update_tool_');
    installer =
        File('${dir.path}${Platform.pathSeparator}aura_setup_v0.7.1.exe')
          ..writeAsBytesSync(List<int>.generate(3000, (i) => i % 251));
    apk = File(
        '${dir.path}${Platform.pathSeparator}aura-v0.7.1-android-arm64.apk')
      ..writeAsBytesSync(List<int>.generate(1500, (i) => (i * 7) % 253));
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  Future<UpdateManifest> build() => buildUpdateManifest(
        version: '0.7.1',
        kind: UpdateReleaseKind.official,
        sourceCommit: 'abc123',
        keyId: 'aura-catalog-release-2026-01',
        files: {
          UpdatePackagePlatform.windowsInstaller: installer,
          UpdatePackagePlatform.android: apk,
        },
        issuedAt: DateTime.utc(2026, 12, 21, 10),
      );

  test('buildUpdateManifest calcola dimensione e SHA-256 per ogni file',
      () async {
    final manifest = await build();
    expect(manifest.packages, hasLength(2));
    final win = manifest.packageFor(UpdatePackagePlatform.windowsInstaller)!;
    expect(win.fileName, 'aura_setup_v0.7.1.exe');
    expect(win.sizeBytes, 3000);
    expect(win.sha256,
        crypto.sha256.convert(installer.readAsBytesSync()).toString());
    final android = manifest.packageFor(UpdatePackagePlatform.android)!;
    expect(android.fileName, 'aura-v0.7.1-android-arm64.apk');
    expect(android.sizeBytes, 1500);
    expect(android.sha256,
        crypto.sha256.convert(apk.readAsBytesSync()).toString());
    expect(manifest.issuedAt, '2026-12-21T10:00:00.000Z');
    expect(jsonEncode(manifest.toJson()), isNotEmpty);
  });

  test('checkPackagesAgainstFiles: vuoto sui file giusti', () async {
    final manifest = await build();
    expect(await checkPackagesAgainstFiles(manifest, dir.path), isEmpty);
  });

  test('checkPackagesAgainstFiles: segnala byte cambiato e file mancante',
      () async {
    final manifest = await build();
    final bytes = installer.readAsBytesSync()..[10] ^= 0xff;
    installer.writeAsBytesSync(bytes);
    apk.deleteSync();
    expect(
      await checkPackagesAgainstFiles(manifest, dir.path),
      unorderedEquals(
          ['aura_setup_v0.7.1.exe', 'aura-v0.7.1-android-arm64.apk']),
    );
  });

  test('checkPackagesAgainstFiles: segnala dimensione diversa', () async {
    final manifest = await build();
    installer.writeAsBytesSync([...installer.readAsBytesSync(), 1]);
    expect(await checkPackagesAgainstFiles(manifest, dir.path),
        ['aura_setup_v0.7.1.exe']);
  });
}
