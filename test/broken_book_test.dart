import 'dart:convert';

import 'package:dartle/dartle.dart';
import 'package:test/test.dart';

/// A book online that is broken - a field of another kind (an older or newer
/// version, a mistake), or no book at all - must never empty the phones.
class _Remote implements FelgaRemote {
  final Map<String, RemoteFelga> places = {};

  @override
  Future<String> me() async => 'x';

  @override
  Future<RemoteFelga?> fetch(String key) async => places[key];

  @override
  Future<int?> revOf(String key) async => places[key]?.rev;

  @override
  Future<bool> push(String key, RemoteFelga next) async {
    if (next.rev != (places[key]?.rev ?? 0) + 1) return false;
    places[key] = next;
    return true;
  }
}

void main() {
  test('a Plan with one broken training still reads everything else', () {
    final good = PlanBook()
      ..members.add(PlanMember(id: 'a', name: 'Ana', uid: 'ua'))
      ..matches.add(PlanMatch(id: 'm', date: '2026-12-11', time: '19:00'));
    final json = jsonDecode(good.toJson()) as Map<String, Object?>;
    json['slots'] = [
      {'id': 's', 'weekday': 3, 'time': '20:00'}, // 'day' missing
    ];
    json['votes'] = {
      'm:m': {'a': ['y', 'later']}, // a time that is not a number
    };
    final read = PlanBook.fromJson(jsonEncode(json));
    expect(read.members.single.uid, 'ua');
    expect(read.matches.single.id, 'm');
    expect(read.slots, isEmpty, reason: 'only the broken one left out');
  });

  test('a Felgalizacija with one broken line still reads everything else', () {
    final good = FelgaLedger()
      ..add('Ana')
      ..add('Bruno');
    final json = jsonDecode(good.toJson()) as Map<String, Object?>;
    (json['members'] as List).add({'points': 3}); // no name
    json['log'] = [
      {'id': 'x', 'at': 'yesterday'},
    ];
    json['price'] = 'fifty';
    final read = FelgaLedger.fromJson(jsonEncode(json));
    expect(read.members.map((m) => m.name), ['Ana', 'Bruno']);
    expect(read.log, isEmpty);
  });

  for (final broken in ['{}', '"nothing"', '{"members": 5}', 'not json']) {
    test('online "$broken": not taken in, the good copy goes over it', () async {
      final online = _Remote();
      final mine = FelgaLedger()..add('Ana');
      online.places['k'] = RemoteFelga('Klub', mine.toJson(), 1);
      var copy = FelgaCopy(name: 'Klub', book: mine.toJson(), rev: 1, baseName: 'Klub', baseBook: mine.toJson());
      online.places['k'] = RemoteFelga('Klub', broken, 2);
      copy = await syncFelga(online, 'k', copy);
      expect(FelgaLedger.fromJson(copy.book).members.single.name, 'Ana', reason: 'nothing emptied here');
      expect(FelgaLedger.fromJson(online.places['k']!.book).members.single.name, 'Ana', reason: 'repaired online');
      expect(online.places['k']!.rev, 3);
    });
  }
}
