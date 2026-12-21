import 'dart:io';

/// `dart tool/build.dart [dev]`. Raise `version:` in pubspec.yaml before a release: the number after the + must go up for phones to take it.
/// A release is one APK per processor type (arm64-v8a suits nearly every phone). Flutter adds 1000, 2000 or 4000 to each one's build number, so a phone that has one never takes a single APK for all processors again.
Future<void> main(List<String> args) async {
  final dev = args.contains('dev');
  if (args.any((a) => a != 'dev')) {
    stderr.writeln('Usage: dart tool/build.dart [dev]');
    exit(64);
  }

  final version = RegExp(
    r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)',
    multiLine: true,
  ).firstMatch(File('pubspec.yaml').readAsStringSync());
  if (version == null) {
    stderr.writeln('No version like 1.2.1+4 found in pubspec.yaml.');
    exit(1);
  }
  if (!dev && !File('android/key.properties').existsSync()) {
    stderr.writeln(
      'Missing android/key.properties: restore it and the keystore from your backup.',
    );
    exit(1);
  }

  final flutter = await Process.start(
    'flutter',
    [
      'build',
      'apk',
      dev ? '--debug' : '--release',
      if (!dev) '--split-per-abi',
      '--android-skip-build-dependency-validation',
    ],
    mode: ProcessStartMode.inheritStdio,
    runInShell: true,
  );
  final code = await flutter.exitCode;
  if (code != 0) exit(code);

  const outputs = 'build/app/outputs/flutter-apk';
  String megabytes(File apk) => (apk.lengthSync() / (1024 * 1024)).toStringAsFixed(1);

  if (dev) {
    final apk = File('$outputs/app-debug.apk').copySync('$outputs/CashFlow-Dev-v${version[1]}.apk');
    stdout.writeln('\nDev build ${version[1]} (build ${version[2]}), ${megabytes(apk)} MB:\n${apk.absolute.path}');
    return;
  }

  stdout.writeln('\nVersion ${version[1]} (build ${version[2]}):');
  for (final abi in ['arm64-v8a', 'armeabi-v7a', 'x86_64']) {
    final built = File('$outputs/app-$abi-release.apk');
    if (!built.existsSync()) continue;
    final apk = built.copySync('$outputs/CashFlow-v${version[1]}-$abi.apk');
    stdout.writeln('${megabytes(apk).padLeft(5)} MB  ${apk.absolute.path}');
  }
}
