import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexpill/data/backup.dart';
import 'package:nexpill/data/sample_data.dart';
import 'package:nexpill/domain/dates.dart';
import 'package:nexpill/models/care_snapshot.dart';
import 'package:nexpill/models/dose_event.dart';
import 'package:nexpill/models/medication.dart';
import 'package:nexpill/models/patient.dart';

void main() {
  final now = DateTime(2026, 6, 10, 12);
  final sample = sampleCare(now);

  Map<String, dynamic> sampleJson() =>
      jsonDecode(encodeBackup(sample, exportedAt: now)) as Map<String, dynamic>;

  /// Decodes [json] after [change] has broken it somehow.
  void refuses(void Function(Map<String, dynamic> json) change, String message) {
    final json = sampleJson();
    change(json);
    expect(
      () => decodeBackup(jsonEncode(json)),
      throwsA(isA<BackupFormatException>()
          .having((e) => e.message, 'message', contains(message))),
    );
  }

  Map<String, dynamic> firstMed(Map<String, dynamic> j) =>
      ((j['patients'] as List).first['medications'] as List).first
          as Map<String, dynamic>;

  test('round-trips everything', () {
    final back = decodeBackup(encodeBackup(sample, exportedAt: now));
    expect(back.patients.map((p) => p.id), sample.patients.map((p) => p.id));
    expect(back.medications.length, sample.medications.length);
    for (final m in sample.medications) {
      final b = back.medication(m.id)!;
      expect(b.name, m.name);
      expect(b.purpose, m.purpose);
      expect(b.patientId, m.patientId);
      expect(b.schedule.typeName, m.schedule.typeName);
      expect(b.reminders.enabled, m.reminders.enabled);
      expect(b.reminders.earlyMinutes, m.reminders.earlyMinutes);
      expect(b.reminders.alarm, m.reminders.alarm);
      expect(b.initialQuantity, m.initialQuantity);
      expect(b.course.runtimeType, m.course.runtimeType);
      if (m.schedule case TaperSchedule(:final rules)) {
        final back = (b.schedule as TaperSchedule).rules;
        expect([for (final r in back) r.startDate], [for (final r in rules) r.startDate]);
      }
    }
    expect({for (final d in back.doses) d.id: (d.givenAt, d.supersedesId)},
        {for (final d in sample.doses) d.id: (d.givenAt.toUtc(), d.supersedesId)});
  });

  test('a course: a last day or a number of doses, and none when ongoing', () {
    final json = sampleJson();
    final amox = ((json['patients'] as List).first['medications'] as List)
        .firstWhere((m) => m['id'] == 'sample-amox') as Map;
    expect(amox['course'], {'lastDay': '2026-06-14'});
    expect(firstMed(json).containsKey('course'), isFalse, reason: 'ongoing');

    amox['course'] = {'doses': 21};
    final back = decodeBackup(jsonEncode(json)).medication('sample-amox')!;
    expect(back.course, isA<EndsAfterDoses>().having((c) => c.doses, 'doses', 21));
  });

  test('is readable: pretty JSON, whole numbers, UTC instants', () {
    final text = encodeBackup(sample, exportedAt: now);
    expect(text, contains('\n  "patients": ['));
    expect(text, contains('"startingQuantity": 10,'));
    expect(text, matches(RegExp(r'"givenAt": "\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z"')));
  });

  test('a skipped dose round-trips, and only skips say so', () {
    final json = sampleJson();
    final doses = [
      for (final p in json['patients'] as List)
        for (final m in p['medications'] as List) ...(m['doses'] as List),
    ];
    expect([for (final d in doses) if (d['skipped'] == true) d['id']], ['sample-d6']);
    expect(doses.where((d) => (d as Map).containsKey('skipped')), hasLength(1));
    final back = decodeBackup(jsonEncode(json));
    expect([for (final d in back.doses) if (d.skipped) d.id], ['sample-d6']);
  });

  test('a refill round-trips, and a medication without any says nothing', () {
    final json = sampleJson();
    final meds = [
      for (final p in json['patients'] as List) ...(p['medications'] as List),
    ];
    final acet = meds.firstWhere((m) => m['id'] == 'sample-acet') as Map;
    expect(acet['refills'], [
      {'id': 'sample-r1', 'at': sample.refills.single.refilledAt.toIso8601String(), 'amount': 20},
    ]);
    expect(meds.where((m) => (m as Map).containsKey('refills')), hasLength(1));
    final back = decodeBackup(jsonEncode(json)).refills.single;
    expect((back.id, back.medicationId, back.amount, back.refilledAt),
        ('sample-r1', 'sample-acet', 20.0, sample.refills.single.refilledAt));
  });

  test("set times' minimum gap round-trips, and is left out when unset", () {
    final gap = Medication(
      id: 'gap',
      patientId: sample.patients.first.id,
      name: 'Gap',
      defaultDoseText: '1 tablet',
      schedule: const FixedTimesSchedule([ClockTime(9, 0), ClockTime(13, 0)],
          minimumGapMinutes: 240),
      reminders: const ReminderSettings(enabled: true),
    );
    final care = CareSnapshot(
      patients: sample.patients,
      medications: [...sample.medications, gap],
      refills: sample.refills,
      doses: sample.doses,
    );
    final text = encodeBackup(care, exportedAt: DateTime.utc(2026, 6, 10, 12));
    expect('"minimumGapMinutes"'.allMatches(text), hasLength(1));
    final back = decodeBackup(text).medications;
    expect(
        (back.firstWhere((m) => m.id == 'gap').schedule as FixedTimesSchedule)
            .minimumGapMinutes,
        240);
  });

  test('which set time a dose was for survives, and is left out when unsaid', () {
    final first = sample.doses.first;
    final eight = DateTime.utc(2026, 6, 10, 8);
    final care = CareSnapshot(
      patients: sample.patients,
      medications: sample.medications,
      refills: sample.refills,
      doses: [
        DoseEvent(
            id: first.id,
            medicationId: first.medicationId,
            givenAt: first.givenAt,
            countsFor: eight),
        ...sample.doses.skip(1),
      ],
    );
    final text = encodeBackup(care, exportedAt: DateTime.utc(2026, 6, 10, 12));
    expect('"countsFor"'.allMatches(text), hasLength(1));
    final back = decodeBackup(text).doses.firstWhere((d) => d.id == first.id);
    expect(back.countsFor, eight);
  });

  test('writes version 9, and still restores versions 8, 7, 6, 5, 4, 3 and 2',
      () {
    final json = sampleJson();
    expect(json['nexpillBackup'], 9);
    for (final version in [8, 7, 6, 5, 4, 3, 2]) {
      json['nexpillBackup'] = version;
      final back = decodeBackup(jsonEncode(json));
      expect(back.medications.length, sample.medications.length);
      expect(back.patients.any((p) => p.isSelf), isFalse);
    }
  });

  test('you round-trip, with or without a name, and only you say so', () {
    for (final name in ['', 'Dave']) {
      final care = CareSnapshot(
        patients: [
          Patient(id: 'me', displayName: name, isSelf: true),
          const Patient(id: 'sam', displayName: 'Sam'),
        ],
        medications: const [],
        doses: const [],
      );
      final json = jsonDecode(encodeBackup(care, exportedAt: now)) as Map;
      final [me, sam] = json['patients'] as List;
      expect(me['self'], isTrue);
      expect((me as Map).containsKey('name'), name.isNotEmpty);
      expect((sam as Map).containsKey('self'), isFalse);
      final back = decodeBackup(jsonEncode(json));
      expect([for (final p in back.patients) (p.displayName, p.isSelf)],
          [(name, true), ('Sam', false)]);
    }
  });

  test('a single dose round-trips its time', () {
    final at = DateTime.utc(2026, 6, 11, 13);
    final json = sampleJson();
    firstMed(json)['schedule'] = {'type': 'once', 'at': '2026-06-11T15:00:00+02:00'};
    final back = decodeBackup(jsonEncode(json));
    final m = back.medications.firstWhere((m) => m.schedule is OnceSchedule);
    expect((m.schedule as OnceSchedule).at, at);
    final again = jsonDecode(encodeBackup(back, exportedAt: now)) as Map<String, dynamic>;
    expect(firstMed(again)['schedule'], {'type': 'once', 'at': '2026-06-11T13:00:00.000Z'});
  });

  test('a taper by doses round-trips its steps and where it started', () {
    final json = sampleJson();
    final schedule = {
      'type': 'taperByDoses',
      'steps': [
        {'doses': 5, 'everyMinutes': 1440},
        {'everyMinutes': 2160},
      ],
      'dosesBefore': 3,
    };
    firstMed(json)['schedule'] = schedule;
    final back = decodeBackup(jsonEncode(json));
    final taper = back.medications
        .map((m) => m.schedule)
        .whereType<DoseTaperSchedule>()
        .single;
    expect([for (final s in taper.steps) (s.doses, s.intervalMinutes)],
        [(5, 1440), (null, 2160)]);
    expect(taper.dosesBefore, 3);
    final again = jsonDecode(encodeBackup(back, exportedAt: now)) as Map<String, dynamic>;
    expect(firstMed(again)['schedule'], schedule);

    // Nothing before it: left out.
    (firstMed(json)['schedule'] as Map).remove('dosesBefore');
    final fresh = jsonDecode(encodeBackup(decodeBackup(jsonEncode(json)), exportedAt: now))
        as Map<String, dynamic>;
    expect((firstMed(fresh)['schedule'] as Map).containsKey('dosesBefore'), isFalse);
  });

  test('still restores version 1', () {
    final json = sampleJson();
    json['nexpillBackup'] = 1;
    for (final p in json['patients'] as List) {
      for (final m in p['medications'] as List) {
        (m as Map).remove('course');
      }
    }
    final back = decodeBackup(jsonEncode(json));
    expect(back.medications.length, sample.medications.length);
    expect(back.medications.every((m) => m.course == null), isTrue);
  });

  test('accepts an instant with an offset', () {
    final json = sampleJson();
    ((firstMed(json)['doses'] as List).first as Map)['givenAt'] =
        '2026-06-10T10:00:00+02:00';
    final back = decodeBackup(jsonEncode(json));
    expect(back.doses.first.givenAt, DateTime.utc(2026, 6, 10, 8));
  });

  group('refuses', () {
    test('something that isn\'t JSON', () {
      expect(() => decodeBackup('not json'), throwsA(isA<BackupFormatException>()));
    });

    test('JSON that isn\'t a Nexpill backup', () {
      expect(() => decodeBackup('{"ebbBackup": 1}'),
          throwsA(isA<BackupFormatException>().having(
              (e) => e.message, 'message', contains('isn\'t a Nexpill backup'))));
    });

    test('a newer format', () => refuses((j) => j['nexpillBackup'] = backupFormatVersion + 1, 'newer version'));

    test('a refill that adds nothing', () => refuses(
        (j) => firstMed(j)['refills'] = [
              {'id': 'r', 'at': '2026-06-10T08:00:00Z', 'amount': 0},
            ],
        '"amount"'));

    test('someone else without a name', () => refuses(
        (j) => ((j['patients'] as List).first as Map).remove('name'),
        'missing "name"'));

    test('more than one of you', () => refuses((j) {
          for (final p in j['patients'] as List) {
            (p as Map)['self'] = true;
          }
        }, 'More than one person'));

    test('a time without an offset', () => refuses(
        (j) => ((firstMed(j)['doses'] as List).first as Map)['givenAt'] = '2026-06-10T08:00:00',
        'time zone'));

    test('a duplicated id', () => refuses(
        (j) => ((firstMed(j)['doses'] as List).first as Map)['id'] = 'sample-alex',
        'more than once'));

    test('a correction of a dose that isn\'t there', () => refuses((j) {
          final amox = ((j['patients'] as List).first['medications'] as List)
              .firstWhere((m) => m['id'] == 'sample-amox') as Map;
          (amox['doses'] as List).removeWhere((d) => d['id'] == 'sample-d2');
        }, 'isn\'t in its history'));

    test('corrections in a circle', () => refuses((j) {
          final amox = ((j['patients'] as List).first['medications'] as List)
              .firstWhere((m) => m['id'] == 'sample-amox') as Map;
          (amox['doses'] as List)
              .firstWhere((d) => d['id'] == 'sample-d2')['corrects'] = 'sample-d3';
        }, 'circle'));

    test('an unknown schedule', () =>
        refuses((j) => (firstMed(j)['schedule'] as Map)['type'] = 'weekly', 'unknown schedule'));

    test('a bad clock time', () => refuses((j) {
          final drops = ((j['patients'] as List).first['medications'] as List)
              .firstWhere((m) => m['id'] == 'sample-drops') as Map;
          (drops['schedule'] as Map)['times'] = ['8am'];
        }, 'HH:mm'));

    test('a taper by doses with a step in the middle that never ends', () => refuses(
        (j) => firstMed(j)['schedule'] = {
              'type': 'taperByDoses',
              'steps': [
                {'everyMinutes': 1440},
                {'doses': 2, 'everyMinutes': 2160},
              ],
            },
        'doses'));
    test('a taper by doses with a step of no doses', () => refuses(
        (j) => firstMed(j)['schedule'] = {
              'type': 'taperByDoses',
              'steps': [
                {'doses': 0, 'everyMinutes': 1440},
              ],
            },
        'doses'));
    test('a zero interval', () =>
        refuses((j) => (firstMed(j)['schedule'] as Map)['everyMinutes'] = 0, 'impossible'));

    test('a course that is both a date and doses', () => refuses(
        (j) => firstMed(j)['course'] = {'lastDay': '2026-06-14', 'doses': 3},
        'not both'));

    test('a course of no doses', () =>
        refuses((j) => firstMed(j)['course'] = {'doses': 0}, 'impossible'));

    test('an empty name', () =>
        refuses((j) => (j['patients'] as List).first['name'] = '  ', 'empty "name"'));
  });
}
