import 'package:flutter_test/flutter_test.dart';
import 'package:nexpill/domain/dates.dart';
import 'package:nexpill/domain/dose_history.dart';
import 'package:nexpill/domain/inventory.dart';
import 'package:nexpill/domain/scheduling.dart';
import 'package:nexpill/domain/status.dart';
import 'package:nexpill/models/dose_event.dart';
import 'package:nexpill/models/medication.dart';

/// Ported from the PWA's scheduling.test.ts. engine_golden_test.dart covers
/// the same ground exhaustively; these say what the rules are.

Medication med(
  MedicationSchedule schedule, {
  String id = 'med-1',
  ReminderSettings? reminders,
  CourseEnd? course,
}) =>
    Medication(
      id: id,
      patientId: 'patient-1',
      name: 'Test med',
      defaultDoseText: '1 tablet',
      schedule: schedule,
      reminders: reminders ?? ReminderSettings.defaultsFor(schedule),
      course: course,
    );

DoseEvent dose(String at,
        {String id = 'dose-1', String medicationId = 'med-1', String? corrects}) =>
    DoseEvent(
      id: id,
      medicationId: medicationId,
      givenAt: DateTime.parse(at),
      supersedesId: corrects,
    );

DateTime utc(String s) => DateTime.parse(s);

