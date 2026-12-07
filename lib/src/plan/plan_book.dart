import 'dart:convert';
import 'dart:math' as math;

import '../felga/felga_ledger.dart' show FelgaLogEntry, nameOrder;
import '../felga/felga_online.dart';
import '../storage/read_each.dart';

/// An answer to "Will you come?": Yes, No, Maybe - and, to a match, "I come
/// if people are missing".
enum PlanVote {
  yes('y'),
  no('n'),
  maybe('m'),
  ifNeeded('i');

  const PlanVote(this.code);
  final String code;

  /// The answers there are to a match, or to a training (an old "I come if
  /// people are missing" to a training reads as no answer).
  static List<PlanVote> to({required bool match}) => match ? values : const [yes, no, maybe];

  static PlanVote? fromCode(String? code) => values.where((v) => v.code == code).firstOrNull;
}

/// One person of a Plan: a name of their own choosing, and the account (the
/// device's online sign-in) it belongs to once someone has said "that is me".
class PlanMember {
  PlanMember({required this.id, required this.name, this.uid, List<int>? extra, this.quiet = false, this.push})
      : extra = extra != null && extra.length == 4 ? [...extra] : [0, 0, 0, 0];

  /// Never changes (a new name keeps the votes).
  final String id;
  String name;
  String? uid;

  /// What was typed over their counts, as what is added to each: trainings
  /// came, trainings held, matches came, matches held.
  final List<int> extra;

  /// Whether they turned the reminders on their phone off (in the settings
  /// of the Plan).
  bool quiet;

  /// Where their phone is told things (its push address, from Firebase Cloud
  /// Messaging), once they turned the notifications on there; none before.
  /// Of no use to anyone without the key that sends, so the members may see it.
  String? push;
}

/// A training every week: on [weekday] (1 Monday ... 7 Sunday) at [time]
/// ("19:00") at [place] (an address, or none), from [since] (the day it was
/// added: none before it) - or, with [only], on that one day alone (made
/// from "When training?").
class PlanSlot {
  PlanSlot({required this.id, required this.weekday, required this.time, this.place = '', String? since, this.only})
      : since = since ?? only ?? planDate(DateTime.now());

  final String id;
  int weekday;
  String time;
  String place;
  String since;

  /// The one day ("2026-12-10") it is held on; null, every week.
  String? only;
}

/// A match on [date] ("2026-12-05") at [time] at [place] (an address, or none).
class PlanMatch {
  PlanMatch({required this.id, required this.date, required this.time, this.place = '', this.round});

  final String id;
  String date;
  String time;
  String place;

  /// Which round of the league it is (typed in; none: not shown).
  int? round;
}

/// Food to order for a home match ([match]: its id), voted for by everyone.
class PlanFood {
  PlanFood({required this.id, required this.match, required this.name});

  final String id;
  final String match;
  String name;
}

/// Whether a match at [place] is at home - any word of it "Doma", "Domaća"
/// or "Quattro" ("Quattro, doma", "PK Quattro"; big or small letters
/// alike): then we order the food; anywhere else the hosts treat us.
/// Nothing written yet: null (neither).
bool? planAtHome(String place) {
  final words = place.toLowerCase().split(RegExp(r'[^\p{L}]+', unicode: true)).where((w) => w.isNotEmpty);
  if (words.isEmpty) return null;
  return words.any(const {'doma', 'domaća', 'domaca', 'home', 'quattro'}.contains);
}

/// A place to train that can be voted for (under "When training?").
class PlanPlace {
  PlanPlace({required this.id, required this.name});

  final String id;
  String name;
}

/// The Monday of [day]'s week.
DateTime planMonday(DateTime day) => DateTime(day.year, day.month, day.day - (day.weekday - 1));

/// A mark someone made, and when (the later of two marks wins).
class PlanMark {
  PlanMark(this.value, this.at);

  final String value;
  final int at;
}

/// One training or match on a day: what is voted on and what is confirmed.
class PlanTerm {
  PlanTerm({required this.key, required this.match, required this.start});

  /// `t:slot-id:yyyy-mm-dd` for a training, `m:match-id` for a match.
  final String key;
  final bool match;
  final DateTime start;
}

/// "2026-12-05".
String planDate(DateTime day) =>
    '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

DateTime? _readDate(String date, String time) {
  final d = date.split('-').map(int.tryParse).toList();
  final t = time.split(':').map(int.tryParse).toList();
  if (d.length != 3 || d.contains(null) || t.length != 2 || t.contains(null)) return null;
  return DateTime(d[0]!, d[1]!, d[2]!, t[0]!, t[1]!);
}

/// A Plan: its members, the trainings of every week, the matches, everyone's
/// vote on each training and match, and who came (confirmed after it).
class PlanBook {
  PlanBook({
    this.password,
    List<PlanMember>? members,
    List<PlanSlot>? slots,
    List<PlanMatch>? matches,
    Map<String, Map<String, PlanMark>>? votes,
    Map<String, Map<String, PlanMark>>? came,
    Set<String>? removed,
    Set<String>? announced,
    Set<String>? fromFelga,
    List<PlanPlace>? places,
    List<String>? times,
    List<PlanFood>? foods,
    Map<String, PlanMark>? noTraining,
    this.pollWeek,
    this.passwordBy,
    List<FelgaLogEntry>? log,
  })  : places = places ?? [],
        log = log ?? [],
        noTraining = noTraining ?? {},
        foods = foods ?? [],
        times = times ?? [],
        members = members ?? [],
        slots = slots ?? [],
        matches = matches ?? [],
        votes = votes ?? {},
        came = came ?? {},
        removed = removed ?? {},
        announced = announced ?? {},
        fromFelga = fromFelga ?? {};

