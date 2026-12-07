import 'dart:io';

import 'package:dartle/dartle.dart';
import 'package:test/test.dart';

void main() {
  yourRouteTests();
  noCheckoutNumbersTests();
  CheckoutRoute r(String text) => CheckoutRoute.parse(text);

  group('Favorites', () {
    late InMemoryStorageService storage;
    late Favorites favorites;

    setUp(() async {
      storage = InMemoryStorageService();
      favorites = Favorites(storage);
      await favorites.load();
    });

    test('a route is marked, and pressed again it is not any more', () async {
      expect(favorites.isFavorite(64, r('T16 D8')), isFalse);
      expect(await favorites.toggle(64, r('T16 D8')), isTrue);
      expect(favorites.isFavorite(64, r('T16 D8')), isTrue);
      expect(favorites.hasAny(64), isTrue);
      expect(await favorites.toggle(64, r('T16 D8')), isFalse);
      expect(favorites.isFavorite(64, r('T16 D8')), isFalse);
      expect(favorites.hasAny(64), isFalse);
    });

    test('the order of the setup darts does not matter', () async {
      await favorites.toggle(64, r('S8 S16 D20'));
      expect(favorites.isFavorite(64, r('S16 S8 D20')), isTrue);
    });

    test('per number, and split by the number of darts', () async {
      await favorites.toggle(64, r('T16 D8'));
      await favorites.toggle(64, r('S8 S16 D20'));
      await favorites.toggle(64, r('T8 D20'));
      expect(favorites.isFavorite(63, r('T16 D8')), isFalse);
      expect(favorites.dartCountsFor(64), [2, 3]);
      expect(favorites.routesFor(64, darts: 2).map((x) => x.notation), ['T16 D8', 'T8 D20']);
      expect(favorites.routesFor(64, darts: 3), hasLength(1));
      expect(favorites.routesFor(64), hasLength(3));
    });

    test('saved on this device: a new start reads them back', () async {
      await favorites.toggle(40, r('D20'));
      await favorites.toggle(170, r('T20 T20 Bull'));
      final again = Favorites(storage);
      await again.load();
      expect(again.isFavorite(40, r('D20')), isTrue);
      expect(again.isFavorite(170, r('T20 T20 Bull')), isTrue);
    });

    test('a broken save is ignored', () async {
      await storage.write(Favorites.storageKey, 'not json');
      final again = Favorites(storage);
      await again.load();
      expect(again.hasAny(40), isFalse);
      await storage.write(Favorites.storageKey, '{"40": ["D20", "X99"], "x": ["D1"]}');
      await again.load();
      expect(again.routesFor(40).map((x) => x.notation), ['D20']);
    });
  });

  group('a number with only one optimal route', () {
    late InMemoryStorageService storage;
    late Favorites favorites;

    setUp(() async {
      storage = InMemoryStorageService();
      favorites = Favorites(storage, defaults: {
        170: [r('T20 T20 Bull')],
        98: [r('T18 S4 D20')],
      });
      await favorites.load();
    });

    test('has it as a favorite from the start', () {
      expect(favorites.isFavorite(170, r('T20 T20 Bull')), isTrue);
      expect(favorites.hasAny(170), isTrue);
      expect(favorites.routesFor(170).map((x) => x.notation), ['T20 T20 Bull']);
      expect(favorites.isFavorite(98, r('S4 T18 D20')), isTrue); // any order
      expect(favorites.hasAny(97), isFalse);
    });

    test('the mark can be taken away, and that is remembered', () async {
      expect(await favorites.toggle(170, r('T20 T20 Bull')), isFalse);
      expect(favorites.hasAny(170), isFalse);
      final again = Favorites(storage, defaults: {170: [r('T20 T20 Bull')]});
      await again.load();
      expect(again.isFavorite(170, r('T20 T20 Bull')), isFalse);
      expect(await again.toggle(170, r('T20 T20 Bull')), isTrue);
      expect(again.isFavorite(170, r('T20 T20 Bull')), isTrue);
    });

    test('it comes first, then the marked ones', () async {
      await favorites.toggle(98, r('T20 D19'));
      expect(favorites.routesFor(98).map((x) => x.notation), ['T18 S4 D20', 'T20 D19']);
      expect(favorites.dartCountsFor(98), [2, 3]);
    });
  });

  test('the game makes every only route a favorite: 170, 40, 67, and none on 48', () async {
    final game = createGameController(InMemoryStorageService());
    await game.init();
    expect(game.favorites.isFavorite(170, r('T20 T20 Bull')), isTrue);
    expect(game.favorites.isFavorite(40, r('D20')), isTrue);
    expect(game.favorites.isFavorite(67, r('T17 D8')), isTrue);
    expect(game.favorites.hasAny(48), isFalse); // S16 D16 and S8 D20
  });

  test('every number lists each favorite once (100 was T20 D20 twice)', () async {
    final game = createGameController(InMemoryStorageService());
    await game.init();
    expect(game.favorites.routesFor(130).map((x) => x.notation), ['T20 T20 D5']);
    for (var n = 2; n <= 170; n++) {
      final keys = game.favorites.routesFor(n).map(Favorites.keyOf).toList();
      expect(keys.toSet(), hasLength(keys.length), reason: '$n: $keys');
    }
  });

  test('an older save with one route in two orders lists it once', () async {
    final storage = InMemoryStorageService();
    await storage.write(Favorites.storageKey, '{"64": ["S8 S16 D20", "S16 S8 D20", "T16 D8"]}');
    final favorites = Favorites(storage);
    await favorites.load();
    expect(favorites.routesFor(64).map((x) => x.notation), ['S16 S8 D20', 'T16 D8']);
    expect(await favorites.toggle(64, r('S8 S16 D20')), isFalse); // one press takes it away
    expect(favorites.routesFor(64).map((x) => x.notation), ['T16 D8']);
  });

  test('the game loads them and keeps them across starts', () async {
    final storage = InMemoryStorageService();
    final game = createGameController(storage);
    await game.init();
    expect(await game.toggleFavorite(43, r('T11 D5')), isTrue);
    final again = createGameController(storage);
    await again.init();
    expect(again.favorites.isFavorite(43, r('T11 D5')), isTrue);
  });
}