void main() {
  final now = utc('2026-03-28T10:00:00.000Z');

  group('interval', () {
    test('with no doses is eligible straight away', () {
      final r = calculateSchedule(
        med(const IntervalSchedule(8 * 60),
            reminders: const ReminderSettings(enabled: true, earlyMinutes: 10)),
        [],
        now,
      );
      expect(r.lastGivenAt, isNull);
      expect(r.eligibleNow, isTrue);
      expect(r.nextEligibleAt, now);
      expect(r.tooEarlyByMinutes, isNull);
      expect(r.overdueByMinutes, isNull);
      expect(r.reminderAt, utc('2026-03-28T09:50:00.000Z'));
    });

    test('counts the too-early window from the latest dose', () {
      final r = calculateSchedule(
          med(const IntervalSchedule(6 * 60)), [dose('2026-03-28T07:00:00Z')], now);
      expect(r.lastGivenAt, utc('2026-03-28T07:00:00Z'));
      expect(r.eligibleNow, isFalse);
      expect(r.nextEligibleAt, utc('2026-03-28T13:00:00Z'));
      expect(r.tooEarlyByMinutes, 180);
      expect(r.overdueByMinutes, isNull);
    });

    test('is overdue after the expected time', () {
      final r = calculateSchedule(
          med(const IntervalSchedule(120)), [dose('2026-03-28T06:00:00Z')], now);
      expect(r.nextEligibleAt, utc('2026-03-28T08:00:00Z'));
      expect(r.eligibleNow, isTrue);
      expect(r.overdueByMinutes, 120);
      expect(r.tooEarlyByMinutes, isNull);
    });

    test('handles odd intervals like 4 hours 45 minutes', () {
      final r = calculateSchedule(med(const IntervalSchedule(4 * 60 + 45)),
          [dose('2026-03-28T05:20:00Z')], now);
      expect(r.nextEligibleAt, utc('2026-03-28T10:05:00Z'));
      expect(r.eligibleNow, isFalse);
      expect(r.tooEarlyByMinutes, 5);
    });

    test('is eligible, not yet overdue, at exactly the due instant', () {
      final r = calculateSchedule(
          med(const IntervalSchedule(120)), [dose('2026-03-28T08:00:00Z')], now);
      expect(r.nextEligibleAt, now);
      expect(r.eligibleNow, isTrue);
      expect(r.tooEarlyByMinutes, isNull);
      expect(r.overdueByMinutes, isNull);
    });

    test('ignores doses a correction replaced', () {
      final r = calculateSchedule(med(const IntervalSchedule(120)), [
        dose('2026-03-28T09:50:00Z', id: 'original'),
        dose('2026-03-28T09:20:00Z', id: 'fix', corrects: 'original'),
      ], now);
      expect(r.lastGivenAt, utc('2026-03-28T09:20:00Z'));
      expect(r.nextEligibleAt, utc('2026-03-28T11:20:00Z'));
      expect(r.tooEarlyByMinutes, 80);
    });

    test('ignores other medications\' doses', () {
      final r = calculateSchedule(med(const IntervalSchedule(120)),
          [dose('2026-03-28T09:00:00Z', medicationId: 'other')], now);
      expect(r.lastGivenAt, isNull);
    });
  });

  group('as needed (PRN)', () {
    test('is available once the lockout has passed, and never overdue', () {
      final r = calculateSchedule(
          med(const PrnSchedule(4 * 60)), [dose('2026-03-28T04:45:00Z')], now);
      expect(r.nextEligibleAt, utc('2026-03-28T08:45:00Z'));
      expect(r.eligibleNow, isTrue);
      expect(r.tooEarlyByMinutes, isNull);
      expect(r.overdueByMinutes, isNull);
    });

    test('with no doses is available now', () {
      final r = calculateSchedule(med(const PrnSchedule(120)), [], now);
      expect(r.eligibleNow, isTrue);
      expect(r.nextEligibleAt, now);
    });

    test('stays not-overdue long after the lockout', () {
      final r = calculateSchedule(
          med(const PrnSchedule(60)), [dose('2026-03-27T00:00:00Z')], now);
      expect(r.nextEligibleAt, utc('2026-03-27T01:00:00Z'));
      expect(r.overdueByMinutes, isNull);
    });
  });

  group('fixed times', () {
    const times = FixedTimesSchedule(
        [ClockTime(8, 0), ClockTime(12, 0), ClockTime(20, 0)]);

    DoseEvent givenAt(DateTime local) => DoseEvent(
        id: 'dose-1', medicationId: 'med-1', givenAt: local.toUtc());
    DateTime due(List<DoseEvent> doses, DateTime now) =>
        calculateSchedule(med(times), doses, now).nextEligibleAt;

    test('before the first slot, uses yesterday\'s last', () {
      final r = calculateSchedule(med(times), [], DateTime(2026, 3, 28, 5));
      expect(r.nextEligibleAt, DateTime(2026, 3, 27, 20));
    });

    test('between slots, uses the one just past', () {
      final r = calculateSchedule(med(times), [], DateTime(2026, 3, 28, 13, 15));
      expect(r.nextEligibleAt, DateTime(2026, 3, 28, 12));
    });

    test('after the last slot, uses today\'s last', () {
      final r = calculateSchedule(med(times), [], DateTime(2026, 3, 28, 23));
      expect(r.nextEligibleAt, DateTime(2026, 3, 28, 20));
    });

    test('a dose shortly after its slot moves on to the next slot', () {
      final r = calculateSchedule(med(times),
          [givenAt(DateTime(2026, 3, 28, 8, 5))], DateTime(2026, 3, 28, 8, 10));
      expect(r.nextEligibleAt, DateTime(2026, 3, 28, 12));
      expect(r.eligibleNow, isFalse);
      expect(r.overdueByMinutes, isNull);
    });

    test('a dose shortly before its slot counts for that slot', () {
      expect(due([givenAt(DateTime(2026, 3, 28, 7, 50))], DateTime(2026, 3, 28, 7, 55)),
          DateTime(2026, 3, 28, 12));
    });

    test('each dose counts for the nearest slot; halfway goes to the later', () {
      // Halfway between 08:00 and 12:00 is 10:00.
      expect(due([givenAt(DateTime(2026, 3, 28, 9, 59))], DateTime(2026, 3, 28, 10, 30)),
          DateTime(2026, 3, 28, 12));
      expect(due([givenAt(DateTime(2026, 3, 28, 10))], DateTime(2026, 3, 28, 10, 30)),
          DateTime(2026, 3, 28, 20));
    });

    group('a dose that says which time it was for', () {
      // As reported: 08:00, 15:00 and 22:00, with the morning's dose marked
      // given from its reminder at 11:48, nearer to 15:00 than to 08:00.
      const three = FixedTimesSchedule(
          [ClockTime(8, 0), ClockTime(15, 0), ClockTime(22, 0)]);
      final lastNight = DoseEvent(
          id: 'dose-0', medicationId: 'med-1', givenAt: DateTime(2026, 3, 27, 22));
      final late = DateTime(2026, 3, 28, 11, 48);
      DoseEvent logged({DateTime? countsFor}) => DoseEvent(
          id: 'dose-1', medicationId: 'med-1', givenAt: late, countsFor: countsFor);
      DateTime next(DoseEvent d) =>
          calculateSchedule(med(three), [lastNight, d], DateTime(2026, 3, 28, 12))
              .nextEligibleAt;

      test('counts for that time, however late', () {
        expect(next(logged(countsFor: DateTime(2026, 3, 28, 8))),
            DateTime(2026, 3, 28, 15));
      });

      test('or however early', () {
        expect(next(logged(countsFor: DateTime(2026, 3, 28, 15))),
            DateTime(2026, 3, 28, 22));
      });

      test('one that doesn\'t say still counts for the nearest', () {
        expect(next(logged()), DateTime(2026, 3, 28, 22));
      });

      test('a time missed since is still never made up', () {
        final r = calculateSchedule(
            med(three),
            [lastNight, logged(countsFor: DateTime(2026, 3, 28, 8))],
            DateTime(2026, 3, 28, 22, 30));
        expect(r.nextEligibleAt, DateTime(2026, 3, 28, 22));
      });

      test('logging asks which, from halfway to the next time', () {
        ({DateTime late, DateTime early})? doubt(DateTime at,
                [List<DoseEvent> doses = const []]) =>
            setTimesInDoubt(med(three), [lastNight, ...doses], at);
        final asked = (late: DateTime(2026, 3, 28, 8), early: DateTime(2026, 3, 28, 15));
        expect(doubt(late), asked);
        expect(doubt(DateTime(2026, 3, 28, 11, 30)), asked, reason: 'halfway');
        expect(doubt(DateTime(2026, 3, 28, 11, 29)), isNull, reason: 'nearer 08:00');
        expect(doubt(DateTime(2026, 3, 28, 8, 20)), isNull);
        // With the morning's given, one at noon can only be early.
        final morning = DoseEvent(
            id: 'dose-1', medicationId: 'med-1', givenAt: DateTime(2026, 3, 28, 8, 5));
        expect(doubt(DateTime(2026, 3, 28, 12), [morning]), isNull);
        // Last night's missed, and nearly time for this morning's.
        expect(setTimesInDoubt(med(three), [], DateTime(2026, 3, 28, 7, 50)),
            (late: DateTime(2026, 3, 27, 22), early: DateTime(2026, 3, 28, 8)));
        expect(setTimesInDoubt(med(const IntervalSchedule(480)), [lastNight], late),
            isNull);
      });

      test('Mark given on a reminder counts for the dose it was about', () {
        DateTime? countsFor(DateTime remindedFor, DateTime now) =>
            reminderDoseCountsFor(med(three), [lastNight], remindedFor, now);
        final eight = DateTime(2026, 3, 28, 8), three_ = DateTime(2026, 3, 28, 15);
        expect(countsFor(eight, late), eight);
        // A heads-up for 15:00, with the morning's never given.
        expect(countsFor(three_, DateTime(2026, 3, 28, 14, 50)), three_);
        // An old reminder left in the shade: 08:00 is gone by then.
        expect(countsFor(eight, DateTime(2026, 3, 28, 15, 10)), three_);
        expect(
            reminderDoseCountsFor(
                med(const IntervalSchedule(480)), [lastNight], eight, late),
            isNull);
      });

      test('history says so only when the time alone wouldn\'t', () {
        final eight = DateTime(2026, 3, 28, 8);
        expect(statedSetTime(med(three), logged(countsFor: eight)), eight);
        expect(statedSetTime(med(three), logged()), isNull);
        expect(
            statedSetTime(
                med(three),
                DoseEvent(
                    id: 'd',
                    medicationId: 'med-1',
                    givenAt: DateTime(2026, 3, 28, 8, 10),
                    countsFor: eight)),
            isNull);
      });

      test('a correction is judged without what it corrects', () {
        final first = logged();
        final fix = DoseEvent(
            id: 'dose-2',
            medicationId: 'med-1',
            givenAt: DateTime(2026, 3, 28, 11, 50),
            supersedesId: first.id);
        expect([for (final d in withoutEntry([lastNight, first, fix], fix)) d.id],
            ['dose-0']);
      });
    });

    test('last night\'s dose makes this morning\'s the next one', () {
      expect(due([givenAt(DateTime(2026, 3, 27, 20, 5))], DateTime(2026, 3, 28, 7)),
          DateTime(2026, 3, 28, 8));
    });

    test('a skipped slot is overdue until the next slot, then dropped', () {
      final noon = [givenAt(DateTime(2026, 3, 27, 12))];
      final evening = calculateSchedule(med(times), noon, DateTime(2026, 3, 28, 7));
      expect(evening.nextEligibleAt, DateTime(2026, 3, 27, 20));
      expect(evening.overdueByMinutes, 11 * 60);
      expect(due(noon, DateTime(2026, 3, 28, 9)), DateTime(2026, 3, 28, 8));
    });

    group('skipping', () {
      DoseEvent skipped(DateTime local) => DoseEvent(
          id: 'skip-1', medicationId: 'med-1', givenAt: local.toUtc(), skipped: true);
      final lastNight = givenAt(DateTime(2026, 3, 27, 20));
      final morning = skipped(DateTime(2026, 3, 28, 8));

      test('moves on to the next slot, without counting as given', () {
        final r = calculateSchedule(
            med(times), [lastNight, morning], DateTime(2026, 3, 28, 9, 30));
        expect(r.nextEligibleAt, DateTime(2026, 3, 28, 12));
        expect(r.eligibleNow, isFalse);
        expect(r.lastGivenAt, lastNight.givenAt);
      });

      test('the next dose is due as usual', () {
        final r = calculateSchedule(
            med(times), [lastNight, morning], DateTime(2026, 3, 28, 12, 30));
        expect(r.nextEligibleAt, DateTime(2026, 3, 28, 12));
        expect(r.overdueByMinutes, 30);
      });

      test('with nothing given yet, it isn\'t shown as never taken', () {
        final s = computeMedicationStatus(med(times), [morning], DateTime(2026, 3, 28, 9));
        expect(s.label, MedicationStatusLabel.tooEarly);
        expect(s.schedule.lastGivenAt, isNull);
      });

      test('uses no supply and doesn\'t count towards a course', () {
        final m = Medication(
            id: 'med-1', patientId: 'patient-1', name: 'Test med',
            defaultDoseText: '1 tablet', schedule: times,
            reminders: const ReminderSettings(enabled: true),
            inventoryEnabled: true, initialQuantity: 10, doseAmount: 1,
            course: const EndsAfterDoses(1));
        expect(computeInventoryStatus(m, [morning], const []).remaining, 10);
        expect(calculateSchedule(m, [morning], DateTime(2026, 3, 28, 13)).finished, isFalse);
      });

      test('an interval keeps its rhythm, as if given on time', () {
        // Every 4 hours: given 20:00, so 00:00 is skipped and 04:00 is next.
        final midnight = skipped(DateTime(2026, 3, 28, 0));
        final r = calculateSchedule(med(const IntervalSchedule(240)),
            [lastNight, midnight], DateTime(2026, 3, 28, 1));
        expect(r.nextEligibleAt.isAtSameMomentAs(DateTime(2026, 3, 28, 4)), isTrue);
        expect(r.lastGivenAt, lastNight.givenAt);
      });

      test('the next dose can be skipped before it\'s due', () {
        final evening = skipped(DateTime(2026, 3, 28, 20));
        final r = calculateSchedule(med(times),
            [givenAt(DateTime(2026, 3, 28, 12)), evening], DateTime(2026, 3, 28, 13));
        expect(r.nextEligibleAt, DateTime(2026, 3, 29, 8));
      });

      test('a dose given after all, even before a skip logged ahead, counts', () {
        // Given 04:43, 12:43 skipped, 20:43 skipped ahead, then given at 20:30.
        DateTime t(int h, int m) => DateTime(2026, 3, 28, h, m);
        final every8 = med(const IntervalSchedule(480));
        final entries = [
          givenAt(t(4, 43)),
          DoseEvent(id: 's1', medicationId: 'med-1', givenAt: t(12, 43).toUtc(), skipped: true),
          DoseEvent(id: 's2', medicationId: 'med-1', givenAt: t(20, 43).toUtc(), skipped: true),
        ];
        expect(calculateSchedule(every8, entries, t(13, 0)).nextEligibleAt
            .isAtSameMomentAs(DateTime(2026, 3, 29, 4, 43)), isTrue);
        final gave = DoseEvent(id: 'g', medicationId: 'med-1', givenAt: t(20, 30).toUtc());
        final r = calculateSchedule(every8, [...entries, gave], t(20, 31));
        expect(r.nextEligibleAt.isAtSameMomentAs(DateTime(2026, 3, 29, 4, 30)), isTrue);
        expect(r.lastGivenAt, gave.givenAt);
      });

      test('at set times, a dose given for a skipped time counts for it', () {
        final r = calculateSchedule(med(times),
            [lastNight, morning, givenAt(DateTime(2026, 3, 28, 8, 20))],
            DateTime(2026, 3, 28, 9));
        expect(r.nextEligibleAt, DateTime(2026, 3, 28, 12));
        expect(r.lastGivenAt, DateTime(2026, 3, 28, 8, 20).toUtc());
      });

      test('counts skips in a row, back to the last dose given', () {
        DoseEvent entry(String id, int day, {bool skip = true}) => DoseEvent(
            id: id, medicationId: 'med-1',
            givenAt: DateTime(2026, 3, day, 8).toUtc(), skipped: skip);
        expect(skipsInARow('med-1', []), 0);
        final history = [
          entry('a', 20, skip: false), entry('b', 21), entry('c', 22, skip: false),
          entry('d', 23), entry('e', 24), entry('f', 25),
        ];
        expect(skipsInARow('med-1', history), 3);
        expect(skipsInARow('med-1', [...history, entry('g', 26, skip: false)]), 0);
        expect(skipsInARow('other', history), 0);
      });

      test('is ignored as needed, where nothing is due', () {
        final r = calculateSchedule(med(const PrnSchedule(240)),
            [lastNight, morning], DateTime(2026, 3, 28, 9));
        expect(r.nextEligibleAt.isAtSameMomentAs(DateTime(2026, 3, 28, 0)), isTrue);
      });
    });

    test('with one slot a day, the window is twelve hours either side', () {
      const nightly = FixedTimesSchedule([ClockTime(21, 30)]);
      final r = calculateSchedule(med(nightly),
          [givenAt(DateTime(2026, 3, 28, 10))], DateTime(2026, 3, 28, 11));
      expect(r.nextEligibleAt, DateTime(2026, 3, 29, 21, 30));
    });
  });

  group('taper', () {
    final taper = TaperSchedule([
      TaperRule(
          startDate: DateTime(2026, 3, 20),
          endDate: DateTime(2026, 3, 25),
          intervalMinutes: 8 * 60),
      TaperRule(startDate: DateTime(2026, 3, 25), intervalMinutes: 12 * 60),
    ]);

    test('uses the interval of the step in force', () {
      final r = calculateSchedule(med(taper), [dose('2026-03-28T06:30:00Z')], now);
      expect(r.nextEligibleAt, utc('2026-03-28T18:30:00Z'));
      expect(r.eligibleNow, isFalse);
      expect(r.tooEarlyByMinutes, 510);
    });

    test('switches step at local midnight', () {
      final boundary = DateTime(2026, 3, 25);
      final r = calculateSchedule(med(taper), [], boundary);
      expect(r.nextEligibleAt, boundary);
      expect(r.eligibleNow, isTrue);

      // A minute earlier the old 8-hour step still applies: its last beat
      // from 20 March was 16:00 on the 24th.
      final before = calculateSchedule(
          med(taper), [], boundary.subtract(const Duration(minutes: 1)));
      expect(before.nextEligibleAt, DateTime(2026, 3, 24, 16));
    });

    test('a new step counts from the last dose, not from its own start', () {
      final r = calculateSchedule(
          med(taper), [dose('2026-03-24T22:00:00')], DateTime(2026, 3, 26));
      expect(r.nextEligibleAt, DateTime(2026, 3, 25, 10));
    });

    group('going into the next step', () {
      TaperSchedule steps(int firstHours, int thenHours) => TaperSchedule([
            TaperRule(
                startDate: DateTime(2026, 3, 20),
                endDate: DateTime(2026, 3, 25),
                intervalMinutes: firstHours * 60),
            TaperRule(
                startDate: DateTime(2026, 3, 25),
                intervalMinutes: thenHours * 60),
          ]);
      DateTime due(TaperSchedule schedule, String given, DateTime asOf) =>
          calculateSchedule(med(schedule), [dose(given)], asOf).nextEligibleAt;

      test('the gap is the new step\'s interval, and the same whenever asked',
          () {
        // Counting the 36-hour step from its midnight made this 12:00 on
        // the 26th, 50 hours on. Counting by the step in force at the
        // time of asking said 10:00 on the 25th until midnight, then moved.
        for (final asOf in [
          DateTime(2026, 3, 24, 11),
          DateTime(2026, 3, 24, 23, 59),
          DateTime(2026, 3, 25),
          DateTime(2026, 3, 27),
        ]) {
          expect(due(steps(24, 36), '2026-03-24T10:00:00', asOf),
              DateTime(2026, 3, 25, 22),
              reason: 'asked at $asOf');
        }
      });

      test('a dose still due within the old step keeps the old interval', () {
        // Due 10:00 on the 24th, the daily step's last day, and never
        // given: it stays due then, however late it gets.
        for (final asOf in [DateTime(2026, 3, 23, 12), DateTime(2026, 3, 26)]) {
          expect(due(steps(24, 36), '2026-03-23T10:00:00', asOf),
              DateTime(2026, 3, 24, 10));
        }
      });

      test('a shorter interval isn\'t due before the new step begins', () {
        // 36 hours would be 22:00 on the 25th, in the 12-hour step. Twelve
        // hours would be 22:00 on the 24th, before that step starts.
        for (final asOf in [DateTime(2026, 3, 24, 11), DateTime(2026, 3, 25, 1)]) {
          expect(due(steps(36, 12), '2026-03-24T10:00:00', asOf),
              DateTime(2026, 3, 25));
        }
        // Late enough in the old step, it's simply 12 hours on.
        expect(due(steps(36, 12), '2026-03-24T20:00:00', DateTime(2026, 3, 24, 21)),
            DateTime(2026, 3, 25, 8));
      });

      test('a dose from before the taper is due as it begins, or later', () {
        expect(due(steps(24, 36), '2026-03-18T10:00:00', DateTime(2026, 3, 19)),
            DateTime(2026, 3, 20));
        expect(due(steps(24, 36), '2026-03-19T10:00:00', DateTime(2026, 3, 19, 12)),
            DateTime(2026, 3, 20, 10));
      });

      test('across a gap between steps, nothing is due until the next begins',
          () {
        final gapped = TaperSchedule([
          TaperRule(
              startDate: DateTime(2026, 3, 20),
              endDate: DateTime(2026, 3, 23),
              intervalMinutes: 24 * 60),
          TaperRule(startDate: DateTime(2026, 3, 25), intervalMinutes: 36 * 60),
        ]);
        expect(due(gapped, '2026-03-22T10:00:00', DateTime(2026, 3, 22, 12)),
            DateTime(2026, 3, 25));
      });
    });

    test('finishes at local midnight on the last step\'s end date', () {
      final ending = TaperSchedule([
        TaperRule(
            startDate: DateTime(2026, 3, 20),
            endDate: DateTime(2026, 3, 25),
            intervalMinutes: 8 * 60),
      ]);
      final end = DateTime(2026, 3, 25);
      final doses = [dose('2026-03-24T12:00:00')];

      final before = calculateSchedule(
          med(ending), doses, end.subtract(const Duration(minutes: 1)));
      expect(before.finished, isFalse);
      expect(before.overdueByMinutes, isNotNull);

      final after = calculateSchedule(
          med(ending), doses, end.add(const Duration(days: 3)));
      expect(after.finished, isTrue);
      expect(after.nextEligibleAt, end);
      expect(after.lastGivenAt, DateTime(2026, 3, 24, 12));
      expect(after.overdueByMinutes, isNull);
      expect(after.reminderAt, isNull);
    });

    test('with an open-ended last step never finishes', () {
      final r = calculateSchedule(med(taper), [], DateTime(2027, 1, 1));
      expect(r.finished, isFalse);
    });
  });

  group('taper by doses', () {
    // Daily for two doses, then every 36 hours.
    const slowing = DoseTaperSchedule([
      DoseTaperStep(doses: 2, intervalMinutes: 24 * 60),
      DoseTaperStep(intervalMinutes: 36 * 60),
    ]);
    final asOf = DateTime(2026, 3, 28, 12);
    DateTime due(MedicationSchedule s, List<DoseEvent> doses) =>
        calculateSchedule(med(s), doses, asOf).nextEligibleAt;

    test('never given, can be given straight away', () {
      final r = calculateSchedule(med(slowing), [], asOf);
      expect(r.nextEligibleAt, asOf);
      expect(r.eligibleNow, isTrue);
      expect(r.finished, isFalse);
    });

    test('a dose is due the interval of the step it is in after the last', () {
      // The second dose is still the daily step's.
      expect(due(slowing, [dose('2026-03-24T10:00:00', id: 'a')]),
          DateTime(2026, 3, 25, 10));
      // The third is the 36-hour step's first: 36 hours on, whatever the
      // time of day the second was given.
      expect(
          due(slowing, [
            dose('2026-03-24T10:00:00', id: 'a'),
            dose('2026-03-25T10:00:00', id: 'b'),
          ]),
          DateTime(2026, 3, 26, 22));
      expect(
          due(slowing, [
            dose('2026-03-24T10:00:00', id: 'a'),
            dose('2026-03-25T10:00:00', id: 'b'),
            dose('2026-03-26T23:15:00', id: 'c'),
          ]),
          DateTime(2026, 3, 28, 11, 15));
    });

    test('a late dose doesn\'t shorten the step: it lasts its doses', () {
      // Two days late with the second dose; the step still changes after
      // it, not on any date.
      expect(
          due(slowing, [
            dose('2026-03-24T10:00:00', id: 'a'),
            dose('2026-03-27T10:00:00', id: 'b'),
          ]),
          DateTime(2026, 3, 28, 22));
    });

    test('a correction counts once, and a skip not at all', () {
      final first = dose('2026-03-24T10:00:00', id: 'a');
      final fixed = dose('2026-03-24T09:00:00', id: 'b', corrects: 'a');
      expect(due(slowing, [first, fixed]), DateTime(2026, 3, 25, 9));

      // The second dose skipped: the next is due a day after the skip,
      // and is still the daily step's second dose.
      final skip = DoseEvent(
          id: 's',
          medicationId: 'med-1',
          givenAt: DateTime(2026, 3, 25, 9),
          skipped: true);
      expect(due(slowing, [first, fixed, skip]), DateTime(2026, 3, 26, 9));
      expect(doseTaperPosition(slowing, 'med-1', [first, fixed, skip]).left, 1);
    });

    test('doses from before the taper was set aren\'t part of it', () {
      const later = DoseTaperSchedule([
        DoseTaperStep(doses: 2, intervalMinutes: 24 * 60),
        DoseTaperStep(intervalMinutes: 36 * 60),
      ], dosesBefore: 2);
      final before = [
        dose('2026-03-22T10:00:00', id: 'a'),
        dose('2026-03-23T10:00:00', id: 'b'),
      ];
      // The taper's first dose counts from the last one before it.
      expect(due(later, before), DateTime(2026, 3, 24, 10));
      expect(doseTaperPosition(later, 'med-1', before).left, 2);
      expect(
          due(later, [
            ...before,
            dose('2026-03-24T10:00:00', id: 'c'),
            dose('2026-03-25T10:00:00', id: 'd'),
          ]),
          DateTime(2026, 3, 26, 22));
    });

    test('with a number on every step, finishes at its last dose', () {
      const ending = DoseTaperSchedule([
        DoseTaperStep(doses: 1, intervalMinutes: 24 * 60),
        DoseTaperStep(doses: 2, intervalMinutes: 36 * 60),
      ]);
      final two = [
        dose('2026-03-24T10:00:00', id: 'a'),
        dose('2026-03-25T22:00:00', id: 'b'),
      ];
      final going = calculateSchedule(med(ending), two, asOf);
      expect(going.finished, isFalse);
      expect(going.nextEligibleAt, DateTime(2026, 3, 27, 10));

      final done = calculateSchedule(
          med(ending), [...two, dose('2026-03-27T10:30:00', id: 'c')], asOf);
      expect(done.finished, isTrue);
      expect(done.nextEligibleAt, DateTime(2026, 3, 27, 10, 30));
      expect(done.reminderAt, isNull);
      expect(slowing.totalDoses, isNull, reason: 'open-ended never finishes');
    });

    test('is missed by the interval of the step the dose is in', () {
      final doses = [
        dose('2026-03-24T10:00:00', id: 'a'),
        dose('2026-03-25T10:00:00', id: 'b'),
      ];
      // Due 22:00 on the 26th; half of 36 hours is 18.
      MedicationStatusLabel label(DateTime t) =>
          computeMedicationStatus(med(slowing), doses, t).label;
      expect(label(DateTime(2026, 3, 27, 15, 59)), MedicationStatusLabel.overdue);
      expect(label(DateTime(2026, 3, 27, 16)), MedicationStatusLabel.missed);
    });
  });

  group('a course with an end', () {
    test('runs through its last day, then is finished', () {
      final m = med(const IntervalSchedule(8 * 60),
          course: EndsAfterDay(DateTime(2026, 3, 28)));
      final doses = [dose('2026-03-28T20:00:00')];
      final lastMinute = calculateSchedule(m, doses, DateTime(2026, 3, 28, 23, 59));
      expect(lastMinute.finished, isFalse);
      expect(lastMinute.nextEligibleAt, DateTime(2026, 3, 29, 4));

      final after = calculateSchedule(m, doses, DateTime(2026, 3, 29));
      expect(after.finished, isTrue);
      expect(after.nextEligibleAt, DateTime(2026, 3, 29));
      expect(after.overdueByMinutes, isNull);
      expect(after.reminderAt, isNull);
    });

    test('of doses is finished by the last one, and a correction isn\'t another', () {
      final m = med(const IntervalSchedule(8 * 60), course: const EndsAfterDoses(2));
      final first = dose('2026-03-27T22:00:00Z', id: 'a');
      final fixed = dose('2026-03-27T21:30:00Z', id: 'b', corrects: 'a');
      expect(calculateSchedule(m, [first, fixed], now).finished, isFalse);

      final second = dose('2026-03-28T06:00:00Z', id: 'c');
      final r = calculateSchedule(m, [first, fixed, second], now);
      expect(r.finished, isTrue);
      expect(r.nextEligibleAt, utc('2026-03-28T06:00:00Z'));
      expect(r.lastGivenAt, utc('2026-03-28T06:00:00Z'));

      expect(
          calculateSchedule(m, [first, fixed, second], utc('2026-03-28T05:59:00Z'))
              .finished,
          isFalse,
          reason: 'as of before the last dose');
    });

    test('ends a taper early if it comes first', () {
      final m = med(
          TaperSchedule([TaperRule(startDate: DateTime(2026, 3, 1), intervalMinutes: 480)]),
          course: EndsAfterDay(DateTime(2026, 3, 27)));
      expect(finishesAt(m, []), DateTime(2026, 3, 28));
      expect(calculateSchedule(m, [], now).finished, isTrue);
    });
  });

  group('a single dose', () {
    final at = utc('2026-03-28T15:00:00Z');
    final m = med(OnceSchedule(at));

    test('is due at its time, then late, never missed', () {
      final early = computeMedicationStatus(m, [], now);
      expect(early.label, MedicationStatusLabel.tooEarly);
      expect(early.schedule.nextEligibleAt, at);
      expect(early.schedule.reminderAt, at);

      expect(computeMedicationStatus(m, [], utc('2026-03-28T14:50:00Z')).label,
          MedicationStatusLabel.dueSoon);
      final late = computeMedicationStatus(m, [], utc('2026-03-29T15:00:00Z'));
      expect(late.label, MedicationStatusLabel.overdue);
      expect(late.schedule.overdueByMinutes, 24 * 60);
    });

    test('is finished by a dose, even one given early', () {
      final r = calculateSchedule(m, [dose('2026-03-28T09:30:00Z')], now);
      expect(r.finished, isTrue);
      expect(r.nextEligibleAt, utc('2026-03-28T09:30:00Z'));
      expect(r.reminderAt, isNull);
      expect(computeMedicationStatus(m, [dose('2026-03-28T09:30:00Z')], now).label,
          MedicationStatusLabel.finished);
    });

    test('is finished straight away by a skip ahead of its time', () {
      final skip = DoseEvent(
          id: 'skip-1', medicationId: 'med-1', givenAt: at, skipped: true);
      final r = calculateSchedule(m, [skip], now);
      expect(r.finished, isTrue);
      expect(finishesAt(m, [skip]), at);
    });

    test('a corrected dose still finishes it', () {
      final first = dose('2026-03-28T09:00:00Z', id: 'a');
      final fixed = dose('2026-03-28T09:10:00Z', id: 'b', corrects: 'a');
      expect(finishesAt(m, [first, fixed]), utc('2026-03-28T09:10:00Z'));
      expect(calculateSchedule(m, [first, fixed], now).finished, isTrue);
    });
  });

  group('reminders', () {
    test('have a time only when enabled', () {
      final on = med(const IntervalSchedule(60),
          id: 'on',
          reminders: const ReminderSettings(enabled: true, earlyMinutes: 15));
      final off = med(const IntervalSchedule(60),
          id: 'off',
          reminders: const ReminderSettings(enabled: false, earlyMinutes: 15));
      final doses = [
        dose('2026-03-28T09:30:00Z', id: 'a', medicationId: 'on'),
        dose('2026-03-28T09:30:00Z', id: 'b', medicationId: 'off'),
      ];
      final r = calculateSchedule(on, doses, now);
      expect(r.nextEligibleAt, utc('2026-03-28T10:30:00Z'));
      expect(r.reminderAt, utc('2026-03-28T10:15:00Z'));
      expect(calculateSchedule(off, doses, now).reminderAt, isNull);
    });
  });

  group('fixed times keeping a minimum gap', () {
    // 09:00 and 13:00, at least 4 hours apart. Local times, so the slots
    // read naturally in any zone.
    const gap = FixedTimesSchedule([ClockTime(9, 0), ClockTime(13, 0)],
        minimumGapMinutes: 240);
    DoseEvent at(DateTime local,
            {String id = 'dose-1', bool skipped = false, DateTime? countsFor}) =>
        DoseEvent(
            id: id,
            medicationId: 'med-1',
            givenAt: local.toUtc(),
            skipped: skipped,
            countsFor: countsFor?.toUtc());
    DateTime t(int hour, [int minute = 0, int day = 28]) =>
        DateTime(2026, 3, day, hour, minute);

    test('a dose on time moves nothing', () {
      final r = calculateSchedule(med(gap), [at(t(9))], t(10));
      expect(r.nextEligibleAt, t(13));
      expect(r.movedFrom, isNull);
    });

    test('a late dose moves the next set time to keep the gap', () {
      final doses = [at(t(9, 40))];
      final r = calculateSchedule(med(gap), doses, t(10));
      expect(r.nextEligibleAt, t(13, 40));
      expect(r.movedFrom, t(13));
      expect(r.scheduledAt, t(13));

      // Not due at 13:00, due at 13:40, and overdue from then.
      final before = calculateSchedule(med(gap), doses, t(13, 20));
      expect(before.eligibleNow, isFalse);
      expect(before.overdueByMinutes, isNull);
      expect(calculateSchedule(med(gap), doses, t(13, 40)).eligibleNow, isTrue);
      expect(calculateSchedule(med(gap), doses, t(14)).overdueByMinutes, 20);
    });

    test('without a gap, the same late dose moves nothing', () {
      const plain = FixedTimesSchedule([ClockTime(9, 0), ClockTime(13, 0)]);
      final r = calculateSchedule(med(plain), [at(t(9, 40))], t(10));
      expect(r.nextEligibleAt, t(13));
      expect(r.movedFrom, isNull);
    });

    test('the reminder rings at the moved time', () {
      final r = calculateSchedule(med(gap), [at(t(9, 40))], t(10));
      expect(r.reminderAt, t(13, 40));
    });

    test('a dose given at the moved time counts for the set time', () {
      final doses = [at(t(9, 40))];
      expect(reminderDoseCountsFor(med(gap), doses, t(13, 40), t(13, 41)), t(13));
      expect(movedSetTime(med(gap), doses, t(13, 41)), t(13));
      expect(movedSetTime(med(gap), doses, t(12)), isNull);
      final next = calculateSchedule(med(gap),
          [...doses, at(t(13, 41), id: 'dose-2', countsFor: t(13))], t(14));
      expect(next.nextEligibleAt, t(9, 0, 29));
      expect(next.movedFrom, isNull);
    });

    test('a skip keeps no gap: skipping the moved dose moves on', () {
      final r = calculateSchedule(med(gap),
          [at(t(9, 40)), at(t(13), id: 'skip', skipped: true)], t(13, 5));
      expect(r.nextEligibleAt, t(9, 0, 29));
      expect(r.movedFrom, isNull);
    });

    test('a moved time gives way to the set time after it', () {
      const three = FixedTimesSchedule(
          [ClockTime(9, 0), ClockTime(13, 0), ClockTime(14, 0)],
          minimumGapMinutes: 240);
      final doses = [at(t(9, 40))];
      expect(calculateSchedule(med(three), doses, t(13, 10)).nextEligibleAt,
          t(13, 40));
      final r = calculateSchedule(med(three), doses, t(14, 5));
      expect(r.nextEligibleAt, t(14));
      expect(r.movedFrom, isNull);
    });

    test('logging between two times asks halfway from the moved time', () {
      const wide = FixedTimesSchedule(
          [ClockTime(9, 0), ClockTime(13, 0), ClockTime(15, 0)],
          minimumGapMinutes: 240);
      // 10:20 + 4 h moves 13:00 to 14:20; halfway to 15:00 is 14:40.
      final doses = [at(t(10, 20))];
      expect(setTimesInDoubt(med(wide), doses, t(14, 20)), isNull);
      expect(movedSetTime(med(wide), doses, t(14, 20)), t(13));
      expect(setTimesInDoubt(med(wide), doses, t(14, 45)),
          (late: t(13), early: t(15)));
    });

    test('is stored in the row and read back', () {
      final back = Medication.fromRow(med(gap).toRow());
      expect((back.schedule as FixedTimesSchedule).minimumGapMinutes, 240);
      final plain = Medication.fromRow(
          med(const FixedTimesSchedule([ClockTime(9, 0)])).toRow());
      expect((plain.schedule as FixedTimesSchedule).minimumGapMinutes, isNull);
    });
  });
}