  /// The password to join it now (every member's phone learns a new one).
  String? password;
  final List<PlanMember> members;
  final List<PlanSlot> slots;
  final List<PlanMatch> matches;

  /// By term key, by member id: their vote ([PlanVote.code]).
  final Map<String, Map<String, PlanMark>> votes;

  /// By term key, by member id: "y" came, "n" did not (confirmed after it).
  final Map<String, Map<String, PlanMark>> came;

  /// Trainings and matches someone took out of the history (term keys): not
  /// counted, not asked about any more.
  final Set<String> removed;

  /// What everyone was already told, once: the trainings agreed (their ids),
  /// the weeks with no training ([cancelledId]) and the matches short of
  /// players ([shortId]).
  final Set<String> announced;

  /// The names (lower case) of the club's Felgalizacija already brought into
  /// the Plan ([takeFelgaMembers]): one thrown out of the Plan stays out.
  final Set<String> fromFelga;

  /// The places to train that can be voted for.
  final List<PlanPlace> places;

  /// The food to order for the home matches, voted for under each.
  final List<PlanFood> foods;

  /// The food of the match [matchId], in the order it was added.
  List<PlanFood> foodOf(String matchId) => [
        for (final f in foods)
          if (f.match == matchId) f,
      ];

  /// What a food is voted under.
  static String foodKey(String foodId) => 'f:$foodId';

  /// The times ("19:00") that can be voted for, the earliest first.
  final List<String> times;

  /// The Monday of the week a training is being agreed for (as a mark: the
  /// later choice of two phones wins); none, this week.
  PlanMark? pollWeek;

  /// Who changed the club's password last (their member id) and when: the
  /// push job tells everyone else once ([PlanBook.announced] `pw:<at>`).
  PlanMark? passwordBy;

  /// What was done in it, by whom and when ("History of changes"): each
  /// vote, each training or match added, changed or deleted, who came, a
  /// name added or thrown out... The newest [logKept] are kept.
  final List<FelgaLogEntry> log;

  static const int logKept = 1000;

  /// [who] did [what] (with [args]) now: a line in the log.
  void note(String who, String what, [Map<String, String> args = const {}]) {
    final at = DateTime.now();
    log.add(FelgaLogEntry(
        id: '${at.microsecondsSinceEpoch}-${math.Random().nextInt(1 << 30)}', at: at, who: who, what: what, args: args));
    if (log.length > logKept) log.removeRange(0, log.length - logKept);
  }

  /// The week the training is agreed for: next week, if that is what was
  /// picked; otherwise this one (an old pick of a week gone by too).
  /// From Saturday on it is next week, unless this week was picked since
  /// that Saturday.
  DateTime pollMonday(DateTime now) {
    final monday = planMonday(now);
    final nextMonday = DateTime(monday.year, monday.month, monday.day + 7); // not + 7 * 24 h: a clock change
    if (now.weekday >= DateTime.saturday) {
      final saturday = DateTime(monday.year, monday.month, monday.day + 5).millisecondsSinceEpoch;
      final week = pollWeek;
      return week != null && week.value == planDate(monday) && week.at >= saturday ? monday : nextMonday;
    }
    return pollWeek?.value == planDate(nextMonday) ? nextMonday : monday;
  }

  /// The week the noon reminder asks about: this week Monday to Friday,
  /// next week from Saturday on.
  static DateTime remindMonday(DateTime now) {
    final monday = planMonday(now);
    return now.weekday >= DateTime.saturday ? DateTime(monday.year, monday.month, monday.day + 7) : monday;
  }

  /// Whether at least one training of the week of [monday] is agreed - held
  /// already or still to come (then that week's vote asks nobody more).
  bool trainingAgreed(DateTime monday) => terms(monday, DateTime(monday.year, monday.month, monday.day + 6, 23, 59))
      .any((t) => !t.match);

  void setPollWeek(DateTime monday) =>
      pollWeek = PlanMark(planDate(monday), DateTime.now().millisecondsSinceEpoch);

  /// What a day of the week of [monday] is voted under, and a place.
  static String pollDayKey(DateTime monday, int weekday) => 'w:${planDate(monday)}:d$weekday';
  static String pollPlaceKey(DateTime monday, String placeId) => 'w:${planDate(monday)}:p:$placeId';
  static String pollTimeKey(DateTime monday, String time) => 'w:${planDate(monday)}:t:$time';

  /// "Can't this week": what someone who saw the vote but cannot come picks.
  static String pollCantKey(DateTime monday) => 'w:${planDate(monday)}:x';

  /// By the Monday of a week ("2026-12-07"): "y" when there is no training
  /// that week (ticked at the foot of When training?: no reminders then).
  final Map<String, PlanMark> noTraining;

  bool noTrainingIn(DateTime monday) => noTraining[planDate(monday)]?.value == 'y';

  void setNoTraining(DateTime monday, bool on) =>
      noTraining[planDate(monday)] = PlanMark(on ? 'y' : 'n', DateTime.now().millisecondsSinceEpoch);

  /// Whether [memberId] picked anything for the week of [monday] - a day, a
  /// time, a place, or "Can't this week".
  bool answeredPoll(DateTime monday, String memberId) {
    final week = 'w:${planDate(monday)}:';
    return votes.entries.any((e) => e.key.startsWith(week) && e.value[memberId]?.value == 'y');
  }

