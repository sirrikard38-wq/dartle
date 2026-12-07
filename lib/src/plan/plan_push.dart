import 'plan_book.dart';

/// What the push job (`tool/push.dart`) tells a phone: [title] and [body], and
/// [tag] (a second one of the same tag takes the first one's place on it).
/// [at] is what it is about, for a tap to open: a match or training of This
/// week (its [PlanTerm.key]), "poll" (When training?) or '' (the Plan).
class PlanNotice {
  const PlanNotice({required this.token, required this.title, required this.body, required this.tag, this.at = ''});

  final String token;
  final String title;
  final String body;
  final String tag;
  final String at;
}

/// What a tap on a notice opens: the app, the Plan at [address] (its place
/// online) and in it [at] ([PlanNotice.at]).
String planNoticeLink(String app, String address, String at) =>
    '$app?open=plan&p=$address${at.isEmpty ? '' : '&at=${Uri.encodeQueryComponent(at)}'}';

/// The time on the team's clock (Croatia) at [utc]: one hour ahead of UTC,
/// two in summer time (from the last Sunday of March to the last Sunday of
/// October, changing at 01:00 UTC). Given as a plain local [DateTime].
DateTime zagrebTime(DateTime utc) {
  final u = utc.toUtc();
  DateTime lastSunday(int month) {
    var day = DateTime.utc(u.year, month + 1, 1).subtract(const Duration(days: 1));
    while (day.weekday != DateTime.sunday) {
      day = day.subtract(const Duration(days: 1));
    }
    return DateTime.utc(day.year, day.month, day.day, 1);
  }

  final summer = !u.isBefore(lastSunday(3)) && u.isBefore(lastSunday(10));
  final t = u.add(Duration(hours: summer ? 2 : 1));
  return DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);
}

/// The daily reminder is sent from 12:00 (once a day: the job keeps which
/// day it was sent), never after 21:00 - a job that ran late does not wake
/// anyone.
bool remindNow(DateTime local) => local.hour >= 12 && local.hour < 21;

/// New trainings are told between 08:00 and 22:00 only.
bool announceNow(DateTime local) => local.hour >= 8 && local.hour < 22;

/// The reminder at noon ([PlanBook.toRemind]) for each member of [book] whose
/// phone can be told: what they have not answered yet.
List<PlanNotice> planReminders(PlanBook book, String planName, DateTime now) => [
      for (final member in book.toRemind(now))
        if (member.push case final token?)
          () {
            final owed = book.unanswered(member.id, now);
            final matches = owed.matches.length;
            final what = [
              if (owed.training) 'trening',
              if (matches == 1) 'utakmicu' else if (matches > 1) 'utakmice',
            ].join(' i ');
            return PlanNotice(
              token: token,
              title: 'Plan · $planName',
              body: 'Hej ${member.name}, čeka se tvoj glas za $what. 🎯',
              tag: 'remind',
              // A tap opens the first thing owed, as on the screen: a match
              // (This week is above When training?), else the poll.
              at: owed.matches.isNotEmpty ? owed.matches.first.key : 'poll',
            );
          }(),
    ];

const List<String> _days = ['ponedjeljak', 'utorak', 'srijeda', 'četvrtak', 'petak', 'subota', 'nedjelja'];

/// The trainings agreed and not told yet ([PlanBook.toAnnounce]), each told
/// to every member whose phone can be; [terms] are to be marked as told
/// ([PlanBook.markAnnounced]) once sent.
({List<PlanNotice> notices, List<PlanTerm> terms}) planAnnouncements(PlanBook book, String planName, DateTime now) {
  final terms = book.toAnnounce(now);
  final notices = <PlanNotice>[];
  for (final term in terms) {
    final slot = book.slotOf(term);
    final day = term.start;
    final when = '${_days[day.weekday - 1]} ${day.day}.${day.month}. u ${slot?.time ?? ''}';
    final place = (slot?.place ?? '').trim();
    for (final member in book.listeners) {
      if (member.push case final token?) {
        notices.add(PlanNotice(
          token: token,
          title: 'Plan · $planName',
          body: 'Trening je dogovoren: $when${place.isEmpty ? '' : ' · $place'}',
          tag: 'training-${slot?.id ?? term.key}',
          at: term.key,
        ));
      }
    }
  }
  return (notices: notices, terms: terms);
}

