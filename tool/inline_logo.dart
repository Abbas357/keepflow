// Writes the logo into the plain web pages: `dart run tool/inline_logo.dart`. The privacy page takes it from here too.
import 'dart:io';

const _pages = ['web/index.html', 'web/delete-account/index.html'];

final _inlined = RegExp(r'<svg class="logo"[^>]*>.*?</svg>');

String inlineLogo() => File('assets/brand/logo.svg')
    .readAsStringSync()
    .replaceAll(RegExp(r'\r?\n'), '')
    .replaceFirst('<svg ', '<svg class="logo" aria-hidden="true" ')
    .trim();

void main() {
  final logo = inlineLogo();
  for (final page in _pages) {
    final file = File(page);
    final html = file.readAsStringSync();
    if (!_inlined.hasMatch(html)) {
      stderr.writeln('$page has no <svg class="logo"> to replace.');
      exitCode = 1;
      continue;
    }
    file.writeAsStringSync(html.replaceFirst(_inlined, logo));
    stdout.writeln('Wrote the logo into $page');
  }
}