  /// What [memberId] has still to answer by [now]: the training of the week
  /// [remindMonday] - unless they picked anything for it ("Can't this week"
  /// too), there is no training that week, or at least one training of it
  /// is agreed - and each match of the next 7 days. Nothing: no reminder.
  ({bool training, List<PlanTerm> matches}) unanswered(String memberId, DateTime now) {
    final monday = remindMonday(now);
    return (
      training: !noTrainingIn(monday) && !answeredPoll(monday, memberId) && !trainingAgreed(monday),
      matches: [
        for (final t in terms(now, now.add(const Duration(days: 7))))
          if (t.match && voteOf(t.key, memberId) == null) t,
      ],
    );
  }

  bool owesAnswer(String memberId, DateTime now) {
    final u = unanswered(memberId, now);
    return u.training || u.matches.isNotEmpty;
  }

  /// Who gets the reminder at noon of [now]: everyone with an account (so
  /// their phone can be told) who still owes an answer and did not turn the
  /// reminders off.
  List<PlanMember> toRemind(DateTime now) => [
        for (final m in listeners)
          if (owesAnswer(m.id, now)) m,
      ];

  /// Whose phones are told things: everyone with an account who did not turn
  /// the notifications off.
  List<PlanMember> get listeners => [
        for (final m in members)
          if (m.uid != null && !m.quiet) m,
      ];

  /// The agreed trainings nobody was told of yet ([listeners] are told, then
  /// [markAnnounced]): each training whose next time is still to come within
  /// 7 days - one of every week told once, the first time.
  List<PlanTerm> toAnnounce(DateTime now) {
    final seen = <String>{};
    return [
      for (final t in terms(now, now.add(const Duration(days: 7))))
        // A week with no training: only that it is cancelled ([toCancel]).
        if (slotOf(t) case final slot?
            when !noTrainingIn(planMonday(t.start)) && !announced.contains(slot.id) && seen.add(slot.id))
          t,
    ];
  }

  void markAnnounced(PlanTerm term) {
    final slot = slotOf(term);
    if (slot != null) announced.add(slot.id);
  }

  /// This week and the next, when "No training" is ticked for it and nobody
  /// was told yet (told once: [cancelledId] goes in [announced]).
  List<DateTime> toCancel(DateTime now) {
    final monday = planMonday(now);
    return [
      for (final week in [monday, DateTime(monday.year, monday.month, monday.day + 7)])
        if (noTrainingIn(week) && !announced.contains(cancelledId(week))) week,
    ];
  }

  static String cancelledId(DateTime monday) => 'off:${planDate(monday)}';

  /// How many members said yes to [term].
  int yesFor(String term) => members.where((m) => voteOf(term, m.id) == PlanVote.yes).length;

  /// On a Thursday: the matches of the next 7 days with fewer than 4 yes,
  /// nobody told yet (told once: [shortId] goes in [announced]).
  List<PlanTerm> toShortHanded(DateTime now) => now.weekday != DateTime.thursday
      ? const []
      : [
          for (final t in terms(now, now.add(const Duration(days: 7))))
            if (t.match && yesFor(t.key) < 4 && !announced.contains(shortId(t))) t,
        ];

  static String shortId(PlanTerm match) => 'short:${match.key}';