/// The weeks (this one and the next) whose training was called off and
/// nobody told yet ([PlanBook.toCancel]): only that, to everyone whose phone
/// can be told. [told] goes in [PlanBook.announced] once sent.
({List<PlanNotice> notices, List<String> told}) planCancellations(PlanBook book, String planName, DateTime now) {
  final weeks = book.toCancel(now);
  final thisWeek = planMonday(now);
  return (
    notices: [
      for (final week in weeks)
        for (final member in book.listeners)
          if (member.push case final token?)
            PlanNotice(
              token: token,
              title: 'Plan · $planName',
              body: '${week == thisWeek ? 'Ovaj' : 'Idući'} tjedan nema treninga - otkazan je. 🛋️',
              tag: 'off-${planDate(week)}',
            ),
    ],
    told: [for (final week in weeks) PlanBook.cancelledId(week)],
  );
}

/// On a Thursday, the matches of the next 7 days with fewer than 4 yes
/// ([PlanBook.toShortHanded]): a joke to everyone who has not said yes,
/// a tap opening the match. [told] goes in [PlanBook.announced] once sent.
({List<PlanNotice> notices, List<String> told}) planShortHanded(PlanBook book, String planName, DateTime now) {
  final matches = book.toShortHanded(now);
  final notices = <PlanNotice>[];
  for (final term in matches) {
    final day = term.start;
    final yes = book.yesFor(term.key);
    final missing = 4 - yes;
    for (final member in book.listeners) {
      if (member.push case final token? when book.voteOf(term.key, member.id) != PlanVote.yes) {
        notices.add(PlanNotice(
          token: token,
          title: 'Plan · $planName',
          body: 'Upomoć! Za utakmicu u ${_on[day.weekday - 1]} ${day.day}.${day.month}. '
              '${yes == 0 ? 'nema nikoga' : 'ima nas samo $yes'} - fali ${missing == 1 ? 'jedan igrač' : '$missing igrača'}. '
              'Strelice se neće same bacati! 🎯',
          tag: 'short-${term.key}',
          at: term.key,
        ));
      }
    }
  }
  return (notices: notices, told: [for (final term in matches) PlanBook.shortId(term)]);
}

/// "u ponedjeljak", "u srijedu"...
const List<String> _on = ['ponedjeljak', 'utorak', 'srijedu', 'četvrtak', 'petak', 'subotu', 'nedjelju'];

/// The club's password changed ([PlanBook.passwordBy]) and nobody told yet:
/// everyone else whose phone can be told hears who changed it - never the
/// password itself (it would show on a locked screen). Older than a day:
/// only marked, nobody woken. [told] goes in [PlanBook.announced] once sent.
({List<PlanNotice> notices, List<String> told}) planPasswordChanges(PlanBook book, String planName, DateTime now) {
  final by = book.passwordBy;
  if (by == null) return (notices: const [], told: const []);
  final id = 'pw:${by.at}';
  if (book.announced.contains(id)) return (notices: const [], told: const []);
  final when = zagrebTime(DateTime.fromMillisecondsSinceEpoch(by.at, isUtc: true));
  if (now.difference(when) > const Duration(days: 1)) return (notices: const [], told: [id]);
  final who = book.members.where((m) => m.id == by.value).firstOrNull?.name ?? 'Netko';
  return (
    notices: [
      for (final member in book.listeners)
        if (member.id != by.value)
          if (member.push case final token?)
            PlanNotice(
              token: token,
              title: 'Plan · $planName',
              body: '$who: šifra kluba je promijenjena. Nova je u izborniku, pod + kod imena kluba. 🔑',
              tag: id,
            ),
    ],
    told: [id],
  );
}

/// "I'm late" pressed and nobody told yet ([PlanBook.toTellLate]): everyone
/// else coming to that training whose phone can be told hears it, a tap
/// opening the training. Pressed more than 3 hours ago (a job that ran very
/// late): only marked, nobody woken. [told] goes in [PlanBook.announced].
({List<PlanNotice> notices, List<String> told}) planLate(PlanBook book, String planName, DateTime now) {
  final notices = <PlanNotice>[];
  final told = <String>[];
  for (final (:term, :member, :at) in book.toTellLate(now)) {
    told.add(PlanBook.lateId(term.key, member.id, at));
    final when = zagrebTime(DateTime.fromMillisecondsSinceEpoch(at, isUtc: true));
    if (now.difference(when) > const Duration(hours: 3)) continue;
    final day = term.start;
    final time = '${day.hour.toString().padLeft(2, '0')}:${day.minute.toString().padLeft(2, '0')}';
    final today = planDate(day) == planDate(now);
    for (final other in book.listeners) {
      if (other.id == member.id || !book.comesTo(term, other.id)) continue;
      if (other.push case final token?) {
        notices.add(PlanNotice(
          token: token,
          title: 'Plan · $planName',
          body: '${member.name} kasni na trening ${today ? 'danas' : 'u ${_on[day.weekday - 1]}'} u $time. ⏰',
          tag: PlanBook.lateId(term.key, member.id, at),
          at: term.key,
        ));
      }
    }
  }
  return (notices: notices, told: told);
}
