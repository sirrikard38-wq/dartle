import 'dart:io';

import 'package:test/test.dart';

/// Felgalizacija's second part (the names with -1 and +1, the + and the box
/// for a new name) is all a tenth smaller than the rest.
void main() {
  test('the names part of Felgalizacija is a tenth smaller', () {
    final css = File('web/styles.css').readAsStringSync();
    expect(css, contains('.felga-part.felga-small { zoom: 0.9; }'));
    final felga = File('lib/ui/felga_screen.dart').readAsStringSync();
    expect(felga, contains('namesPart = smallPart()'));
    expect(felga, contains('newNamePart = smallPart(), togglePart = smallPart()'));
  });
}