  /// The place picked most for the week being agreed (of two as many, the
  /// first by name); '' when there is no place.
  String pollBestPlace(DateTime now) {
    final monday = pollMonday(now);
    var best = '';
    var most = -1;
    for (final p in [...places]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()))) {
      final n = pickers(pollPlaceKey(monday, p.id)).length;
      if (n > most) (best, most) = (p.name, n);
    }
    return best;
  }

  /// The day and the time picked most for the week being agreed (of as many
  /// picks, the earliest; never a day gone by): what a training is made of.
  /// No time to pick: 19:00.
  ({DateTime day, String time}) pollBest(DateTime now) {
    final monday = pollMonday(now);
    final today = DateTime(now.year, now.month, now.day);
    DateTime? day;
    var most = -1;
    for (var i = 0; i < 7; i++) {
      final d = DateTime(monday.year, monday.month, monday.day + i);
      if (d.isBefore(today)) continue;
      final n = pickers(pollDayKey(monday, d.weekday)).length;
      if (n > most) (day, most) = (d, n);
    }
    var time = '19:00';
    most = -1;
    for (final t in [...times]..sort()) {
      final n = pickers(pollTimeKey(monday, t)).length;
      if (n > most) (time, most) = (t, n);
    }
    return (day: day ?? today, time: time);
  }

  /// Whether one day alone (none gone by) of the week being agreed is picked
  /// most: only then is there a best day. Two or more as many: a tie, none.
  bool pollOneBest(DateTime now) {
    final monday = pollMonday(now);
    final today = DateTime(now.year, now.month, now.day);
    var most = 0, atMost = 0;
    for (var i = 0; i < 7; i++) {
      final d = DateTime(monday.year, monday.month, monday.day + i);
      if (d.isBefore(today)) continue;
      final n = pickers(pollDayKey(monday, d.weekday)).length;
      if (n > most) {
        most = n;
        atMost = 1;
      } else if (n == most && n > 0) {
        atMost++;
      }
    }
    return most > 0 && atMost == 1;
  }

  /// A training on [day] alone, at [time] at [place].
  PlanSlot addOnce(DateTime day, String time, String place) {
    final slot = PlanSlot(id: newId(), weekday: day.weekday, time: time, place: place, only: planDate(day));
    slots.add(slot);
    return slot;
  }

  /// Whether [memberId] picked [key] (a day or a place of a week).
  bool picked(String key, String memberId) => votes[key]?[memberId]?.value == 'y';

  /// "Can't this week" picked takes back every other pick of that week; a
  /// day, a time or a place picked takes back "Can't this week".
  void pick(String key, String memberId, bool on) {
    final at = DateTime.now().millisecondsSinceEpoch;
    (votes[key] ??= {})[memberId] = PlanMark(on ? 'y' : 'n', at);
    final week = RegExp(r'^w:(\d{4}-\d\d-\d\d):').firstMatch(key)?.group(1);
    if (!on || week == null) return;
    final cant = 'w:$week:x';
    for (final MapEntry(key: other, value: marks) in votes.entries) {
      final clash = key == cant ? other.startsWith('w:$week:') && other != cant : other == cant;
      if (clash && marks[memberId]?.value == 'y') marks[memberId] = PlanMark('n', at);
    }
  }

  /// The members who picked [key].
  List<PlanMember> pickers(String key) => [
        for (final m in members)
          if (picked(key, m.id)) m,
      ];

  static String newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${math.Random().nextInt(1 << 30).toRadixString(36)}';

  /// Whether [name] (any case, spaces round it left out) is a member's name
  /// already - [except] left out. Members are told apart by their names, so
  /// two of one name would become one on every phone.
  bool hasName(String name, {PlanMember? except}) =>
      members.any((m) => m != except && m.name.trim().toLowerCase() == name.trim().toLowerCase());

  /// [name], or with " 2", " 3" ... after it when it is taken.
  String freeName(String name) {
    final trimmed = name.trim();
    var free = trimmed;
    for (var n = 2; hasName(free); n++) {
      free = '$trimmed $n';
    }
    return free;
  }

  PlanMember? memberOf(String uid) => members.where((m) => m.uid == uid).firstOrNull;
  PlanMember? member(String id) => members.where((m) => m.id == id).firstOrNull;
  List<PlanMember> get unsynced => [for (final m in members) if (m.uid == null) m];

  /// The member [memberId] is [uid]'s from now on: its person came back on a
  /// new phone (the old one's account is lost with it, and is told nothing
  /// more). A member [uid] had here meanwhile (it joined as a new one) goes
  /// into it - its answers where [memberId] has none, its notifications - and
  /// goes. False when there is no [memberId].
  bool moveTo(String memberId, String uid) {
    final target = members.where((m) => m.id == memberId).firstOrNull;
    if (target == null) return false;
    final now = memberOf(uid);
    if (now != null && !identical(now, target)) {
      for (final marks in [votes, came]) {
        for (final byMember in marks.values) {
          final mark = byMember.remove(now.id);
          if (mark != null) byMember.putIfAbsent(target.id, () => mark);
        }
      }
      target
        ..quiet = now.quiet
        ..push = now.push;
      members.remove(now);
    } else if (now == null) {
      target.push = null; // the old phone's address: told nothing more
    }
    target.uid = uid;
    return true;
  }

  PlanMember add(String name, {String? uid}) {
    final member = PlanMember(id: newId(), name: name.trim(), uid: uid);
    members.add(member);
    return member;
  }

  /// The people of the club's Felgalizacija ([people]: name and account)
  /// the Plan has not brought in yet, brought in - each once: one thrown out
  /// of the Plan later stays out. Someone the Plan has already (the same
  /// account, or the same name) is not added twice; a name of the Plan nobody
  /// took gets the account they have in the Felgalizacija. One added on two
  /// phones at once is one (its id comes from the name). True when anything
  /// changed. (The other way round nothing is brought: someone in the Plan
  /// need not be in the Felgalizacija.)
  bool takeFelgaMembers(List<({String name, String? uid})> people) {
    var changed = false;
    for (final p in people) {
      final name = p.name.trim();
      final key = name.toLowerCase();
      if (key.isEmpty || fromFelga.contains(key)) continue;
      fromFelga.add(key);
      changed = true;
      final uid = p.uid;
      if (uid != null && memberOf(uid) != null) continue;
      final same = members.where((m) => m.name.trim().toLowerCase() == key).firstOrNull;
      if (same != null) {
        if (same.uid == null && uid != null) same.uid = uid;
        continue;
      }
      members.add(PlanMember(id: 'felga:$key', name: name, uid: uid));
    }
    return changed;
  }

  /// The trainings and matches from [from] to [to], the soonest first.
  List<PlanTerm> terms(DateTime from, DateTime to) {
    final out = <PlanTerm>[];
    for (var day = DateTime(from.year, from.month, from.day); !day.isAfter(to); day = day.add(const Duration(days: 1))) {
      for (final slot in slots) {
        if (slot.weekday != day.weekday || planDate(day).compareTo(slot.since) < 0) continue;
        if (slot.only != null && slot.only != planDate(day)) continue;
        final start = _readDate(planDate(day), slot.time);
        if (start != null && !start.isBefore(from) && !start.isAfter(to)) {
          out.add(PlanTerm(key: 't:${slot.id}:${planDate(day)}', match: false, start: start));
        }
      }
    }
    for (final m in matches) {
      final start = _readDate(m.date, m.time);
      if (start != null && !start.isBefore(from) && !start.isAfter(to)) {
        out.add(PlanTerm(key: 'm:${m.id}', match: true, start: start));
      }
    }
    return out..sort((a, b) => a.start.compareTo(b.start));
  }

  /// "This week": each training and match of today (one that has begun
  /// stays all day, "Now" on it - and is in the History as well, to confirm
  /// who came) through the 6 days after, and every match later than that too
  /// - a match is fixed long ahead, so it shows as soon as it is added.
  List<PlanTerm> upcoming(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final weekEnd = DateTime(now.year, now.month, now.day + 6, 23, 59);
    return [
      ...terms(today, weekEnd),
      for (final m in matches)
        if (_readDate(m.date, m.time) case final start? when start.isAfter(weekEnd))
          PlanTerm(key: 'm:${m.id}', match: true, start: start),
    ]..sort((a, b) => a.start.compareTo(b.start));
  }

  PlanVote? voteOf(String term, String memberId) => PlanVote.fromCode(votes[term]?[memberId]?.value);

  void vote(String term, String memberId, PlanVote vote) =>
      (votes[term] ??= {})[memberId] = PlanMark(vote.code, DateTime.now().millisecondsSinceEpoch);

  /// Whether [memberId] comes to the training [term]: their own "Coming"
  /// (or taken back) - else, not answered, whether they picked its day for
  /// its week in When training? (so they come until they take it back).
  bool comesTo(PlanTerm term, String memberId) {
    final own = voteOf(term.key, memberId);
    if (own != null) return own == PlanVote.yes;
    return picked(pollDayKey(planMonday(term.start), term.start.weekday), memberId);
  }

  /// Whether [memberId] said themselves that they do not come to [term]
  /// ("Coming" taken back) - not just not answered.
  bool notComing(PlanTerm term, String memberId) {
    final own = voteOf(term.key, memberId);
    return own != null && own != PlanVote.yes;
  }

  /// "I'm late" to the training [term] is kept under this key, by member
  /// (with when it was pressed).
  static String lateKey(String term) => 'l:$term';

  /// Whether [memberId] said they are late to [term].
  bool isLate(String term, String memberId) => votes[lateKey(term)]?[memberId]?.value == 'y';

  /// [memberId] late to [term] ([on]), or not after all: the push job tells
  /// everyone else coming to it once ([lateId]).
  void setLate(String term, String memberId, bool on) =>
      (votes[lateKey(term)] ??= {})[memberId] = PlanMark(on ? 'y' : 'n', DateTime.now().millisecondsSinceEpoch);

  /// "I'm late" pressed by [memberId] at [at] (ms) told: in [announced].
  static String lateId(String term, String memberId, int at) => 'late:$term:$memberId:$at';

  /// The "I'm late" of the trainings from a day ago on that nobody was told
  /// of yet: the training, who is late, when it was pressed.
  List<({PlanTerm term, PlanMember member, int at})> toTellLate(DateTime now) => [
        for (final t in terms(now.subtract(const Duration(days: 1)), now.add(const Duration(days: 7))))
          if (!t.match)
            for (final MapEntry(key: id, value: mark) in (votes[lateKey(t.key)] ?? const <String, PlanMark>{}).entries)
              if (mark.value == 'y' && !announced.contains(lateId(t.key, id, mark.at)))
                if (members.where((m) => m.id == id).firstOrNull case final member?) (term: t, member: member, at: mark.at),
      ];

  /// Confirmed who came to [term] ([who]: member ids that came).
  bool confirmed(String term) => came[term]?.isNotEmpty ?? false;

  void confirm(String term, Set<String> who) {
    final at = DateTime.now().millisecondsSinceEpoch;
    came[term] = {for (final m in members) m.id: PlanMark(who.contains(m.id) ? 'y' : 'n', at)};
  }

  /// The weekly training [term] is one of, or null.
  PlanSlot? slotOf(PlanTerm term) =>
      term.match ? null : slots.where((s) => term.key.startsWith('t:${s.id}:')).firstOrNull;

  /// The match [term] is, or null.
  PlanMatch? matchOf(PlanTerm term) => term.match ? matches.where((m) => term.key == 'm:${m.id}').firstOrNull : null;

  /// Where [term] is: its match's or its training's address ('' when none).
  String placeOf(PlanTerm term) => matchOf(term)?.place ?? slotOf(term)?.place ?? '';

  /// The one training or match [key] stands for (a training no longer held
  /// keeps its day, at its old time if known); null when nothing tells.
  PlanTerm? termOf(String key) {
    if (key.startsWith('m:')) {
      final m = matches.where((m) => 'm:${m.id}' == key).firstOrNull;
      final start = m == null ? null : _readDate(m.date, m.time);
      return start == null ? null : PlanTerm(key: key, match: true, start: start);
    }
    final parts = key.split(':');
    if (parts.length != 3 || parts[0] != 't') return null;
    final slot = slots.where((s) => s.id == parts[1]).firstOrNull;
    final start = _readDate(parts[2], slot?.time ?? '00:00');
    return start == null ? null : PlanTerm(key: key, match: false, start: start);
  }

  /// The trainings and matches that were, the latest first: each one held
  /// before [now] (of the last year), and each one confirmed (even of a
  /// training no longer held) - none taken out of it.
  List<PlanTerm> history(DateTime now) {
    final out = <String, PlanTerm>{};
    final yearAgo = DateTime(now.year - 1, now.month, now.day);
    for (final t in terms(yearAgo, now)) {
      if (t.start.isBefore(now)) out[t.key] = t;
    }
    for (final key in came.keys) {
      if (out.containsKey(key) || !confirmed(key)) continue;
      final t = termOf(key);
      if (t != null && t.start.isBefore(now)) out[key] = t;
    }
    out.removeWhere((key, _) => removed.contains(key));
    return out.values.toList()..sort((a, b) => b.start.compareTo(a.start));
  }

  bool cameTo(String term, String memberId) => came[term]?[memberId]?.value == 'y';

  /// [member]'s confirmed terms: how many trainings and matches they came to,
  /// of how many were confirmed while they were a member.
  ({int trainings, int trainingsOf, int matches, int matchesOf}) attendance(PlanMember member) {
    final c = counted(member);
    final e = member.extra;
    return (
      trainings: c[0] + e[0],
      trainingsOf: c[1] + e[1],
      matches: c[2] + e[2],
      matchesOf: c[3] + e[3],
    );
  }

  /// [member]'s count number [part] (0 trainings came, 1 trainings held, 2
  /// matches came, 3 matches held) typed as [value]: from now on it shows
  /// that, and goes on from there. Came to more than were held raises the
  /// held; held fewer than came lowers the came.
  void setCount(PlanMember member, int part, int value) {
    final c = counted(member);
    final shown = [for (var i = 0; i < 4; i++) c[i] + member.extra[i]];
    shown[part] = value < 0 ? 0 : value;
    final came = part - part % 2, held = came + 1;
    if (shown[came] > shown[held]) {
      if (part == came) {
        shown[held] = shown[came];
      } else {
        shown[came] = shown[held];
      }
    }
    for (var i = 0; i < 4; i++) {
      member.extra[i] = shown[i] - c[i];
    }
  }

  /// [member]'s counts from the confirmed terms alone (nothing typed over
  /// them): trainings came, trainings held, matches came, matches held.
  List<int> counted(PlanMember member) {
    var t = 0, tOf = 0, m = 0, mOf = 0;
    for (final MapEntry(key: term, value: marks) in came.entries) {
      if (removed.contains(term)) continue;
      final mark = marks[member.id];
      if (mark == null) continue;
      final isMatch = term.startsWith('m:');
      if (isMatch) {
        mOf++;
        if (mark.value == 'y') m++;
      } else {
        tOf++;
        if (mark.value == 'y') t++;
      }
    }
    return [t, tOf, m, mOf];
  }

  String toJson() => jsonEncode({
        'kind': 'plan',
        if (password != null) 'pass': password,
        'members': [
          for (final m in members) {
              'id': m.id,
              'name': m.name,
              if (m.uid != null) 'uid': m.uid,
              if (m.extra.any((x) => x != 0)) 'extra': m.extra,
              if (m.quiet) 'quiet': true,
              if (m.push != null) 'push': m.push,
            },
        ],
        'slots': [
          for (final s in slots)
            {
              'id': s.id,
              'day': s.weekday,
              'time': s.time,
              if (s.place.isNotEmpty) 'place': s.place,
              'since': s.since,
              if (s.only != null) 'only': s.only,
            },
        ],
        'matches': [
          for (final m in matches)
            {
              'id': m.id,
              'date': m.date,
              'time': m.time,
              if (m.place.isNotEmpty) 'place': m.place,
              if (m.round != null) 'round': m.round,
            },
        ],
        'votes': _marksJson(votes),
        'came': _marksJson(came),
        if (removed.isNotEmpty) 'removed': [...removed],
        if (announced.isNotEmpty) 'announced': [...announced],
        if (fromFelga.isNotEmpty) 'fromFelga': [...fromFelga],
        if (times.isNotEmpty) 'times': times,
        if (places.isNotEmpty) 'places': [for (final p in places) {'id': p.id, 'name': p.name}],
        if (foods.isNotEmpty) 'foods': [for (final f in foods) {'id': f.id, 'match': f.match, 'name': f.name}],
        if (pollWeek != null) 'pollWeek': [pollWeek!.value, pollWeek!.at],
        if (passwordBy != null) 'passwordBy': [passwordBy!.value, passwordBy!.at],
        if (noTraining.isNotEmpty)
          'noTraining': {for (final MapEntry(key: week, value: mark) in noTraining.entries) week: [mark.value, mark.at]},
        if (log.isNotEmpty)
          'log': [
            for (final e in log)
              {'id': e.id, 'at': e.at.millisecondsSinceEpoch, 'who': e.who, 'what': e.what, if (e.args.isNotEmpty) 'args': e.args},
          ],
      });

  static Map<String, Object?> _marksJson(Map<String, Map<String, PlanMark>> marks) => {
        for (final MapEntry(key: term, value: byMember) in marks.entries)
          term: {for (final MapEntry(key: id, value: mark) in byMember.entries) id: [mark.value, mark.at]},
      };

  static Map<String, Map<String, PlanMark>> _readMarks(Object? json) {
    final out = <String, Map<String, PlanMark>>{};
    if (json is! Map) return out;
    json.forEach((term, byMember) {
      if (byMember is! Map) return;
      out['$term'] = {
        for (final MapEntry(key: id, value: mark) in byMember.entries)
          if (mark case [final value, final num at]) '$id': PlanMark('$value', at.toInt()),
      };
    });
    return out;
  }

  static PlanBook fromJson(String? text) {
    if (text == null) return PlanBook();
    try {
      final data = jsonDecode(text) as Map<String, Object?>;
      List<Object?> list(String key) => readAs<List<Object?>>(data[key]) ?? const [];
      return PlanBook(
        password: readAs<String>(data['pass']),
        members: readEach(
            data['members'],
            (m) => PlanMember(
                id: m['id'] as String,
                name: readAs<String>(m['name']) ?? '',
                uid: readAs<String>(m['uid']),
                extra: [for (final x in readAs<List<Object?>>(m['extra']) ?? const []) if (x is num) x.toInt()],
                quiet: m['quiet'] == true,
                push: readAs<String>(m['push']))),
        slots: readEach(
            data['slots'],
            (s) => PlanSlot(
                id: s['id'] as String,
                weekday: (s['day'] as num).toInt(),
                time: s['time'] as String,
                place: readAs<String>(s['place']) ?? '',
                since: readAs<String>(s['since']) ?? '2000-01-01',
                only: readAs<String>(s['only']))),
        matches: readEach(
            data['matches'],
            (m) => PlanMatch(
                id: m['id'] as String,
                date: m['date'] as String,
                time: m['time'] as String,
                place: readAs<String>(m['place']) ?? '',
                round: _round(m['round']))),
        votes: _readMarks(data['votes']),
        came: _readMarks(data['came']),
        removed: {for (final key in list('removed')) '$key'},
        announced: {for (final id in list('announced')) '$id'},
        fromFelga: {for (final name in list('fromFelga')) '$name'},
        places: readEach(data['places'], (p) => PlanPlace(id: p['id'] as String, name: readAs<String>(p['name']) ?? '')),
        times: [for (final t in list('times')) '$t'],
        foods: readEach(
            data['foods'],
            (f) => PlanFood(
                id: f['id'] as String, match: readAs<String>(f['match']) ?? '', name: readAs<String>(f['name']) ?? '')),
        pollWeek: switch (data['pollWeek']) {
          [final value, final num at] => PlanMark('$value', at.toInt()),
          _ => null,
        },
        passwordBy: switch (data['passwordBy']) {
          [final value, final num at] => PlanMark('$value', at.toInt()),
          _ => null,
        },
        noTraining: {
          for (final MapEntry(key: week, value: mark) in (readAs<Map<String, Object?>>(data['noTraining']) ?? const {}).entries)
            if (mark case [final value, final num at]) week: PlanMark('$value', at.toInt()),
        },
        log: readEach(
            data['log'],
            (e) => FelgaLogEntry(
                  id: e['id'] as String,
                  at: DateTime.fromMillisecondsSinceEpoch((e['at'] as num).toInt()),
                  who: readAs<String>(e['who']) ?? '',
                  what: readAs<String>(e['what']) ?? '',
                  args: readAs<Map<String, Object?>>(e['args'])?.map((k, v) => MapEntry(k, '$v')),
                )),
      );
    } on Object {
      return PlanBook();
    }
  }

  /// Two phones changed the same Plan: [theirs] is what is online, [mine]
  /// what this phone made of [base]. What [mine] added, took out or changed
  /// (members, trainings, matches) is put on [theirs]; of two votes or
  /// confirmations of the same person the later one is kept; what either
  /// took out of the history stays out.
  static PlanBook merged(PlanBook base, PlanBook mine, PlanBook theirs) {
    final out = fromJson(theirs.toJson());
    void items<T>(List<T> Function(PlanBook b) of, String Function(T x) id, bool Function(T a, T b) same) {
      final b = {for (final x in of(base)) id(x): x};
      final m = {for (final x in of(mine)) id(x): x};
      final o = of(out);
      o.removeWhere((x) => b.containsKey(id(x)) && !m.containsKey(id(x))); // taken out here
      for (final x in of(mine)) {
        final i = o.indexWhere((y) => id(y) == id(x));
        if (!b.containsKey(id(x))) {
          if (i < 0) o.add(x); // added here
        } else if (!same(b[id(x)] as T, x) && i >= 0) {
          o[i] = x; // changed here
        }
      }
    }

    items<PlanMember>((b) => b.members, (x) => x.id,
        (a, b) =>
            a.name == b.name && a.uid == b.uid && a.extra.join(',') == b.extra.join(',') && a.quiet == b.quiet && a.push == b.push);
    items<PlanSlot>((b) => b.slots, (x) => x.id, (a, b) => a.weekday == b.weekday && a.time == b.time && a.place == b.place && a.only == b.only);
    items<String>((b) => b.times, (x) => x, (a, b) => true);
    out.times.sort();
    items<PlanPlace>((b) => b.places, (x) => x.id, (a, b) => a.name == b.name);
    items<PlanFood>((b) => b.foods, (x) => x.id, (a, b) => a.name == b.name);
    items<PlanMatch>((b) => b.matches, (x) => x.id, (a, b) => a.date == b.date && a.time == b.time && a.place == b.place && a.round == b.round);
    void marks(Map<String, Map<String, PlanMark>> Function(PlanBook b) of) {
      for (final MapEntry(key: term, value: byMember) in of(mine).entries) {
        final there = of(out)[term] ??= {};
        byMember.forEach((id, mark) {
          final now = there[id];
          if (now == null || mark.at > now.at) there[id] = mark;
        });
      }
    }

    marks((b) => b.votes);
    marks((b) => b.came);
    out.removed.addAll(mine.removed); // once out of the history, out on every phone
    out.announced.addAll(mine.announced); // told once, told on every phone
    out.fromFelga.addAll(mine.fromFelga); // brought in once, on every phone
    mine.noTraining.forEach((monday, mark) {
      final now = out.noTraining[monday];
      if (now == null || mark.at > now.at) out.noTraining[monday] = mark;
    });
    final week = mine.pollWeek;
    if (week != null && (out.pollWeek == null || week.at > out.pollWeek!.at)) out.pollWeek = week;
    final by = mine.passwordBy;
    if (by != null && (out.passwordBy == null || by.at > out.passwordBy!.at)) out.passwordBy = by;
    if (mine.password != base.password) out.password = mine.password;
    // The log: every line of both, each once, by the time it was made.
    final known = {for (final e in base.log) e.id, for (final e in out.log) e.id};
    out.log
      ..addAll([for (final e in mine.log) if (!known.contains(e.id)) e])
      ..sort((a, b) => a.at.compareTo(b.at));
    if (out.log.length > logKept) out.log.removeRange(0, out.log.length - logKept);
    out.oneEach();
    return out;
  }

  /// One person in it twice - brought in from the Felgalizacija on one phone
  /// (an id "felga:...") while they joined on another: the same account, or
  /// the same name where one of them came from the Felgalizacija and their
  /// accounts do not differ. The one they joined as is kept (their votes are
  /// under its id); the other's votes and confirmations go over to it where it
  /// has none, and the other goes. True when one went.
  bool oneEach() {
    var changed = false;
    String key(PlanMember m) => m.name.trim().toLowerCase();
    bool fromFelgalizacija(PlanMember m) => m.id.startsWith('felga:');
    bool same(PlanMember a, PlanMember b) =>
        (a.uid != null && a.uid == b.uid) ||
        ((fromFelgalizacija(a) || fromFelgalizacija(b)) &&
            key(a) == key(b) &&
            (a.uid == null || b.uid == null || a.uid == b.uid));
    for (var i = 0; i < members.length; i++) {
      for (var j = i + 1; j < members.length; j++) {
        final (a, b) = (members[i], members[j]);
        if (!same(a, b)) continue;
        final keep = fromFelgalizacija(a) && !fromFelgalizacija(b) ? b : a;
        final gone = identical(keep, a) ? b : a;
        keep.uid ??= gone.uid;
        for (final marks in [votes, came]) {
          for (final byMember in marks.values) {
            final mark = byMember.remove(gone.id);
            if (mark != null) byMember.putIfAbsent(keep.id, () => mark);
          }
        }
        members.remove(gone);
        changed = true;
        i = -1; // from the start again
        break;
      }
    }
    return changed;
  }
}

