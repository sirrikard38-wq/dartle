import 'package:web/web.dart' as web;

import '../dartle.dart';
import 'backup_sync.dart';
import 'club_screen.dart';
import 'countdown_screen.dart';
import 'dom.dart';
import 'felga_screen.dart';
import 'menu_add.dart';
import 'plan_screen.dart';
import 'view_context.dart';

/// Main menu: Checkouts (straight into Checkout calculator, the one game left, on
/// Practice), Countdown (see countdown_screen.dart), Favorites, each club under
/// its name with its Plan and Felgalizacija,
/// and one + at the
/// foot: pressed, "New club" and "Join club" come out under it; one
/// of them pressed, the + turns into an X and its box comes in their place (a
/// new club's name, or its password). The X takes it away.
web.HTMLElement buildMenuScreen(ViewContext ctx) {
  final game = ctx.game;
  backupSoon(ctx); // favorites and Countdown rounds kept with the club

  // Each goes down and up (quickly) before its screen opens.
  late final web.HTMLButtonElement start, countdown, favorites;
  // "Checkouts": the user's name for it, in Croatian too.
  start = button(tr('Checkouts'),
      cls: 'menu-btn primary',
      focusKey: 'start',
      onPressed: (_) => pressThen(start, () {
            game.tutorial.tab = TutorialTab.practice;
            ctx.showPage(MenuPage.tutorial);
          }));
  // Between Checkouts and Favorites: a segment to hit as often as you can
  // before the clock runs out.
  countdown = button(tr('Countdown'),
      cls: 'menu-btn',
      focusKey: 'countdown',
      onPressed: (_) => pressThen(countdown, () {
            countdownOpen();
            ctx.showPage(MenuPage.countdown);
          }));
  favorites = button(tr('Favorites'),
      cls: 'menu-btn',
      focusKey: 'favorites',
      onPressed: (_) => pressThen(favorites, () => ctx.showPage(MenuPage.favorites)));

  final area = el('div', cls: 'felga-join menu-add-area');
  late final web.HTMLButtonElement plus;

  // The + is an X while anything is open under it (the choice too).
  void showX() {
    final x = menuAdd != MenuAdd.none;
    plus.classList.toggle('open', x);
    plus
      ..setAttribute('aria-expanded', '$x')
      ..setAttribute('aria-label', x ? tr('Close') : tr('Add'));
  }

  late final void Function(MenuAdd what) open;
  web.HTMLElement choice() => el('div', cls: 'menu-add-choice', children: [
        button(tr('New club'), cls: 'felga-add-words', focusKey: 'add-club', onPressed: (_) => open(MenuAdd.create)),
        button(tr('Join club'), cls: 'felga-add-words', focusKey: 'join-club',
            onPressed: (_) => open(MenuAdd.join)),
      ]);

  web.HTMLElement boxFor(MenuAdd what) => switch (what) {
        MenuAdd.choose => choice(),
        MenuAdd.create => clubNewPanel(ctx),
        MenuAdd.join => clubJoinPanel(ctx),
        MenuAdd.none => el('div'),
      };

  // What is under the + changes in its place: the first part glides open;
  // a box picked from it comes in its place at its full size, fading in
  // (the old one taken away at once, so the two never lie over each other);
  // with nothing new, the old one glides away.
  void show(MenuAdd what, {bool slide = true}) {
    final old = area.firstElementChild;
    final swap = old != null && what != MenuAdd.none;
    if (old != null) {
      if (slide && what == MenuAdd.none) {
        felgaSlideShut(old as web.HTMLElement);
      } else {
        old.remove();
      }
    }
    if (what == MenuAdd.none) return;
    final box = boxFor(what);
    area.append(box);
    if (swap) {
      box.classList.add('add-fade-in');
    } else if (slide) {
      felgaSlideOpen(box);
    }
  }

  open = (MenuAdd what) {
    menuAdd = what;
    showX();
    show(what);
  };

  plus = button('',
      cls: 'menu-plus turning-plus',
      focusKey: 'menu-add',
      ariaLabel: tr('Add'),
      attrs: {'aria-expanded': 'false'},
      onPressed: (_) {
        menuAdd = menuAdd == MenuAdd.none ? MenuAdd.choose : MenuAdd.none;
        showX();
        show(menuAdd);
      })
    ..append(svg('svg', cls: 'felga-plus', attrs: {'viewBox': '0 0 24 24', 'aria-hidden': 'true'}, children: [
      svg('path', attrs: {'d': 'M12 3 V21 M3 12 H21'}),
    ]));
  showX();
  if (menuAdd != MenuAdd.none) show(menuAdd, slide: false);

  return el('main', cls: 'screen menu', children: [
    el('div', cls: 'play-area', children: [
      el('p', cls: 'greeting', text: tr('Hi, {name}', {'name': game.playerName})),
      el('div', cls: 'menu-list', children: [
        start,
        countdown,
        favorites,
        // Each club under its name: its Plan (when the team trains and
        // plays, who comes and who came) and its Felgalizacija (names,
        // points and money) - one club under another.
        ..._clubGroups(ctx, [...buildPlanButtons(ctx), ...buildFelgaButtons(ctx)]),
        plus,
        // Under the +, small and grey: what it is for (pressed, the same).
        button(tr('manage club'), cls: 'menu-plus-word', focusKey: 'menu-add-word', onPressed: (_) => plus.click()),
        area,
      ]),
    ]),
  ]);
}

/// The clubs' buttons in groups, one club under another: its name as a
/// heading (the Plan's name first; pressed, a new name - and a + right of
/// it with the password and notifications, [clubHead]), then its Plan, then
/// its Felgalizacija.
List<web.HTMLElement> _clubGroups(ViewContext ctx, List<MenuClubItem> items) {
  final groups = <String, List<MenuClubItem>>{};
  for (final item in items) {
    groups.putIfAbsent(item.club, () => []).add(item);
  }
  return [
    for (final MapEntry(key: password, value: group) in groups.entries)
      el('div', cls: 'menu-club', children: [
        clubHead(ctx,
            password: password, name: group.map((i) => i.name).firstWhere((n) => n.isNotEmpty, orElse: () => '')),
        for (final item in group) item.button,
      ]),
  ];
}
