import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'swipes.dart';

/// A coordinate of the finger: a fraction of a pixel on many phones (the
/// typed getter takes it for a whole number and fails).
double _coord(web.PointerEvent event, String name) =>
    ((event as JSObject).getProperty<JSNumber?>(name.toJS))?.toDartDouble ?? 0;

const _pointerDown = web.EventStreamProvider<web.PointerEvent>('pointerdown');
const _pointerMove = web.EventStreamProvider<web.PointerEvent>('pointermove');
const _pointerUp = web.EventStreamProvider<web.PointerEvent>('pointerup');
const _pointerCancel = web.EventStreamProvider<web.PointerEvent>('pointercancel');

/// A long press on a part of [row] (a chip, or what [item] picks): every part
/// jiggles, as a phone's home screen icons do while they are moved, and any
/// of them can be dragged left or right ([vertical]: up or down) to a new
/// place (the others make room as it passes them). A press anywhere outside
/// the row ends it; [onDone] then gets the new order - the parts' first
/// places (their `data-i`), first to last - if it changed. While the parts
/// jiggle, pressing one does nothing but pick it up.
class TabReorder {
  TabReorder(this.row, {required this.onDone, this.item = '.chip', this.vertical = false}) {
    _pointerDown.forElement(row).listen(_down);
    _pointerMove.forElement(row).listen(_move);
    _pointerUp.forElement(row).listen(_up);
    _pointerCancel.forElement(row).listen(_up);
    // No menu or text selection from the long press.
    web.EventStreamProviders.contextMenuEvent.forElement(row).listen((event) => event.preventDefault());
    // A press that ends a long press, or one while the parts jiggle, reaches
    // nothing in them.
    web.EventStreamProviders.clickEvent.forElement(row, useCapture: true).listen((event) {
      if (!takeClick()) return;
      event
        ..stopPropagation()
        ..preventDefault();
    });
    // The finger held one and moves: the page does not scroll under it.
    row.addEventListener(
        'touchmove',
        ((web.Event event) {
          if (_drag != null && event.cancelable) event.preventDefault();
        }).toJS,
        web.AddEventListenerOptions(passive: false));
  }

  final web.HTMLElement row;
  final void Function(List<int> order) onDone;

  /// The parts that can be moved (each a child of [row]).
  final String item;
  final bool vertical;

  /// How long a press must be to start.
  static const Duration longPress = Duration(milliseconds: 450);

  bool _editing = false;
  bool _swallowClick = false;
  Timer? _press;
  Timer? _scroll;
  web.HTMLElement? _drag;
  int _pointer = 0;
  double _downX = 0, _downY = 0, _start = 0, _at = 0;
  StreamSubscription<web.PointerEvent>? _outside;

  /// Whether the parts jiggle now.
  bool get moving => _editing;

  /// True when a press on a part must not do what it does: while the parts
  /// are being moved, and for the click that ends the long press.
  bool takeClick() {
    if (_editing || _swallowClick) {
      _swallowClick = false;
      return true;
    }
    return false;
  }

  web.HTMLElement? _partOf(web.EventTarget? target) {
    if (target == null || !target.isA<web.Element>()) return null;
    final part = (target as web.Element).closest(item);
    return part != null && part.parentElement == row ? part as web.HTMLElement : null;
  }

  void _down(web.PointerEvent event) {
    final part = _partOf(event.target);
    if (part == null) return;
    _downX = _coord(event, 'clientX');
    _downY = _coord(event, 'clientY');
    _pointer = event.pointerId;
    if (_editing) {
      _begin(part);
      return;
    }
    _press?.cancel();
    _press = Timer(longPress, () {
      _press = null;
      _swallowClick = true;
      _startMoving();
      _begin(part);
    });
  }

  void _startMoving() {
    _editing = true;
    swipesPaused = true;
    row.classList.add('jiggle');
    // A press outside the row ends the moving.
    _outside = _pointerDown.forTarget(web.document).listen((event) {
      final target = event.target;
      if (target != null && target.isA<web.Node>() && row.contains(target as web.Node?)) return;
      _finish();
    });
  }

  void _begin(web.HTMLElement part) {
    _drag = part;
    _start = vertical ? _downY : _downX;
    _at = _start;
    part.classList.add('dragging');
    try {
      part.setPointerCapture(_pointer);
    } on Object {
      // The moves still reach the row while the finger stays over it.
    }
  }

