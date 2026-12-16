import 'package:flutter_test/flutter_test.dart';
import 'package:nexpill/domain/dates.dart';
import 'package:nexpill/models/medication.dart';
import 'package:nexpill/ui/medication_draft.dart';

void main() {
  final today = DateTime(2026, 6, 10);
  MedicationDraft named() => MedicationDraft.blank('p', today)..name = 'Amoxicillin';

  test('a blank draft needs a name', () {
    expect(MedicationDraft.blank('p', today).validate().keys, ['name']);
    expect(named().validate(), isEmpty);
  });

  test('builds an interval medication with the new-medication defaults', () {
    final m = named().build(() => 'id-1');
    expect(m.id, 'id-1');
    expect((m.schedule as IntervalSchedule).intervalMinutes, 240);
    expect(m.reminders.enabled, isTrue);
    expect(m.reminders.earlyMinutes, 0);
    expect(m.inventoryEnabled, isFalse);
  });

  test('set times keep no gap unless chosen, and keep it once saved', () {
    final d = named()..setKind(ScheduleKind.fixedTimes);
    expect(d.keepGap, isFalse);
    expect((d.build(() => 'x').schedule as FixedTimesSchedule).minimumGapMinutes,
        isNull);
    d
      ..keepGap = true
      ..gapMinutes = 0;
    expect(d.validate().keys, ['schedule']);
    d.gapMinutes = 240;
    final m = d.build(() => 'x');
    expect((m.schedule as FixedTimesSchedule).minimumGapMinutes, 240);
    final again = MedicationDraft.of(m);
    expect((again.keepGap, again.gapMinutes), (true, 240));
  });

  test('switching to as needed turns reminders off, unless they were touched', () {
    final d = named()..setKind(ScheduleKind.prn);
    expect(d.remindersOn, isFalse);
    d
      ..remindersOn = true
      ..remindersTouched = true
      ..setKind(ScheduleKind.interval)
      ..setKind(ScheduleKind.prn);
    expect(d.remindersOn, isTrue);
  });

  test('as-needed and taper never ring as alarms or give a heads-up', () {
    final d = named()
      ..alarm = true
      ..earlyMinutes = 15
      ..setKind(ScheduleKind.prn);
    final m = d.build(() => 'x');
    expect(m.reminders.alarm, isFalse);
    expect(m.reminders.earlyMinutes, 0);
  });

  test('fixed times need at least one time, and are stored sorted without repeats', () {
    final d = named()
      ..setKind(ScheduleKind.fixedTimes)
      ..times = [];
    expect(d.validate().keys, ['schedule']);
    d.times = [const ClockTime(20, 0), const ClockTime(8, 0), const ClockTime(20, 0)];
    final s = d.build(() => 'x').schedule as FixedTimesSchedule;
    expect(s.times, [const ClockTime(8, 0), const ClockTime(20, 0)]);
  });

  group('taper steps', () {
    MedicationDraft taper(List<TaperStepDraft> steps) => named()
      ..setKind(ScheduleKind.taper)
      ..taperSteps
          .replaceRange(0, 1, steps);

    test('in order, ending where the next begins', () {
      final d = taper([
        TaperStepDraft(start: DateTime(2026, 6, 5), minutes: 720),
        TaperStepDraft(start: DateTime(2026, 6, 1), end: DateTime(2026, 6, 5), minutes: 480),
      ]);
      expect(d.validate(), isEmpty);
      final rules = (d.build(() => 'x').schedule as TaperSchedule).rules;
      expect([for (final r in rules) isoDate(r.startDate)], ['2026-06-01', '2026-06-05']);
    });

    test('only the last can be open-ended', () {
      final d = taper([
        TaperStepDraft(start: DateTime(2026, 6, 1)),
        TaperStepDraft(start: DateTime(2026, 6, 5)),
      ]);
      expect(d.validate()['schedule'], contains('last step'));
    });

    test('may not overlap', () {
      final d = taper([
        TaperStepDraft(start: DateTime(2026, 6, 1), end: DateTime(2026, 6, 7)),
        TaperStepDraft(start: DateTime(2026, 6, 5)),
      ]);
      expect(d.validate()['schedule'], contains('overlap'));
    });

    test('must end after they start', () {
      final d = taper([TaperStepDraft(start: DateTime(2026, 6, 5), end: DateTime(2026, 6, 5))]);
      expect(d.validate()['schedule'], contains('end after'));
    });
  });

  group('taper by doses', () {
    MedicationDraft taper(List<DoseStepDraft> steps) => named()
      ..setKind(ScheduleKind.taper)
      ..taperByDoses = true
      ..doseSteps.replaceRange(0, 1, steps);

    test('builds its steps in the order listed, the last open-ended', () {
      final d = taper([
        DoseStepDraft(doses: '5', minutes: 1440),
        DoseStepDraft(doses: ' 3 ', minutes: 2160),
        DoseStepDraft(minutes: 2880),
      ]);
      expect(d.validate(), isEmpty);
      final s = d.build(() => 'x').schedule as DoseTaperSchedule;
      expect([for (final step in s.steps) '$step'], ['5:1440', '3:2160', ':2880']);
      expect(s.dosesBefore, 0);
    });

    test('every step but the last needs a number of doses', () {
      for (final doses in ['', '0', '-2', '1.5', 'x']) {
        final d = taper([
          DoseStepDraft(doses: doses, minutes: 1440),
          DoseStepDraft(minutes: 2160),
        ]);
        expect(d.validate()['schedule'], contains('number of doses'),
            reason: '"$doses"');
      }
      expect(taper([DoseStepDraft(doses: '0')]).validate()['schedule'],
          contains('number of doses'));
      expect(taper([DoseStepDraft(minutes: 0)]).validate()['schedule'],
          contains('interval'));
    });

    test('set on a medication already given, starts counting from now', () {
      final m = named().build(() => 'id');
      final d = MedicationDraft.of(m, givenSoFar: 7)
        ..setKind(ScheduleKind.taper)
        ..taperByDoses = true
        ..doseSteps.single.doses = '4';
      expect((d.build(() => 'id').schedule as DoseTaperSchedule).dosesBefore, 7);
    });

    test('edited part-way through, keeps its place', () {
      final m = (named()
            ..setKind(ScheduleKind.taper)
            ..taperByDoses = true
            ..doseSteps.single.doses = '4')
          .build(() => 'id');
      final again = MedicationDraft.of(m, givenSoFar: 3);
      expect(again.taperByDoses, isTrue);
      expect(again.doseSteps.single.doses, '4');
      again.doseSteps.add(DoseStepDraft(minutes: 720));
      final s = again.build(() => 'id').schedule as DoseTaperSchedule;
      expect(s.dosesBefore, 0, reason: 'not restarted by the 3 since given');
      expect(s.steps, hasLength(2));
    });
  });

  test('supply needs an amount left and a positive amount per dose', () {
    final d = named()..trackSupply = true;
    expect(d.validate().keys, ['supply']);
    d
      ..amountLeft = '30'
      ..perDose = '0';
    expect(d.validate().keys, ['supply']);
    d
      ..perDose = '0,5'
      ..lowAt = '5';
    expect(d.validate(), isEmpty);
    final m = d.build(() => 'x');
    expect(m.doseAmount, 0.5);
    expect(m.lowSupplyThreshold, 5);
  });

  test('supply is edited as how much is left, given the doses so far', () {
    final m = (named()
          ..trackSupply = true
          ..amountLeft = '30'
          ..perDose = '2')
        .build(() => 'id');
    final d = MedicationDraft.of(m, givenSoFar: 5);
    expect(d.amountLeft, '20');
    d.amountLeft = '120';
    expect(d.build(() => 'id').initialQuantity, 130);
    expect(MedicationDraft.of(m, givenSoFar: 20).amountLeft, '0',
        reason: 'never below none left');
  });

  test('refills count towards what\'s left, and stay counted after an edit', () {
    final m = (named()
          ..trackSupply = true
          ..amountLeft = '10')
        .build(() => 'id');
    final d = MedicationDraft.of(m, givenSoFar: 8, refilledSoFar: 100);
    expect(d.amountLeft, '102');
    d.amountLeft = '50';
    final saved = d.build(() => 'id');
    expect(saved.initialQuantity, -42, reason: 'refills more than make up for it');
    expect(saved.initialQuantity! + 100 - 8, 50);
  });

  test('tracking supply after doses were given starts from the amount entered', () {
    final m = named().build(() => 'id');
    final d = MedicationDraft.of(m, givenSoFar: 4)
      ..trackSupply = true
      ..amountLeft = '10';
    expect(d.build(() => 'id').initialQuantity, 14);
  });

  group('how long', () {
    test('until stopped by default, a week if a date is chosen', () {
      final d = named();
      expect(d.build(() => 'x').course, isNull);
      d.courseKind = CourseKind.lastDay;
      expect(d.build(() => 'x').course,
          isA<EndsAfterDay>().having((c) => c.lastDay, 'lastDay', DateTime(2026, 6, 16)));
    });

    test('a new course of doses needs at least one', () {
      final d = named()..courseKind = CourseKind.doses;
      expect(d.validate().keys, ['course']);
      d.dosesLeft = '0';
      expect(d.validate().keys, ['course']);
      d.dosesLeft = ' 10 ';
      expect(d.validate(), isEmpty);
      expect((d.build(() => 'x').course as EndsAfterDoses).doses, 10);
    });

    test('once doses are given, it\'s set as the doses still to give', () {
      final m = (named()
            ..courseKind = CourseKind.doses
            ..dosesLeft = '10')
          .build(() => 'id');
      final d = MedicationDraft.of(m, givenSoFar: 4);
      expect(d.dosesLeft, '6');
      d.dosesLeft = '0';
      expect(d.validate(), isEmpty, reason: 'nothing left: the course is done');
      d.dosesLeft = '3';
      expect((d.build(() => 'id').course as EndsAfterDoses).doses, 7);
    });

    test('a taper has none: its steps say when it ends', () {
      final d = named()
        ..courseKind = CourseKind.lastDay
        ..setKind(ScheduleKind.taper);
      expect(d.courseAvailable, isFalse);
      expect(d.build(() => 'x').course, isNull);
    });
  });

  test('a single dose starts at the next hour, can ring, and has no course', () {
    final d = MedicationDraft.blank('p', DateTime(2026, 6, 10, 14, 20))
      ..name = 'Flu shot'
      ..alarm = true
      ..courseKind = CourseKind.doses
      ..setKind(ScheduleKind.once);
    expect(d.onceAt, DateTime(2026, 6, 10, 15));
    expect(d.courseAvailable, isFalse);
    expect(d.validate(), isEmpty);
    final m = d.build(() => 'x');
    expect((m.schedule as OnceSchedule).at, DateTime(2026, 6, 10, 15));
    expect(m.reminders.alarm, isTrue);
    expect(m.course, isNull);
    final again = MedicationDraft.of(m);
    expect(again.kind, ScheduleKind.once);
    expect(again.onceAt, DateTime(2026, 6, 10, 15));
  });

  test('editing keeps everything, and round-trips', () {
    final original = named()
      ..setKind(ScheduleKind.fixedTimes)
      ..times = [const ClockTime(9, 30)]
      ..trackSupply = true
      ..amountLeft = '2.5'
      ..purpose = ' Blood pressure ';
    final m = original.build(() => 'id');
    expect(m.purpose, 'Blood pressure');
    final again = MedicationDraft.of(m).build(() => 'other');
    expect(again.id, 'id');
    expect((again.schedule as FixedTimesSchedule).times, [const ClockTime(9, 30)]);
    expect(again.initialQuantity, 2.5);
    expect(again.purpose, 'Blood pressure');
    expect((MedicationDraft.of(m)..purpose = '  ').build(() => 'id').purpose, isNull);
  });
}
