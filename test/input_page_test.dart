import 'dart:io';

import 'package:test/test.dart';

/// Checkout calculator's Input: the frame round a number taken, the undo
/// sign under the 0, and "a number from 2 to 170" only once no key came.
void main() {
  final screen = File('lib/ui/tutorial_screen.dart').readAsStringSync();
  final css = File('web/styles.css').readAsStringSync();

  test('the frame comes 0.75 s after the last key, and is there on coming back', () {
    expect(screen, contains('const Duration _takeAfter = Duration(milliseconds: 750);'));
    // Drawn from the number shown, not only by the timer on the page.
    expect(screen, contains('_takeTimer?.isActive != true;'));
    expect(screen, contains("\${taken ? ' taken' : ''}"));
    // As far above the figures as under them, whatever the font.
    expect(css, contains('text-box: trim-both cap alphabetic;'));
  });

  test('undo: only its sign, under the 0', () {
    expect(screen, contains("el('span', cls: 'pad-spacer'), undo, el('span', cls: 'pad-spacer'),"));
    expect(screen, contains("cls: 'pad-undo-sign',"));
    expect(css, contains('.pad-undo-sign {\n  height: 40px; padding: 0; border: 0; background: none;'));
  });

  test('"Input a number between 2-170" waits 2 s after the last key and fades in', () {
    expect(screen, contains('final wait = later ? math.max(0, 2000 - DateTime.now().difference(_lastKeyAt).inMilliseconds) : 0;'));
    expect(css, contains('.input-top .number-wrap .hint.later { opacity: 0; animation: hint-in 600ms ease both; }'));
  });

  test('digits that make no number: every other part says "Input a number between 2-170"', () {
    expect(screen, contains("text: tr('Input a number between 2-170'), attrs: {'role': 'status'}"));
    expect(screen, contains('_ when _typedNoNumber(parts) => [_typeANumber(), buildFooter()],'));
  });
}
