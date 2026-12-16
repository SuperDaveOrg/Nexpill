import 'dart:convert';

import 'package:nexpill/data/backup_writer.dart';
import 'package:nexpill/models/care_snapshot.dart';
import 'package:nexpill/domain/dates.dart';
import 'package:nexpill/domain/wording.dart';
import 'package:nexpill/models/dose_event.dart';
import 'package:nexpill/models/medication.dart';
import 'package:nexpill/models/patient.dart';
import 'package:nexpill/models/refill.dart';

export 'package:nexpill/data/backup_writer.dart';

/// A file that can't be restored, with a reason fit to show the user.
class BackupFormatException implements Exception {
  const BackupFormatException(this.message);

  final String message;

  @override
  String toString() => 'BackupFormatException: $message';
}

/// Reads a backup, checking all of it before returning anything: a file
/// that is wrong anywhere is refused whole, never half-restored.
CareSnapshot decodeBackup(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    throw BackupFormatException(strings.backupNotNexpill);
  }
  final root = _Reader(json, strings.backupWhereFile);
  final version = root.value<Object?>('nexpillBackup');
  if (version == null) {
    throw BackupFormatException(strings.backupNotNexpill);
  }
  if (version is! int || version > backupFormatVersion || version < 1) {
    throw BackupFormatException(strings.backupTooNew);
  }

  final ids = <String>{};
  final patients = <Patient>[];
  final medications = <Medication>[];
  final doses = <DoseEvent>[];
  final refills = <Refill>[];

  for (final p in root.list('patients')) {
    final patientId = p.id(ids);
    final isSelf = p.optionalBool('self') ?? false;
    if (isSelf && patients.any((other) => other.isSelf)) {
      throw BackupFormatException(strings.backupTwoOfYou);
    }
    // Only the phone's owner may have no name.
    final name =
        isSelf ? (p.optionalString('name') ?? '').trim() : p.string('name');
    patients.add(Patient(
      id: patientId,
      displayName: name,
      notes: p.optionalString('notes'),
      notificationsEnabled: p.optionalBool('notificationsEnabled') ?? true,
      isSelf: isSelf,
    ));

    for (final m in p.list('medications')) {
      final medId = m.id(ids);
      final schedule = _decodeSchedule(m.object('schedule'));
      final reminders = m.object('reminders');
      final inventory = m.object('inventory');
      medications.add(Medication(
        id: medId,
        patientId: patientId,
        name: m.string('name'),
        strengthText: m.optionalString('strength'),
        purpose: m.optionalString('purpose'),
        instructions: m.optionalString('instructions'),
        active: m.optionalBool('active') ?? true,
        defaultDoseText: m.string('defaultDose'),
        schedule: schedule,
        reminders: ReminderSettings(
          enabled: reminders.boolean('enabled'),
          earlyMinutes: reminders.minutes('earlyMinutes', allowZero: true),
          overdueRepeatMinutes: reminders.minutes('overdueRepeatMinutes'),
          alarm: reminders.optionalBool('alarm') ?? false,
        ),
        inventoryEnabled: inventory.boolean('enabled'),
        initialQuantity: inventory.optionalNumber('startingQuantity'),
        doseAmount: inventory.optionalNumber('perDose'),
        doseUnit: inventory.optionalString('unit'),
        lowSupplyThreshold: inventory.optionalNumber('lowAt'),
        course: _decodeCourse(m),
      ));

      for (final d in m.list('doses')) {
        final dose = DoseEvent(
          id: d.id(ids),
          medicationId: medId,
          givenAt: d.instant('givenAt'),
          doseText: d.optionalString('dose'),
          givenBy: d.optionalString('givenBy'),
          notes: d.optionalString('notes'),
          supersedesId: d.optionalString('corrects'),
          skipped: d.optionalBool('skipped') ?? false,
          countsFor: d.optionalInstant('countsFor'),
        );
        doses.add(dose);
      }
      _checkCorrections(
          doses.where((d) => d.medicationId == medId), m.string('name'));

      for (final r in m.optionalList('refills')) {
        refills.add(Refill(
          id: r.id(ids),
          medicationId: medId,
          refilledAt: r.instant('at'),
          amount: r.positiveNumber('amount'),
        ));
      }
    }
  }

  return CareSnapshot(
      patients: patients,
      medications: medications,
      doses: doses,
      refills: refills);
}

/// Every correction must replace a dose of the same medication, and
/// following corrections back must end at an original dose.
void _checkCorrections(Iterable<DoseEvent> doses, String medicationName) {
  final byId = {for (final d in doses) d.id: d};
  for (final d in byId.values) {
    final seen = <String>{d.id};
    for (var c = d; c.supersedesId != null;) {
      final target = byId[c.supersedesId];
      if (target == null) {
        throw BackupFormatException(
            strings.backupCorrectsMissing(medicationName));
      }
      if (!seen.add(target.id)) {
        throw BackupFormatException(
            strings.backupCorrectionsCircle(medicationName));
      }
      c = target;
    }
  }
}

CourseEnd? _decodeCourse(_Reader m) {
  final c = m.optionalObject('course');
  if (c == null) return null;
  return switch ((c.optionalDate('lastDay'), c.optionalCount('doses'))) {
    (final day?, null) => EndsAfterDay(day),
    (null, final doses?) => EndsAfterDoses(doses),
    _ => throw BackupFormatException(strings.backupCourseBoth(c.where)),
  };
}

