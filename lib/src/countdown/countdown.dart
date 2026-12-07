import 'dart:convert';
import 'dart:math';

import '../storage/read_each.dart';

/// The ring of a segment on the board: a single, double or treble of 1 to
/// 20, the outer bull (25) or the Bull (50).
enum CountdownRing { single, double, treble, outerBull, bull }

/// The kinds of segment a player picks to aim at: singles, doubles,
/// trebles. The outer bull (25) is a single and the Bull (50) a double, as
/// on the board.
enum CountdownKind { s, d, t }

/// A segment to aim at in Countdown, written as it is called: "S17", "D1",
/// "T20", "25" or "Bull".
class CountdownTarget {
  const CountdownTarget(this.ring, this.number);

  final CountdownRing ring;

  /// 1 to 20; 25 for the outer bull and 50 for the Bull.
  final int number;

  String get label => switch (ring) {
        CountdownRing.single => 'S$number',
        CountdownRing.double => 'D$number',
        CountdownRing.treble => 'T$number',
        CountdownRing.outerBull => '25',
        CountdownRing.bull => 'Bull',
      };

  CountdownKind get kind => switch (ring) {
        CountdownRing.single || CountdownRing.outerBull => CountdownKind.s,
        CountdownRing.double || CountdownRing.bull => CountdownKind.d,
        CountdownRing.treble => CountdownKind.t,
      };

  /// Every segment of the board, each once: 62 of them.
  static final List<CountdownTarget> all = [
    for (final ring in [CountdownRing.single, CountdownRing.double, CountdownRing.treble])
      for (var n = 1; n <= 20; n++) CountdownTarget(ring, n),
    const CountdownTarget(CountdownRing.outerBull, 25),
    const CountdownTarget(CountdownRing.bull, 50),
  ];

  /// A segment of the [kinds] picked (all of them when none), at random -
  /// never [not] (the one just played) twice in a row.
  static CountdownTarget random(Random random, {CountdownTarget? not, Set<CountdownKind> kinds = const {}}) {
    final pool = [for (final t in all) if (kinds.isEmpty || kinds.contains(t.kind)) t];
    while (true) {
      final pick = pool[random.nextInt(pool.length)];
      if (pick != not) return pick;
    }
  }

  /// The segment a player typed: a letter and a number - S, D or T (small
  /// or capital) and 1 to 20 ("s17", "D1", "T20") - or "Bull"; spaces round
  /// it do not count. Null for anything else (25 among it: typed, only the
  /// Bull).
  static CountdownTarget? typed(String text) {
    final t = text.trim().toUpperCase();
    if (t == 'BULL') return const CountdownTarget(CountdownRing.bull, 50);
    final match = RegExp(r'^([SDT])([1-9]|1[0-9]|20)$').firstMatch(t);
    if (match == null) return null;
    final ring = switch (match[1]) { 'S' => CountdownRing.single, 'D' => CountdownRing.double, _ => CountdownRing.treble };
    return CountdownTarget(ring, int.parse(match[2]!));
  }

  /// The segment written as [label]; null for anything else.
  static CountdownTarget? fromLabel(String label) => all.where((t) => t.label == label).firstOrNull;

  @override
  bool operator ==(Object other) => other is CountdownTarget && other.ring == ring && other.number == number;

  @override
  int get hashCode => Object.hash(ring, number);

  @override
  String toString() => label;
}

/// One round played: [hits] on the segment [label] in [seconds].
class CountdownRound {
  const CountdownRound({required this.label, required this.hits, required this.seconds, required this.at});

  final String label;
  final int hits;
  final int seconds;

  /// When the round ended.
  final DateTime at;

  /// Hits a minute: 5 in 2 minutes is 2.5, better than 5 in 10 (0.5).
  double get perMinute => seconds <= 0 ? 0 : hits * 60 / seconds;

  /// The same round with [to] hits.
  CountdownRound withHits(int to) => CountdownRound(label: label, hits: to, seconds: seconds, at: at);

  Map<String, Object?> toJson() => {'s': label, 'h': hits, 't': seconds, 'at': at.millisecondsSinceEpoch};

