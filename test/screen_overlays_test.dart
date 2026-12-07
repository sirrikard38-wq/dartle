import 'dart:io';

import 'package:test/test.dart';

/// Nothing of a screen shows up on another one: its messages and Undo bars
/// go with it, and what waits (a dart's flight, the internet) is not done
/// once the player has gone to another screen meanwhile.
void main() {
  final app = File('lib/ui/app.dart').readAsStringSync();
  String read(String name) => File('lib/ui/$name').readAsStringSync();

  test('another screen: the messages and Undo bars of the one left go at once', () {
    expect(app, contains('screenSerial++;\n      dropOverlaysOfOtherScreens();'));
    // A message is the screen's showing once it shows (a message given just
    // before another screen comes is the new one's).
    expect(app, contains('      bindToScreen(toast);\n      toast.classList.add(\'show\');'));
    expect(read('felga_screen.dart'), contains('    bindToScreen(bar);\n    bar.classList.add(\'show\');'));
    expect(read('screen_overlays.dart'), contains("if (overlay.getAttribute('data-screen') != '\$screenSerial') overlay.remove();"));
  });

  test('a dart that flew, or an answer from the internet, does nothing on a screen gone to meanwhile', () {
    expect(read('view_context.dart'), contains('return () => screenSerial == at;'));
    expect(read('plan_screen.dart'), contains('await playDartShot(stage);\n        if (!here()) return;'));
    expect(read('countdown_screen.dart'), contains("if (!(here?.call() ?? false) || _editing != _Edit.segment) return;"));
    expect(read('felga_screen.dart'), contains('if (screenSerial == at) onConfirm(typed);'));
    expect(read('dom.dart'), contains('if (screenSerial == at) go();'));
    final club = read('club_screen.dart');
    expect(club, contains("if (here()) ctx.toast(tr('The club could not be reached: try again.'));"));
    expect(club, contains('await aim?.call(true);\n  if (!here()) return;'));
    expect(read('plan_screen.dart'), contains("if (here()) ctx.toast(tr('The Plan could not be reached: try again.'));"));
    expect(read('felga_screen.dart'), contains("if (here()) ctx.toast(tr('The Felgalizacija could not be reached: try again.'));"));
    // A number half typed in a checkout is not typed on the next screen.
    expect(app, contains('_digitTimer?.cancel();\n      _digits = \'\';'));
  });
}
