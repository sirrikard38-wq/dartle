import 'dart:io';

import 'package:dartle/dartle.dart';
import 'package:test/test.dart';

/// A club has one Plan and one Felgalizacija on a phone - never two of
/// either. Up to 2026-12-07 a phone joined its club's Felgalizacija once
/// more when the club's password had changed on another phone and its Plan
/// heard of the new password first; such twins are made one again.
void main() {
  ({String password, String? at, int rev}) part(String password, String? at, int rev) =>
      (password: password, at: at, rev: rev);

  group('twinsIn', () {
    test('the same Felgalizacija twice under the club\'s password: the second goes', () {
      final parts = twinsIn([part('kluB1', 'A', 7), part('kluB1', 'A', 9)]);
      expect(parts, hasLength(1));
      expect(parts.single.keep, 0);
      expect(parts.single.twins, [1]);
      expect(parts.single.password, 'kluB1');
    });

    test('the old one has not heard of the new password yet: one, with the new password', () {
      final parts = twinsIn([part('old', 'A', 4), part('new', 'A', 6)]);
      expect(parts.single.keep, 0);
      expect(parts.single.twins, [1]);
      expect(parts.single.password, 'new');
    });

    test('the same password, one still from before addresses: the same one', () {
      final parts = twinsIn([part('kluB1', null, 3), part('kluB1', 'A', 5)]);
      expect(parts.single.keep, 0);
      expect(parts.single.twins, [1]);
    });

    test('kept: the first that has been online (one never online would go up as a new one)', () {
      final parts = twinsIn([part('kluB1', null, 0), part('kluB1', 'A', 5)]);
      expect(parts.single.keep, 1);
      expect(parts.single.twins, [0]);
    });

    test('one password at two addresses: two of their own, both stay', () {
      expect(twinsIn([part('kluB1', 'A', 3), part('kluB1', 'B', 5)]), isEmpty);
      // Not made one through a third that has no address yet either.
      final parts = twinsIn([part('kluB1', 'A', 3), part('kluB1', null, 1), part('kluB1', 'B', 5)]);
      expect(parts.single.keep, 0);
      expect(parts.single.twins, [1]);
    });

    test('other clubs are left as they are; each club with twins on its own', () {
      expect(twinsIn([part('one', 'A', 3), part('two', 'B', 3), part('three', null, 0)]), isEmpty);
      final parts = twinsIn([
        part('one', 'A', 3),
        part('two', 'B', 2),
        part('one', 'A', 4),
        part('two', 'B', 2),
        part('one', 'A', 1),
      ]);
      expect([for (final p in parts) '${p.keep}: ${p.twins.join(', ')}'], ['0: 2, 4', '1: 3']);
    });
  });

  group('the menu and joining', () {
    String read(String name) => File('lib/ui/$name').readAsStringSync();

    test('twins are made one before the menu shows the clubs', () {
      expect(read('felga_screen.dart'), contains('List<MenuClubItem> buildFelgaButtons(ViewContext ctx) {\n  felgaMendTwins();'));
      expect(read('plan_screen.dart'), contains('  _ctx = ctx;\n  planMendTwins();'));
    });

    test('one on this phone already (under an older password) is never added once more', () {
      for (final file in ['felga_screen.dart', 'plan_screen.dart']) {
        final code = read(file);
        expect(code, contains('e.password == password || (at != null && _copyOf(e).at == at)'), reason: file);
        expect(code, contains('here: had() != null,'), reason: file);
        expect(code, contains('if (had() case final entry?) {'), reason: file);
      }
      final club = read('club_screen.dart');
      // The club's Felgalizacija looked for from its Plan: it only takes the new password.
      expect(club, contains('  if (felga.here) {\n    felga.join(null);'));
      // Not while the club's names are being asked (joining it).
      expect(club, contains('  if (isModalOpen) {\n    _looked.remove(password);'));
      // The new password typed in "Join club": the parts here only take it.
      expect(club, contains('if (plan != null && plan.here) {'));
      expect(club, contains('if (felga != null && felga.here) {'));
    });
  });
}
