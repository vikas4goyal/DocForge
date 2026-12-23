import 'package:doc_scanly/app/screens/temporary_preview_passwords.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TemporaryPreviewPasswords', () {
    test('hands a protected candidate its password', () {
      final passwords = TemporaryPreviewPasswords()
        ..remember('/work/candidate.pdf', 'secret');

      expect(passwords.passwordFor('/work/candidate.pdf'), 'secret');
      expect(passwords.providerFor('/work/candidate.pdf')(), 'secret');
    });

    test('offers the password once, so a wrong one cannot retry for ever', () {
      final passwords = TemporaryPreviewPasswords()
        ..remember('/work/candidate.pdf', 'secret');
      final provider = passwords.providerFor('/work/candidate.pdf');

      expect(provider(), 'secret');
      expect(provider(), isNull);
    });

    test('an unprotected candidate has no password', () {
      final passwords = TemporaryPreviewPasswords()
        ..remember('/work/candidate.pdf', null);

      expect(passwords.providerFor('/work/candidate.pdf')(), isNull);
    });

    test('a later unprotected candidate does not inherit a password', () {
      final passwords = TemporaryPreviewPasswords()
        ..remember('/work/candidate.pdf', 'secret')
        ..remember('/work/candidate.pdf', null);

      expect(passwords.passwordFor('/work/candidate.pdf'), isNull);
    });

    test('the password is gone once the preview has closed', () {
      final passwords = TemporaryPreviewPasswords()
        ..remember('/work/candidate.pdf', 'secret')
        ..forget('/work/candidate.pdf');

      expect(passwords.passwordFor('/work/candidate.pdf'), isNull);
    });

    test('one candidate cannot read another one\'s password', () {
      final passwords = TemporaryPreviewPasswords()
        ..remember('/work/a.pdf', 'secret');

      expect(passwords.passwordFor('/work/b.pdf'), isNull);
    });
  });
}
