import 'dart:io';

import 'package:test/test.dart';

/// Nothing may move when something is pressed or picked, not even by a hair:
/// a picked, pressed, hovered or focused look changes only colours (and
/// what takes no room, like an outline or a transform) - never the size of
/// the letters or of the box, which would push or re-centre what is around.
void main() {
  final css = File('web/styles.css').readAsStringSync().replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');

  test('a picked or pressed look never changes a size', () {
    final state = RegExp(r'\.selected|\.on\b|\.open\b|:hover|:active|:focus|aria-pressed="true"|aria-expanded="true"');
    final sizing = RegExp(r'(^|[;{\s])(font-weight|font-size|letter-spacing|padding[\w-]*|margin[\w-]*|border-width|width|height|min-width|min-height)\s*:');
    final bad = <String>[];
    for (final rule in RegExp(r'([^{}]+)\{([^{}]*)\}').allMatches(css)) {
      final selector = rule.group(1)!.trim();
      if (selector.startsWith('@') || !state.hasMatch(selector)) continue;
      if (sizing.hasMatch(rule.group(2)!)) bad.add(selector);
    }
    expect(bad, isEmpty, reason: 'these change a size when picked or pressed: $bad');
  });
}
