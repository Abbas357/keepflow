import 'dart:io';

/// `dart tool/build.dart [dev|play]`: APKs to put on a phone, the debug app, or the bundle that Google Play takes. Raise `version:` in pubspec.yaml before a release: the number after the + must go up for phones to take it.
/// A release is one APK per processor type (arm64-v8a suits nearly every phone). Flutter adds 1000, 2000 or 4000 to each one's build number, so a phone that has one never takes a single APK for all processors again.
Future<void> main(List<String> args) async {
  final dev = args.contains('dev');
  final play = args.contains('play');
  if (args.length > 1 || args.any((a) => a != 'dev' && a != 'play')) {
    stderr.writeln('Usage: dart tool/build.dart [dev|play]');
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
      play ? 'appbundle' : 'apk',
      dev ? '--debug' : '--release',
      if (!dev && !play) '--split-per-abi',
      // Above every number Flutter gives the APKs, so that Play may update a phone that has one of them.
      if (play) ...['--build-number', '${10000 + int.parse(version[2]!)}'],
      '--android-skip-build-dependency-validation',
    ],
    mode: ProcessStartMode.inheritStdio,
    runInShell: true,
  );
  final code = await flutter.exitCode;
  if (code != 0) exit(code);

  String megabytes(File f) => (f.lengthSync() / (1024 * 1024)).toStringAsFixed(1);

  if (play) {
    const folder = 'build/app/outputs/bundle/release';
    final bundle = File('$folder/app-release.aab').copySync('$folder/KeepFlow-v${version[1]}.aab');
    stdout.writeln('\nFor Google Play, version ${version[1]} (build ${version[2]}), ${megabytes(bundle)} MB:\n${bundle.absolute.path}');
    return;
  }

  const outputs = 'build/app/outputs/flutter-apk';

  if (dev) {
    final apk = File('$outputs/app-debug.apk').copySync('$outputs/KeepFlow-Dev-v${version[1]}.apk');
    stdout.writeln('\nDev build ${version[1]} (build ${version[2]}), ${megabytes(apk)} MB:\n${apk.absolute.path}');
    return;
  }

  stdout.writeln('\nVersion ${version[1]} (build ${version[2]}):');
  for (final abi in ['arm64-v8a', 'armeabi-v7a', 'x86_64']) {
    final built = File('$outputs/app-$abi-release.apk');
    if (!built.existsSync()) continue;
    final apk = built.copySync('$outputs/KeepFlow-v${version[1]}-$abi.apk');
    stdout.writeln('${megabytes(apk).padLeft(5)} MB  ${apk.absolute.path}');
  }
}
