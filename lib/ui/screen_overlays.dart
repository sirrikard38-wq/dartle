import 'package:web/web.dart' as web;

import 'view_context.dart';

/// [overlay] - a message or an Undo bar, on the page over the screen - is
/// the screen's showing now: another screen comes, it goes with the screen
/// left ([dropOverlaysOfOtherScreens]).
void bindToScreen(web.Element overlay) => overlay.setAttribute('data-screen', '$screenSerial');

/// The messages and Undo bars of a screen no longer showing, gone at once.
void dropOverlaysOfOtherScreens() {
  final all = web.document.querySelectorAll('[data-screen]');
  for (var i = all.length - 1; i >= 0; i--) {
    final overlay = all.item(i) as web.Element;
    if (overlay.getAttribute('data-screen') != '$screenSerial') overlay.remove();
  }
}
