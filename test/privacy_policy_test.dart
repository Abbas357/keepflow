import 'dart:io';

import 'package:keepflow/core/legal/privacy_policy.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/make_privacy_html.dart';

void main() {
  test('the public page matches the text in the app', () {
    final file = File('web/privacy/index.html').readAsStringSync().replaceAll('\r\n', '\n');
    expect(file, privacyHtml(), reason: 'Run: dart run tool/make_privacy_html.dart');
  });

  test('the policy has what Google Play asks for', () {
    final all = [
      privacyIntro,
      for (final s in privacySections) ...[s.title, ?s.intro, ...s.bullets, ?s.outro],
    ].join('\n');
    expect(all, contains('Abbas Khan'));
    expect(all, contains('Syed Azaz Hussain Shah'));
    for (final email in privacyEmails) {
      expect(all, contains(email));
    }
    expect(all, contains('How long data is kept'));
    expect(all, contains(deleteAccountUrl));
    expect(all, isNot(contains('—')));
  });
}
