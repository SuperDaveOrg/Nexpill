import 'package:nexpill/domain/dates.dart';
import 'package:nexpill/domain/dose_history.dart';
import 'package:nexpill/models/dose_event.dart';
import 'package:nexpill/models/medication.dart';

/// When a medication is next due, measured against a moment in time.
///
/// Pure, no I/O. Everything the app says about timing — the status on a card,
/// the reminders, the printed summary — comes from here, so the UI never
/// works out timing rules on its own.
class ScheduleResult {
  const ScheduleResult({
    required this.lastGivenAt,
    required this.nextEligibleAt,
    required this.eligibleNow,
    required this.tooEarlyByMinutes,
    required this.overdueByMinutes,
    required this.reminderAt,
    this.finished = false,
    this.movedFrom,
  });

  /// The most recent dose that still counts, or null if none.
  final DateTime? lastGivenAt;

  /// When the next dose may be given. For a fixed-time schedule, the most
  /// recent slot that has come round.
  final DateTime nextEligibleAt;

  /// True from [nextEligibleAt] onwards, including that exact instant.
  final bool eligibleNow;

  /// Minutes left until [nextEligibleAt], rounded up; null once eligible.
  final int? tooEarlyByMinutes;

  /// Minutes since [nextEligibleAt], rounded down; null before then, at that
  /// exact instant, and always for as-needed medications, which are never
  /// overdue.
  final int? overdueByMinutes;

  /// When the first reminder for [nextEligibleAt] is due — the early heads-up,
  /// or the due time itself without one — or null when reminders are off.
  final DateTime? reminderAt;

  /// A course that has ended, a taper whose last step has (by date, or with
  /// its last dose given), or a single dose
  /// that's been given or skipped: nothing more is due, so nothing is overdue and there's no reminder. [nextEligibleAt]
  /// is when it finished. See [finishesAt].
  final bool finished;

  /// For set times kept a minimum gap apart: the set time [nextEligibleAt]
  /// was moved later from, because the last dose was given too late to
  /// keep the gap before it. Null when nothing moved, always so without a
  /// minimum gap.
  final DateTime? movedFrom;

  /// When the next dose is due by its schedule: [nextEligibleAt], or the
  /// set time it was moved from. It's the dose a skip or a reminder stands
  /// for, so it's what they record.
  DateTime get scheduledAt => movedFrom ?? nextEligibleAt;
}

/// Works out [medication]'s timing as of [now] from its dose history.
///
/// [doseEvents] may hold any medication's doses; only this one's count.
ScheduleResult calculateSchedule(
  Medication medication,
  Iterable<DoseEvent> doseEvents,
  DateTime now,
) {
  final latest = latestDose(medication.id, doseEvents);
  final end = finishesAt(medication, doseEvents);
  // A single dose is done as soon as it's logged, even one skipped ahead of
  // its time.
  final onceDone = medication.schedule is OnceSchedule &&
      latestEntry(medication.id, doseEvents) != null;
  if (end != null && (onceDone || !now.isBefore(end))) {
    return ScheduleResult(
      lastGivenAt: latest?.givenAt,
      nextEligibleAt: end,
      eligibleNow: true,
      tooEarlyByMinutes: null,
      overdueByMinutes: null,
      reminderAt: null,
      finished: true,
    );
  }
  final scheduled = _dueAfterSkips(medication, doseEvents, latest, now);
  final due = _keepingGap(medication.schedule, latest, scheduled);
  final sinceDue = now.difference(due);
  final eligibleNow = !sinceDue.isNegative;

  return ScheduleResult(
    lastGivenAt: latest?.givenAt,
    nextEligibleAt: due,
    eligibleNow: eligibleNow,
    tooEarlyByMinutes: eligibleNow ? null : ceilMinutes(-sinceDue),
    overdueByMinutes: medication.schedule is PrnSchedule || sinceDue <= Duration.zero
        ? null
        : floorMinutes(sinceDue),
    reminderAt: _reminderAt(due, medication.reminders),
    movedFrom: due.isAtSameMomentAs(scheduled) ? null : scheduled,
  );
}