/// Where the box for a new match starts: a week after the latest match, on
/// the same day and at the same time (one on Friday 4.12. at 19:00 makes it
/// Friday 11.12. at 19:00) - with none yet, the next Friday at 19:00. Never a
/// time gone by: that match would go straight to the History, unseen.
({String date, String time}) nextMatch(PlanBook book, DateTime now) {
  var (day, time) = (DateTime(now.year, now.month, now.day), '19:00');
  if (book.matches.isEmpty) {
    while (day.weekday != DateTime.friday) {
      day = DateTime(day.year, day.month, day.day + 1);
    }
  } else {
    final latest =
        book.matches.reduce((a, b) => '${a.date} ${a.time}'.compareTo('${b.date} ${b.time}') >= 0 ? a : b);
    final parts = latest.date.split('-').map(int.parse).toList();
    (day, time) = (DateTime(parts[0], parts[1], parts[2] + 7), latest.time);
  }
  while (!(_readDate(planDate(day), time)?.isAfter(now) ?? true)) {
    day = DateTime(day.year, day.month, day.day + 7);
  }
  return (date: planDate(day), time: time);
}

/// A Plan, shared online the way a Felgalizacija is (its own password keys).
const SharedKind planKind = SharedKind(salt: 'dartle-plan', merge: _mergePlan, passwordOf: _planPassword);

