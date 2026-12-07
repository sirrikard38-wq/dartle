import 'package:web/web.dart' as web;

import '../dartle.dart';
import 'dom.dart';

web.HTMLElement? _open;

/// What to do once the open popup closes, however it closes (a button in
/// it, the X, the dark area, Escape, the phone's back) - once.
void Function()? _onClose;

/// True while a popup is on screen.
bool get isModalOpen => _open != null;

/// Closes the popup, if one is open.
void closeModal() {
  _open?.remove();
  _open = null;
  final then = _onClose;
  _onClose = null;
  then?.call();
}

/// A popup with a [title] and a [body]. It closes with the X in its top right
/// corner, a press on the dark area around it, or Escape. It lives on the page
/// itself, so the screen behind it can redraw without losing it. With
/// [showTitle] false the title is not drawn (screen readers still hear it).
/// [onClose] runs once when it closes, however it closes. With [closable]
/// false it has no X: a question answered only by its own buttons (a press
/// around it and Escape still close it, as No).
void showModal(
    {required String title,
    required List<web.Node> body,
    bool showTitle = true,
    bool closable = true,
    void Function()? onClose}) {
  closeModal();
  // The X first, floating right: the lines at the top make room for it.
  final close = button('', cls: 'modal-x', ariaLabel: tr('Close'), onPressed: (_) => closeModal())
    ..append(svg('svg', attrs: {'viewBox': '0 0 24 24', 'aria-hidden': 'true'}, children: [
      svg('path', attrs: {'d': 'M6 6 L18 18 M18 6 L6 18'}),
    ]));
  final backdrop = el('div', cls: 'modal-backdrop', attrs: {
    'role': 'dialog',
    'aria-modal': 'true',
    'aria-label': title,
  }, children: [
    el('div', cls: 'modal', children: [
      if (closable) close,
      if (showTitle) el('h3', cls: 'modal-title', text: title),
      el('div', cls: 'modal-body', children: body),
    ]),
  ]);
  backdrop.onClick.listen((event) {
    if (event.target == backdrop) closeModal();
  });
  web.document.body!.appendChild(backdrop);
  _open = backdrop;
  _onClose = onClose;
  // Focus the X for keyboard users, without scrolling: a popup always opens
  // at its top.
  if (closable) close.focus(web.FocusOptions(preventScroll: true));
  backdrop.querySelector('.modal')?.scrollTop = 0;
}

/// A plain paragraph for a popup.
web.HTMLElement modalLine(String text) => el('p', cls: 'modal-line', text: text);