  static CountdownRound fromJson(Map<String, Object?> json) => CountdownRound(
        label: json['s'] as String,
        hits: (json['h'] as num).toInt(),
        seconds: (json['t'] as num).toInt(),
        at: DateTime.fromMillisecondsSinceEpoch((json['at'] as num).toInt()),
      );
}

/// Every player's rounds on this phone, by name (the name of the welcome
/// screen; "Marko" and "marko " are one player).
class CountdownArchive {
  CountdownArchive([Map<String, List<CountdownRound>>? players]) : players = players ?? {};

  final Map<String, List<CountdownRound>> players;

  /// Rounds shorter than this are kept, but none of them can be a best: one
  /// lucky hit in 10 seconds would be 6 a minute for ever.
  static const int secondsForBest = 60;

  /// The most kept for one player; the oldest go first.
  static const int kept = 1000;

  static String _key(String player) => player.trim().toLowerCase();

  /// [player]'s rounds, the newest first.
  List<CountdownRound> roundsOf(String player) =>
      [...?players[_key(player)]]..sort((a, b) => b.at.compareTo(a.at));

  void add(String player, CountdownRound round) {
    final list = players.putIfAbsent(_key(player), () => [])..add(round);
    if (list.length > kept) list.removeRange(0, list.length - kept);
  }

  /// [player]'s round [old] (the same segment, time, hits and end) put back
  /// as [now]: a hit added or taken away once the time was up. False when
  /// it is not there.
  bool replace(String player, CountdownRound old, CountdownRound now) {
    final list = players[_key(player)];
    if (list == null) return false;
    for (var i = list.length - 1; i >= 0; i--) {
      final r = list[i];
      if (r.at == old.at && r.label == old.label && r.seconds == old.seconds && r.hits == old.hits) {
        list[i] = now;
        return true;
      }
    }
    return false;
  }

  /// [from]'s rounds become [to]'s: the player of this phone renamed (or
  /// back on a new phone with another name). Not when [to] has rounds of
  /// its own - a name that played here already is another player. True when
  /// any moved.
  bool rename(String from, String to) {
    final a = _key(from), b = _key(to);
    if (a == b || (players[b]?.isNotEmpty ?? false)) return false;
    final rounds = players.remove(a);
    if (rounds == null || rounds.isEmpty) return false;
    players[b] = rounds;
    return true;
  }

  /// [player]'s best round on the segment [label]: the most hits a minute,
  /// of rounds of at least [secondsForBest] with a hit; of two as good, the
  /// first. Each segment has its own.
  CountdownRound? bestOf(String player, String label) {
    CountdownRound? best;
    for (final round in players[_key(player)] ?? const <CountdownRound>[]) {
      if (round.label != label || round.seconds < secondsForBest || round.hits <= 0) continue;
      if (best == null || round.perMinute > best.perMinute) best = round;
    }
    return best;
  }

  /// [player]'s rounds that ended on the day of [day] (for the summary at
  /// "End").
  List<CountdownRound> roundsOn(String player, DateTime day) => [
        for (final round in players[_key(player)] ?? const <CountdownRound>[])
          if (round.at.year == day.year && round.at.month == day.month && round.at.day == day.day) round
      ];

  /// How long [player] played on the day of [day]: the time of every round
  /// that ended that day, added up. A new day starts at 0.
  int secondsOn(String player, DateTime day) => [
        for (final round in players[_key(player)] ?? const <CountdownRound>[])
          if (round.at.year == day.year && round.at.month == day.month && round.at.day == day.day) round.seconds
      ].fold(0, (a, b) => a + b);

  String toJson() => jsonEncode({
        'players': {
          for (final entry in players.entries) entry.key: [for (final r in entry.value) r.toJson()],
        },
      });

  /// Read back; a round that cannot be read is left out alone, and anything
  /// else unreadable is an empty archive.
  static CountdownArchive fromJson(String? text) {
    if (text == null || text.isEmpty) return CountdownArchive();
    try {
      final players = readAs<Map<String, Object?>>((jsonDecode(text) as Map<String, Object?>)['players']) ?? const {};
      return CountdownArchive({
        for (final entry in players.entries)
          entry.key: readEach(entry.value, CountdownRound.fromJson),
      });
    } on Object {
      return CountdownArchive();
    }
  }
}