/// [scheduled], or for set times with a minimum gap, later if that's what
/// keeps the gap after [latest], the last dose given. A skip has no gap to
/// keep: nothing was taken.
DateTime _keepingGap(
    MedicationSchedule schedule, DoseEvent? latest, DateTime scheduled) {
  if (schedule case FixedTimesSchedule(:final minimumGapMinutes?)
      when latest != null) {
    final earliest = latest.givenAt.add(Duration(minutes: minimumGapMinutes));
    // On the phone's clock, like the set times it stands in for.
    if (earliest.isAfter(scheduled)) return earliest.toLocal();
  }
  return scheduled;
}

/// When [medication] finishes by itself: at the end of its course's last
/// day, at the dose that completes its course or its taper by doses, when a
/// taper by dates' last step ends, or at a single dose's first entry, given or skipped — whichever
/// comes first. Null if none of those applies, or the
/// doses that would complete the course haven't all been given.
///
/// [doseEvents] may hold any medication's doses; only this one's count.
DateTime? finishesAt(Medication medication, Iterable<DoseEvent> doseEvents) {
  final ends = [
    if (medication.schedule case TaperSchedule(:final rules)) ?taperEndsAt(rules),
    if (medication.schedule case final DoseTaperSchedule taper)
      if (taper.totalDoses case final total?)
        ?_doseGivenAt(medication.id, doseEvents, taper.dosesBefore + total),
    if (medication.schedule is OnceSchedule) ?_firstEntryAt(medication.id, doseEvents),
    if (medication.course case final course?) ?_courseEndsAt(course, medication.id, doseEvents),
  ];
  return ends.isEmpty ? null : ends.reduce((a, b) => a.isBefore(b) ? a : b);
}

DateTime? _firstEntryAt(String medicationId, Iterable<DoseEvent> doseEvents) {
  final times = [for (final e in effectiveEntries(medicationId, doseEvents)) e.givenAt];
  return times.isEmpty ? null : times.reduce((a, b) => a.isBefore(b) ? a : b);
}

DateTime? _courseEndsAt(
    CourseEnd course, String medicationId, Iterable<DoseEvent> doseEvents) {
  switch (course) {
    case EndsAfterDay(:final lastDay):
      return DateTime(lastDay.year, lastDay.month, lastDay.day + 1);
    case EndsAfterDoses(:final doses):
      return _doseGivenAt(medicationId, doseEvents, doses);
  }
}