  double get _gap {
    final style = web.window.getComputedStyle(row);
    return double.tryParse((vertical ? style.rowGap : style.columnGap).replaceAll('px', '')) ?? 0;
  }

  double _size(web.HTMLElement part) => (vertical ? part.offsetHeight : part.offsetWidth).toDouble();
  double _edge(web.Element part) => vertical ? part.getBoundingClientRect().top : part.getBoundingClientRect().left;

  void _move(web.PointerEvent event) {
    final x = _coord(event, 'clientX'), y = _coord(event, 'clientY');
    if (_press != null) {
      // Moving before the press is long enough: a swipe or a scroll, not this.
      if ((x - _downX).abs() > 10 || (y - _downY).abs() > 10) {
        _press!.cancel();
        _press = null;
      }
      return;
    }
    if (_drag == null) return;
    event.preventDefault();
    _at = vertical ? y : x;
    _follow();
    if (vertical) _scrollNear(y);
  }

  /// The part held stays under the finger; past half of a neighbour the two
  /// change places, like magnets: the neighbour glides over to the place
  /// that was the part's. (`translate`, not `transform`: the jiggle has the
  /// transform.)
  void _follow() {
    final part = _drag;
    if (part == null) return;
    var d = _at - _start;
    final next = part.nextElementSibling;
    if (d > 0 && next != null && next.matches(item) && d > _size(next as web.HTMLElement) / 2) {
      final was = _edge(next);
      row.insertBefore(next, part);
      _start += _size(next) + _gap;
      d = _at - _start;
      _glide(next, was - _edge(next));
    }
    final prev = part.previousElementSibling;
    if (d < 0 && prev != null && prev.matches(item) && -d > _size(prev as web.HTMLElement) / 2) {
      final was = _edge(prev);
      row.insertBefore(part, prev);
      _start -= _size(prev) + _gap;
      d = _at - _start;
      _glide(prev, was - _edge(prev));
    }
    part.style
      ..transition = 'none'
      ..setProperty('translate', vertical ? '0 ${d}px' : '${d}px 0');
  }

  /// Held near the top or the foot of the screen: the page scrolls that
  /// way, and the part held goes with the finger.
  void _scrollNear(double y) {
    final h = web.window.innerHeight;
    final step = y < 70 ? -10 : (y > h - 70 ? 10 : 0);
    if (step == 0) {
      _scroll?.cancel();
      _scroll = null;
      return;
    }
    _scroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (_drag == null) {
        _scroll?.cancel();
        _scroll = null;
        return;
      }
      final before = web.window.scrollY;
      web.window.scrollBy(0.toJS, step);
      _start -= web.window.scrollY - before;
      _follow();
    });
  }

  /// [part] just moved in the row by [from] pixels: it glides there instead
  /// of jumping.
  void _glide(web.HTMLElement part, double from) {
    part.style
      ..transition = 'none'
      ..setProperty('translate', vertical ? '0 ${from}px' : '${from}px 0');
    part.getBoundingClientRect(); // so that the start is drawn
    part.style
      ..transition = 'translate 200ms ease-out'
      ..setProperty('translate', '0px 0');
  }

  void _up(web.PointerEvent event) {
    _press?.cancel();
    _press = null;
    _scroll?.cancel();
    _scroll = null;
    final part = _drag;
    if (part == null) return;
    _drag = null;
    part.classList.remove('dragging');
    // Let go: it settles into its place, never over another.
    part.style
      ..transition = 'translate 200ms ease-out'
      ..setProperty('translate', '0px 0');
  }

  /// The page is gone while the parts jiggle: the moving ends, nothing kept.
  void cancel() {
    if (!_editing) return;
    _editing = false;
    swipesPaused = false;
    _outside?.cancel();
    _outside = null;
    _scroll?.cancel();
    _scroll = null;
    _drag = null;
  }

  void _finish() {
    if (!_editing) return;
    _editing = false;
    swipesPaused = false;
    _outside?.cancel();
    _outside = null;
    row.classList.remove('jiggle');
    final parts = row.querySelectorAll(':scope > $item');
    final order = [
      for (var i = 0; i < parts.length; i++) int.parse((parts.item(i) as web.Element).getAttribute('data-i') ?? '$i'),
    ];
    final moved = [for (var i = 0; i < order.length; i++) order[i] != i].contains(true);
    if (moved) onDone(order);
  }
}