MedicationSchedule _decodeSchedule(_Reader s) {
  return switch (s.string('type')) {
    'interval' => IntervalSchedule(s.minutes('everyMinutes')),
    'asNeeded' => PrnSchedule(s.minutes('minimumMinutes')),
    'fixedTimes' => FixedTimesSchedule([
        for (final t in s.nonEmpty(s.value<List<Object?>>('times'), 'times'))
          if (t is String && ClockTime.tryParse(t) != null)
            ClockTime.tryParse(t)!
          else
            throw BackupFormatException(strings.backupBadTime(s.where, '$t')),
      ], minimumGapMinutes: s.value<Object?>('minimumGapMinutes') == null
          ? null
          : s.minutes('minimumGapMinutes')),
    'taper' => TaperSchedule([
        for (final step in s.nonEmpty(s.list('steps'), 'steps'))
          TaperRule(
            startDate: step.date('from'),
            endDate: step.optionalDate('until'),
            intervalMinutes: step.minutes('everyMinutes'),
          ),
      ]),
    'taperByDoses' => _decodeDoseTaper(s),
    'once' => OnceSchedule(s.instant('at')),
    final type => throw BackupFormatException(
        strings.backupUnknownSchedule(s.where, type)),
  };
}

DoseTaperSchedule _decodeDoseTaper(_Reader s) {
  final steps = s.nonEmpty(s.list('steps'), 'steps');
  return DoseTaperSchedule(
    [
      for (final (i, step) in steps.indexed)
        DoseTaperStep(
          // Only the last step may be open-ended.
          doses: step.optionalCount('doses') ??
              (i < steps.length - 1 ? step.value<int>('doses') : null),
          intervalMinutes: step.minutes('everyMinutes'),
        ),
    ],
    dosesBefore: s.optionalCountFromZero('dosesBefore') ?? 0,
  );
}

/// Typed access to one JSON object, with errors that say where the problem
/// is.
class _Reader {
  _Reader(Object? json, this.where) {
    if (json is! Map<String, Object?>) {
      throw BackupFormatException(strings.backupWrongForm(where));
    }
    _json = json;
  }

  final String where;
  late final Map<String, Object?> _json;

  T value<T>(String key) {
    final v = _json[key];
    if (v is! T) {
      throw BackupFormatException(strings.backupMissing(where, key));
    }
    return v;
  }

  String string(String key) {
    final v = value<String>(key);
    if (v.trim().isEmpty) {
      throw BackupFormatException(strings.backupEmpty(where, key));
    }
    return v;
  }

  String? optionalString(String key) =>
      _json[key] == null ? null : value<String>(key);

  bool boolean(String key) => value<bool>(key);

  bool? optionalBool(String key) =>
      _json[key] == null ? null : value<bool>(key);

  double? optionalNumber(String key) =>
      _json[key] == null ? null : value<num>(key).toDouble();

  /// A number above zero, such as an amount added.
  double positiveNumber(String key) {
    final v = value<num>(key);
    if (v <= 0) {
      throw BackupFormatException(strings.backupImpossible(where, key, '$v'));
    }
    return v.toDouble();
  }

  int minutes(String key, {bool allowZero = false}) {
    final v = value<int>(key);
    if (v < (allowZero ? 0 : 1) || v > 60 * 24 * 365) {
      throw BackupFormatException(strings.backupImpossible(where, key, '$v'));
    }
    return v;
  }

  /// A positive whole number of things, such as doses.
  int? optionalCount(String key) {
    if (_json[key] == null) return null;
    final v = value<int>(key);
    if (v < 1 || v > 100000) {
      throw BackupFormatException(strings.backupImpossible(where, key, '$v'));
    }
    return v;
  }

  /// A whole number of things that may be none.
  int? optionalCountFromZero(String key) {
    if (_json[key] == null) return null;
    final v = value<int>(key);
    if (v < 0 || v > 100000) {
      throw BackupFormatException(strings.backupImpossible(where, key, '$v'));
    }
    return v;
  }

  DateTime date(String key) =>
      tryParseIsoDate(value<String>(key)) ??
      (throw BackupFormatException(strings.backupBadDate(where, key)));

  DateTime? optionalDate(String key) => _json[key] == null ? null : date(key);

  DateTime? optionalInstant(String key) =>
      _json[key] == null ? null : instant(key);

  /// An ISO 8601 instant, which must say its offset: a bare local time would
  /// mean different moments on different phones.
  DateTime instant(String key) {
    final s = value<String>(key);
    final parsed = DateTime.tryParse(s);
    final hasOffset = RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(s);
    if (parsed == null || !hasOffset) {
      throw BackupFormatException(strings.backupBadInstant(where, key));
    }
    return parsed.toUtc();
  }

  /// A new record id, which must be unique across the whole file.
  String id(Set<String> seen) {
    final id = string('id');
    if (!seen.add(id)) {
      throw BackupFormatException(strings.backupDuplicateId(id));
    }
    return id;
  }

  List<T> nonEmpty<T>(List<T> items, String key) => items.isEmpty
      ? throw BackupFormatException(strings.backupNone(where, key))
      : items;

  _Reader object(String key) => _Reader(_json[key], '$where, "$key"');

  _Reader? optionalObject(String key) => _json[key] == null ? null : object(key);

  List<_Reader> list(String key) {
    final items = value<List<Object?>>(key);
    return [
      for (final (i, item) in items.indexed)
        _Reader(item, _describe(key, i, item)),
    ];
  }

  List<_Reader> optionalList(String key) =>
      _json[key] == null ? const [] : list(key);

  String _describe(String key, int i, Object? item) {
    final name = item is Map ? item['name'] : null;
    return name is String ? '"$name"' : strings.backupWhereItem(where, key, i + 1);
  }
}