void noCheckoutNumbersTests() {
  test('Favorites screen: the numbers with no checkout are crossed out in red', () {
    final source = File('lib/ui/favorites_ui.dart').readAsStringSync();
    final css = File('web/styles.css').readAsStringSync();
    expect(source, contains("cls: 'fav-number none'"));
    expect(source, contains('ctx.game.hasNoCheckout(n)'));
    final rule = RegExp(r'\.fav-number\.none \{[^}]*\}').firstMatch(css)!.group(0)!;
    expect(rule, contains('var(--burgundy)'));
    expect(css, contains('.fav-number.none::after'));
    // The seven numbers that cannot be checked out.
    final game = createGameController(InMemoryStorageService());
    expect([for (var n = 2; n <= 170; n++) if (game.hasNoCheckout(n)) n],
        [159, 162, 163, 165, 166, 168, 169]);
  });
}

void yourRouteTests() {
  CheckoutRoute r(String text) => CheckoutRoute.parse(text);

  group('your own checkout can be a favorite', () {
    test('when it ends on a double and adds up to the number - optimal or not', () {
      expect(r('S20 D10').isCheckoutFor(40), isTrue);
      expect(r('T20 D20').isCheckoutFor(100), isTrue);
      expect(r('S1 S1 D19').isCheckoutFor(40), isTrue);
      expect(r('S20 Bull').isCheckoutFor(70), isTrue);
      expect(r('D20').isCheckoutFor(40), isTrue);
      // A route that finishes early still adds up (the result says it was a miss).
      expect(r('T16 D8').isCheckoutFor(64), isTrue);
    });

    test('not when the last dart is no double, or it does not add up', () {
      expect(r('S20 S20').isCheckoutFor(40), isFalse);
      expect(r('T20 D10').isCheckoutFor(100), isFalse);
      expect(r('S20 D10').isCheckoutFor(41), isFalse);
      expect(CheckoutRoute(const []).isCheckoutFor(0), isFalse);
      expect(r('S1 S1 S1 D1').isCheckoutFor(5), isFalse); // four darts
    });

    test('a route that is not optimal is saved and listed like any other', () async {
      final game = createGameController(InMemoryStorageService());
      await game.init();
      final route = r('S1 S19 D10'); // 1 + 19 + 20 = 40, not an optimal way
      expect(route.isCheckoutFor(40), isTrue);
      expect(await game.toggleFavorite(40, route), isTrue);
      expect(game.favorites.isFavorite(40, r('S19 S1 D10')), isTrue); // any order of the setup darts
      expect(game.favorites.routesFor(40).any(route.isEquivalentTo), isTrue);
      expect(game.favorites.dartCountsFor(40), containsAll([1, 3]));
    });

    test('the result screen puts the dart on "Your darts", and a press does not redraw the screen', () {
      final source = File('lib/ui/result_screen.dart').readAsStringSync();
      expect(source, contains('favoriteForYourRoute(ctx, challenge.target, result.playerRoute)'));
      final controller = File('lib/src/game/game_controller.dart').readAsStringSync();
      final toggle = controller.substring(controller.indexOf('Future<bool> toggleFavorite'));
      expect(toggle.substring(0, toggle.indexOf(';')), isNot(contains('_notify')));
    });
  });

  test('Favorites screen: crossed out in red says "No checkout!", a grey one "No favorites!", over the number', () {
    final source = File('lib/ui/favorites_ui.dart').readAsStringSync();
    expect(source, contains("_toastNumber(ctx, n, cls: 'fav-number none', ariaLabel: tr('{n}: no checkout', {'n': n}), says: tr('No checkout!'))"));
    expect(source, contains("_toastNumber(ctx, n, cls: 'fav-number', ariaLabel: tr('{n}: no favorites', {'n': n}), says: tr('No favorites!'))"));
    expect(source, isNot(contains('disabled: true')));
    expect(source, contains('ctx.toast(says, low: true, at: (x: x, y: box.top + box.height / 2, width: width));'));
  });

  test('Favorites screen: under the title, how many numbers have a favorite and how many favorites in all', () {
    final source = File('lib/ui/favorites_ui.dart').readAsStringSync();
    expect(source.indexOf("el('p', cls: 'fav-count'"), greaterThan(source.indexOf("el('h2', text: tr('Favorites'))")));
    expect(source, contains("trn(numbers, '{n} number saved', '{n} numbers saved')"));
    expect(source, contains("trn(routes, '{n} favorite in total', '{n} favorites in total')"));
  });

  test('favorites are kept on the phone, not under the player name: a new name keeps them', () {
    expect(Favorites.storageKey, 'dartle.favorites.v1');
    final source = File('lib/src/favorites/favorites.dart').readAsStringSync();
    expect(source, isNot(contains('playerName')));
  });
}
