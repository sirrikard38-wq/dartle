import 'dart:async';

import 'package:web/web.dart' as web;

import 'dom.dart';

/// One wheel of [items] (as on a phone's own time picker), [start] in the
/// middle band: turned by a finger or the mouse, it stops on an item; an
/// item pressed turns to the band; the arrow keys turn it by one.
///
/// [show] puts [start] in the band (call it once the wheel is on the page:
/// off it, it cannot be turned); [index] is the item in the band now;
/// [turnTo] turns the wheel to an item. [onPick], when given, is told the
/// item the wheel came to rest on.
({web.HTMLElement view, int Function() index, void Function() show, void Function(int at) turnTo}) scrollWheel(
    List<String> items, int start, String label,
    {void Function(int at)? onPick}) {
  const row = 40.0;
  final rows = [for (final item in items) el('div', cls: 'time-wheel-item', text: item)];
  final list = el('div', cls: 'time-wheel', attrs: {'role': 'listbox', 'aria-label': label, 'tabindex': '0'}, children: rows);
  int index() => (list.scrollTop / row).round().clamp(0, items.length - 1);
  void mark() {
    final at = index();
    for (var i = 0; i < rows.length; i++) {
      rows[i].classList.toggle('on', i == at);
      rows[i].setAttribute('aria-selected', '${i == at}');
    }
  }

  void turnTo(int at) =>
      list.scrollTo(web.ScrollToOptions(top: at.clamp(0, items.length - 1) * row, behavior: 'smooth'));

  for (var i = 0; i < rows.length; i++) {
    final at = i;
    rows[i].onClick.listen((_) => turnTo(at));
  }
  // At rest: no scrolling for a moment (not every browser says when a
  // scroll ends).
  Timer? settle;
  var told = start;
  web.EventStreamProviders.scrollEvent.forTarget(list).listen((_) {
    mark();
    if (onPick == null) return;
    settle?.cancel();
    settle = Timer(const Duration(milliseconds: 160), () {
      final at = index();
      if (at == told) return;
      told = at;
      onPick(at);
    });
  });
  list.onKeyDown.listen((event) {
    final step = switch (event.key) { 'ArrowDown' => 1, 'ArrowUp' => -1, _ => 0 };
    if (step == 0) return;
    event.preventDefault();
    turnTo(index() + step);
  });
  return (
    view: el('div', cls: 'time-wheel-frame', children: [list, el('div', cls: 'time-wheel-band')]),
    index: index,
    show: () {
      list.scrollTop = start * row;
      mark();
    },
    turnTo: turnTo,
  );
}