/// When the [number]th dose of [medicationId] that counts was given, in
/// order of time, the first being 1; null if there haven't been that many.
DateTime? _doseGivenAt(
    String medicationId, Iterable<DoseEvent> doseEvents, int number) {
  final given = effectiveDoses(medicationId, doseEvents)
    ..sort((a, b) {
      final byTime = a.givenAt.compareTo(b.givenAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
  return number >= 1 && given.length >= number ? given[number - 1].givenAt : null;
}

/// When [medication] is next due, counting a skipped dose as if it had been
/// given on time — but only a skip of a dose the last one given hasn't
/// already covered. So a dose given after all, even before the time of a
/// skip logged ahead, is what the next one counts from. As-needed doses are
/// never due, so there's nothing to skip.
DateTime _dueAfterSkips(Medication medication, Iterable<DoseEvent> doseEvents,
    DoseEvent? latest, DateTime now) {
  final schedule = medication.schedule;
  final fromGiven = _nextEligibleAt(medication, doseEvents, latest, now);
  if (schedule is PrnSchedule) return fromGiven;
  final skip = latestSkip(medication.id, doseEvents);
  if (skip == null) return fromGiven;
  if (latest != null && skip.givenAt.isBefore(fromGiven)) return fromGiven;
  return _nextEligibleAt(medication, doseEvents, skip, now);
}

DateTime _nextEligibleAt(Medication medication, Iterable<DoseEvent> doseEvents,
    DoseEvent? latest, DateTime now) {
  final schedule = medication.schedule;
  return switch (schedule) {
    // With nothing given yet, a dose can be given straight away.
    IntervalSchedule(:final intervalMinutes) =>
      latest?.givenAt.add(Duration(minutes: intervalMinutes)) ?? now,
    PrnSchedule(:final minimumIntervalMinutes) =>
      latest?.givenAt.add(Duration(minutes: minimumIntervalMinutes)) ?? now,
    FixedTimesSchedule(:final times) => _fixedDue(times, latest, now),
    TaperSchedule(:final rules) => _taperDue(rules, latest, now),
    // Like an interval, with the interval of the step the next dose is in.
    // The last dose may be from before the taper; with none at all, a dose
    // can be given straight away.
    DoseTaperSchedule() => latest?.givenAt.add(Duration(
            minutes: doseTaperPosition(schedule, medication.id, doseEvents)
                .step
                ?.intervalMinutes ??
                0)) ??
        now,
    OnceSchedule(:final at) => at,
  };
}

/// The slot the medication is due at.
///
/// Each dose counts for the slot it was logged for ([DoseEvent.countsFor]):
/// the one its reminder was about, or the one chosen when it was logged
/// between two. A dose that doesn't say counts for the slot nearest to when
/// it was given, so with slots at 08:00, 12:00 and 20:00 a dose at 07:50 or
/// 08:20 is the 08:00 dose. The medication is then due at the slot after that one — unless a later
/// slot has already come round without a dose, in which case it's due (and
/// overdue) from that slot. A missed slot is never made up: once the next
/// dose is given, the one before is simply gone.
///
/// Only the latest dose matters, as for intervals. With nothing given yet,
/// the most recent slot is due.
DateTime _fixedDue(List<ClockTime> times, DoseEvent? latest, DateTime now) {
  if (times.isEmpty) return now;
  final current = _latestSlot(times, now);
  if (latest == null) return current;

  // The first slot after the one it counts for, rather than a slot matched
  // exactly: the times may have been edited since it was logged, or the
  // phone's time zone changed.
  final next = _slotAfter(
      times, latest.countsFor ?? _nearestSlot(times, latest.givenAt));

  return next.isAfter(current) ? next : current;
}

/// The slot nearest to [given]: the last one at or before it, or the one
/// after if that's nearer. Exactly halfway counts for the later slot.
DateTime _nearestSlot(List<ClockTime> times, DateTime given) {
  final slots = _slotsAround(times, given);
  final i = slots.lastIndexWhere((slot) => !slot.isAfter(given));
  return slots[i + 1].difference(given) <= given.difference(slots[i])
      ? slots[i + 1]
      : slots[i];
}

/// The set time [dose] of [medication] was logged for, if that's worth
/// saying in its history: when it isn't simply the nearest to when the dose
/// was given. Null otherwise, and for any schedule but set times.
DateTime? statedSetTime(Medication medication, DoseEvent dose) {
  final schedule = medication.schedule;
  final countsFor = dose.countsFor;
  if (schedule is! FixedTimesSchedule ||
      schedule.times.isEmpty ||
      countsFor == null ||
      dose.skipped) {
    return null;
  }
  return _nearestSlot(schedule.times, dose.givenAt).isAtSameMomentAs(countsFor)
      ? null
      : countsFor;
}

/// The first slot after [at].
DateTime _slotAfter(List<ClockTime> times, DateTime at) =>
    _slotsAround(times, at).firstWhere((slot) => slot.isAfter(at));

/// The two set times a dose of [medication] given at [at] could be for, when
/// only whoever is logging it can say: the one that's due, [late], and the
/// one after it, [early]. That's a dose given while a time is still due but
/// at least halfway to the next, so 08:00's at 11:48 when the next is 15:00.
/// It might be the morning's dose, hours late, or the afternoon's, taken
/// early, and guessing wrong either drops a reminder or repeats one.
///
/// Null when there's no doubt: nearer the time that's due, it's that one;
/// with nothing due, it's early, and logging it already asked. Null too for
/// any schedule but set times, and once the medication has finished.
///
/// [doseEvents] is the history the dose would join; for a correction, the
/// history without the entry being corrected (see [withoutEntry]). Leave
/// skips out, as when judging whether a dose is early: a dose given after
/// all for a time that was skipped is still that time's.
({DateTime late, DateTime early})? setTimesInDoubt(
    Medication medication, Iterable<DoseEvent> doseEvents, DateTime at) {
  final schedule = medication.schedule;
  if (schedule is! FixedTimesSchedule || schedule.times.isEmpty) return null;
  final s = calculateSchedule(medication, doseEvents, at);
  if (s.finished || !s.eligibleNow) return null;
  // Halfway from when it's due, moved or not, but either way the dose is
  // for the set time.
  final due = s.nextEligibleAt;
  final next = _slotAfter(schedule.times, s.scheduledAt);
  if (next.difference(at) > at.difference(due)) return null;
  return (late: s.scheduledAt, early: next);
}

/// The set time a dose of [medication] given at [at] counts for, when
/// that time was moved later to keep a minimum gap and the dose is given
/// once it's due: the time it was moved from. Without it, a dose given at
/// the moved time could count for the nearer time after it. Null
/// otherwise, as the dose's time then says which it was.
DateTime? movedSetTime(
    Medication medication, Iterable<DoseEvent> doseEvents, DateTime at) {
  final s = calculateSchedule(medication, doseEvents, at);
  return !s.finished && s.eligibleNow ? s.movedFrom : null;
}

/// The set time a dose of [medication] counts for when it's marked given at
/// [now] from a reminder about the dose due at [remindedFor]: that one, or
/// if a later time has come round since, the one due now, as a missed time
/// is never made up. Null for any schedule but set times.
DateTime? reminderDoseCountsFor(Medication medication,
    Iterable<DoseEvent> doseEvents, DateTime remindedFor, DateTime now) {
  final schedule = medication.schedule;
  if (schedule is! FixedTimesSchedule) return null;
  // A reminder for a set time moved later to keep a gap is about the set
  // time it was moved from: the last one at or before it.
  final about =
      schedule.minimumGapMinutes != null && schedule.times.isNotEmpty
          ? _latestSlot(schedule.times, remindedFor)
          : remindedFor;
  final s = calculateSchedule(medication, doseEvents, now);
  final dueNow = !s.finished && s.eligibleNow ? s.scheduledAt : null;
  return dueNow != null && dueNow.isAfter(about) ? dueNow : about;
}

/// The most recent slot at or before [now], looking back into yesterday
/// before the first slot of the day.
DateTime _latestSlot(List<ClockTime> times, DateTime now) {
  final local = now.toLocal();
  final slots = _slotsAround(times, local);
  return slots.lastWhere((slot) => !slot.isAfter(local));
}

/// Every slot from the day before [at] to two days after, in order: always
/// at least one slot before [at] and two after it.
List<DateTime> _slotsAround(List<ClockTime> times, DateTime at) {
  final day = at.toLocal();
  final daily = times.toSet().toList()..sort();
  return [
    for (var d = -1; d <= 2; d++)
      for (final time in daily)
        time.on(DateTime(day.year, day.month, day.day + d)),
  ];
}

/// When a taper is next due.
///
/// After a dose, it's that dose plus the interval of the step the next one
/// falls in, which doesn't depend on [now]: start with the step the dose was
/// given in, and if its interval carries the next dose to or past that
/// step's end, the following step sets it instead, and so on. So from a
/// daily step into a 36-hour one, a 10:00 dose on the daily step's last day
/// is followed by one 36 hours on, and that is the answer before the new
/// step starts as well as after.
///
/// A step never makes a dose due before the step's own first day: going
/// into a shorter interval, or with a dose from before the taper began, the
/// dose is due as that day begins if the interval alone would say sooner.
DateTime _taperDue(List<TaperRule> rules, DoseEvent? latest, DateTime now) {
  if (rules.isEmpty) return now;

  // Nothing given yet: due on the rhythm of the step in force, counted from
  // its start.
  if (latest == null) {
    final rule = activeTaperRule(rules, now)!;
    return _latestBeat(_ruleBoundary(rule.startDate),
        Duration(minutes: rule.intervalMinutes), now);
  }

  final given = latest.givenAt;
  final ordered = orderedTaperRules(rules);
  for (var i = ordered.indexOf(activeTaperRule(rules, given)!);; i++) {
    final step = ordered[i];
    final start = _ruleBoundary(step.startDate);
    final counted = given.add(Duration(minutes: step.intervalMinutes));
    final due = counted.isBefore(start) ? start : counted;
    final end = step.endDate;
    if (end == null ||
        due.isBefore(_ruleBoundary(end)) ||
        i == ordered.length - 1) {
      return due;
    }
  }
}

/// Where a taper by doses has got to: the step the next dose belongs to,
/// which sets how long after the last dose it's due.
class DoseTaperPosition {
  const DoseTaperPosition(this.index, this.step, this.left);

  /// The step the next dose is in, counting from 0; null with [step] once
  /// every dose of the taper has been given, or if it has no steps.
  final int? index;
  final DoseTaperStep? step;

  /// Doses of that step still to give, the next one included; null for an
  /// open-ended step.
  final int? left;
}

/// Where [taper] has got to, from the doses of [medicationId] that count.
///
/// The interval before a dose is that of the step the dose is in. So in
/// "every 24 hours for 5 doses, then every 36 hours" the sixth dose is the
/// new step's first and is due 36 hours after the fifth.
DoseTaperPosition doseTaperPosition(DoseTaperSchedule taper,
    String medicationId, Iterable<DoseEvent> doseEvents) {
  var given =
      effectiveDoses(medicationId, doseEvents).length - taper.dosesBefore;
  if (given < 0) given = 0;
  for (final (i, step) in taper.steps.indexed) {
    final doses = step.doses;
    if (doses == null) return DoseTaperPosition(i, step, null);
    if (given < doses) return DoseTaperPosition(i, step, doses - given);
    given -= doses;
  }
  return const DoseTaperPosition(null, null, null);
}

/// A taper's steps in the order they run: by start date, and of two steps
/// starting the same day, the one listed first.
List<TaperRule> orderedTaperRules(List<TaperRule> rules) {
  final sorted = rules.indexed.toList()
    ..sort((a, b) {
      final byStart = a.$2.startDate.compareTo(b.$2.startDate);
      return byStart != 0 ? byStart : a.$1 - b.$1;
    });
  return [for (final (_, rule) in sorted) rule];
}

/// When the taper's last step ends, after which no more doses are due; null
/// if a step is open-ended, or there are no steps.
DateTime? taperEndsAt(List<TaperRule> rules) {
  if (rules.isEmpty || rules.any((r) => r.endDate == null)) return null;
  return _ruleBoundary(
      rules.map((r) => r.endDate!).reduce((a, b) => a.isAfter(b) ? a : b));
}

/// Whether the taper's last step has ended by [now].
bool taperFinished(List<TaperRule> rules, DateTime now) {
  final end = taperEndsAt(rules);
  return end != null && !now.isBefore(end);
}

/// The step in force at [now]; before the first step, the first; after the
/// last has ended or in a gap between steps, the one that starts last. (Once
/// the last step has ended the taper is [taperFinished] and nothing is due.)
TaperRule? activeTaperRule(List<TaperRule> rules, DateTime now) {
  if (rules.isEmpty) return null;
  final ordered = orderedTaperRules(rules);

  for (final rule in ordered) {
    final end = rule.endDate;
    if (!now.isBefore(_ruleBoundary(rule.startDate)) &&
        (end == null || now.isBefore(_ruleBoundary(end)))) {
      return rule;
    }
  }
  if (now.isBefore(_ruleBoundary(ordered.first.startDate))) {
    return ordered.first;
  }
  return ordered.last;
}

/// The instant a taper step's calendar day begins: local midnight, so a step
/// "from 5 June" starts when 5 June does on the phone's clock.
DateTime _ruleBoundary(DateTime day) => dateOnly(day);

/// The last multiple of [interval] after [anchor] that is at or before [now];
/// [anchor] itself if [now] hasn't reached it.
DateTime _latestBeat(DateTime anchor, Duration interval, DateTime now) {
  if (!now.isAfter(anchor)) return anchor;
  final beats = now.difference(anchor).inMicroseconds ~/ interval.inMicroseconds;
  return anchor.add(interval * beats);
}

DateTime? _reminderAt(DateTime due, ReminderSettings settings) {
  if (!settings.enabled) return null;
  return due.subtract(Duration(minutes: settings.earlyMinutes));
}