/// A sound of the countdown.
enum CountdownSignal {
  /// Half the time gone.
  half,

  /// A minute left.
  minute,

  /// 10 seconds left.
  warn,

  /// The last 5 seconds, one each: a rhythm that gets faster and higher
  /// to the end.
  five,
  four,
  three,
  two,
  one,

  /// Time is up: a happy "the end".
  end,

  /// A round starts (a new segment): a happy start.
  start,

  /// "Hit" pressed, and a hit undone.
  hit,
  undo,

  /// The third quick "Hit" in a row ([HitStreak]): all three darts of a
  /// visit hit - the blip, then a happy flourish.
  allThree,

  /// Not of Countdown: a number checked out in Practice (a short "ding-ding!").
  cheer;

  /// The signal of the last [second] seconds (5 to 1).
  static CountdownSignal last(int second) => const [one, two, three, four, five][second - 1];
}

/// The rules of the clock of a round.
abstract final class CountdownClock {
  /// The break with the round's numbers, counting 10 to 0, before the next
  /// one (time to add a hit thrown in the last seconds).
  static const int breakSeconds = 10;

  /// "Start in" 5, 4, 3, 2, 1: back from a new time or segment, before the
  /// clock runs again.
  static const int startInSeconds = 5;

  /// The shortest round that can be set, and the longest.
  static const int shortest = 15;
  static const int longest = 99 * 60 + 55;

  /// The signals heard while the time left went from [before] to [after]
  /// seconds (it only goes down) in a round of [total] seconds: half the
  /// time gone (when that is over 10 seconds and not the minute), a minute
  /// left (in a round longer than that), 10 seconds left, the rhythm of
  /// each of 5, 4, 3, 2 and 1, and the end at 0.
  static List<CountdownSignal> crossed(double before, double after, {int? total}) {
    bool reached(num mark) => before > mark && after <= mark;
    final half = total == null ? null : total / 2;
    return [
      if (half != null && half > 10 && half != 60 && reached(half)) CountdownSignal.half,
      if (total != null && total > 60 && reached(60)) CountdownSignal.minute,
      if (reached(10)) CountdownSignal.warn,
      for (var second = 5; second >= 1; second--)
        if (reached(second)) CountdownSignal.last(second),
      if (reached(0)) CountdownSignal.end,
    ];
  }

  /// What the clock shows for [left] seconds, whole seconds rounded up (so
  /// 0 only when the time is up): "06:42" from a minute up, then only the
  /// seconds - "42", and under 10 one figure, "7".
  static String face(double left) {
    final whole = left <= 0 ? 0 : left.ceil();
    if (whole < 60) return '$whole';
    return '${(whole ~/ 60).toString().padLeft(2, '0')}:${(whole % 60).toString().padLeft(2, '0')}';
  }

  /// A length of time in words: "1 h 5 min", "2 min", "1 min 30 s", "45 s".
  static String span(int seconds) {
    final hours = seconds ~/ 3600, minutes = seconds % 3600 ~/ 60, rest = seconds % 60;
    if (hours > 0) return minutes == 0 ? '$hours h' : '$hours h $minutes min';
    if (minutes == 0) return '$rest s';
    return rest == 0 ? '$minutes min' : '$minutes min $rest s';
  }
}

/// "Hit" pressed three times in a row, each less than [gap] after the one
/// before: all three darts of a visit hit what they had to (then a cheer,
/// not just a blip). After the third it starts again.
class HitStreak {
  static const Duration gap = Duration(seconds: 1);

  int _count = 0;
  DateTime? _last;

  /// A hit at [at]: whether it is the third of a quick three.
  bool hit(DateTime at) {
    final last = _last;
    _count = last != null && at.difference(last) < gap ? _count + 1 : 1;
    _last = at;
    if (_count < 3) return false;
    reset();
    return true;
  }

  /// A hit undone, or a new round: the next hit is the first again.
  void reset() {
    _count = 0;
    _last = null;
  }
}