String _mergePlan(String base, String mine, String theirs) =>
    PlanBook.merged(PlanBook.fromJson(base), PlanBook.fromJson(mine), PlanBook.fromJson(theirs)).toJson();

String? _planPassword(String book) => PlanBook.fromJson(book).password;

/// [terms] with the matches first, then the trainings - each in the order
/// they had.
List<PlanTerm> planMatchesFirst(List<PlanTerm> terms) => [
      for (final t in terms)
        if (t.match) t,
      for (final t in terms)
        if (!t.match) t,
    ];

/// In how many days [start] is, by the calendar (0: today, 1: tomorrow -
/// whatever the hour), counted on dates so a clock change does not matter.
int planDaysUntil(DateTime start, DateTime now) =>
    DateTime.utc(start.year, start.month, start.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;

/// [places] (by name) in the [order] this phone put them in (held long,
/// they can be moved; their ids): those in it keep that order among the
/// places they hold; a new one stays where its name puts it.
List<PlanPlace> planPlacesInOrder(List<PlanPlace> places, List<String> order) {
  final sorted = [...places]..sort((a, b) => nameOrder(a.name, b.name));
  int rank(PlanPlace p) => order.indexOf(p.id);
  final known = [
    for (final p in sorted)
      if (rank(p) >= 0) p,
  ]..sort((a, b) => rank(a) - rank(b));
  var i = 0;
  return [for (final p in sorted) rank(p) >= 0 ? known[i++] : p];
}

/// This phone ([me]) had a name in the Plan [before] and has none in [now]:
/// it was thrown out (on another phone), so the Plan leaves this one. A phone
/// that never had a name in it is not.
bool planTakenOut(String before, String now, String me) =>
    PlanBook.fromJson(before).memberOf(me) != null && PlanBook.fromJson(now).memberOf(me) == null;

/// A match's round as stored: a whole number from 1 to 99, else none.
int? _round(Object? value) {
  final n = value is num ? value.toInt() : null;
  return n != null && n >= 1 && n <= 99 ? n : null;
}
