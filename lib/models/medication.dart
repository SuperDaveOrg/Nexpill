import 'package:nexpill/domain/dates.dart';

/// A medication one patient takes, and how its doses are timed.
class Medication {
  const Medication({
    required this.id,
    required this.patientId,
    required this.name,
    required this.defaultDoseText,
    required this.schedule,
    required this.reminders,
    this.strengthText,
    this.purpose,
    this.instructions,
    this.active = true,
    this.inventoryEnabled = false,
    this.initialQuantity,
    this.doseAmount,
    this.doseUnit,
    this.lowSupplyThreshold,
    this.course,
  });

  final String id;
  final String patientId;
  final String name;
  final String? strengthText;

  /// What it's for, in the caregiver's words, e.g. "blood pressure".
  final String? purpose;
  final String? instructions;

  /// Inactive medications stay in history but never remind.
  final bool active;
  final String defaultDoseText;
  final MedicationSchedule schedule;

  /// Always set: a new medication starts from [ReminderSettings.defaultsFor],
  /// so what's stored is what the caregiver saw in the form.
  final ReminderSettings reminders;

  final bool inventoryEnabled;
  final double? initialQuantity;

  /// How much of [initialQuantity] one dose uses, in [doseUnit].
  final double? doseAmount;
  final String? doseUnit;
  final double? lowSupplyThreshold;

  /// When the course ends on its own, so its reminders stop without anyone
  /// having to stop it; null for one that carries on until stopped.
  final CourseEnd? course;

  /// Every field but [course], which is kept as it is.
  Medication copyWith({
    String? name,
    String? strengthText,
    String? purpose,
    String? instructions,
    bool? active,
    String? defaultDoseText,
    MedicationSchedule? schedule,
    ReminderSettings? reminders,
    bool? inventoryEnabled,
    double? initialQuantity,
    double? doseAmount,
    String? doseUnit,
    double? lowSupplyThreshold,
  }) =>
      Medication(
        id: id,
        patientId: patientId,
        name: name ?? this.name,
        strengthText: strengthText ?? this.strengthText,
        purpose: purpose ?? this.purpose,
        instructions: instructions ?? this.instructions,
        active: active ?? this.active,
        defaultDoseText: defaultDoseText ?? this.defaultDoseText,
        schedule: schedule ?? this.schedule,
        reminders: reminders ?? this.reminders,
        inventoryEnabled: inventoryEnabled ?? this.inventoryEnabled,
        initialQuantity: initialQuantity ?? this.initialQuantity,
        doseAmount: doseAmount ?? this.doseAmount,
        doseUnit: doseUnit ?? this.doseUnit,
        lowSupplyThreshold: lowSupplyThreshold ?? this.lowSupplyThreshold,
        course: course,
      );

  /// The `medications` row. A taper by dates keeps its steps in their own
  /// table; see [TaperRule.toRow].
  Map<String, Object?> toRow() => {
        'id': id,
        'patient_id': patientId,
        'name': name,
        'strength_text': strengthText,
        'purpose': purpose,
        'instructions': instructions,
        'active': active ? 1 : 0,
        'default_dose_text': defaultDoseText,
        'schedule_type': schedule.typeName,
        'interval_minutes': switch (schedule) {
          IntervalSchedule(:final intervalMinutes) => intervalMinutes,
          PrnSchedule(:final minimumIntervalMinutes) => minimumIntervalMinutes,
          FixedTimesSchedule(:final minimumGapMinutes) => minimumGapMinutes,
          _ => null,
        },
        'times_of_day': switch (schedule) {
          FixedTimesSchedule(:final times) => times.join(','),
          _ => null,
        },
        'dose_taper_steps': switch (schedule) {
          DoseTaperSchedule(:final steps) => steps.join(','),
          _ => null,
        },
        'dose_taper_doses_before': switch (schedule) {
          DoseTaperSchedule(:final dosesBefore) => dosesBefore,
          _ => null,
        },
        'once_at': switch (schedule) {
          OnceSchedule(:final at) => at.toUtc().millisecondsSinceEpoch,
          _ => null,
        },
        'reminders_enabled': reminders.enabled ? 1 : 0,
        'early_reminder_minutes': reminders.earlyMinutes,
        'overdue_repeat_minutes': reminders.overdueRepeatMinutes,
        'alarm_enabled': reminders.alarm ? 1 : 0,
        'inventory_enabled': inventoryEnabled ? 1 : 0,
        'initial_quantity': initialQuantity,
        'dose_amount': doseAmount,
        'dose_unit': doseUnit,
        'low_supply_threshold': lowSupplyThreshold,
        'course_last_day': switch (course) {
          EndsAfterDay(:final lastDay) => isoDate(lastDay),
          _ => null,
        },
        'course_doses': switch (course) {
          EndsAfterDoses(:final doses) => doses,
          _ => null,
        },
      };

  factory Medication.fromRow(
    Map<String, Object?> row, {
    List<TaperRule> taperRules = const [],
  }) {
    final type = row['schedule_type'] as String;
    final minutes = row['interval_minutes'] as int?;
    return Medication(
      id: row['id'] as String,
      patientId: row['patient_id'] as String,
      name: row['name'] as String,
      strengthText: row['strength_text'] as String?,
      purpose: row['purpose'] as String?,
      instructions: row['instructions'] as String?,
      active: row['active'] == 1,
      defaultDoseText: row['default_dose_text'] as String,
      schedule: switch (type) {
        IntervalSchedule.name => IntervalSchedule(minutes!),
        PrnSchedule.name => PrnSchedule(minutes!),
        FixedTimesSchedule.name => FixedTimesSchedule([
            for (final t in (row['times_of_day'] as String).split(','))
              if (t.isNotEmpty) ClockTime.tryParse(t)!,
          ], minimumGapMinutes: minutes),
        TaperSchedule.name => TaperSchedule(taperRules),
        DoseTaperSchedule.name => DoseTaperSchedule(
            [
              for (final s in (row['dose_taper_steps'] as String).split(','))
                if (s.isNotEmpty) DoseTaperStep.parse(s),
            ],
            dosesBefore: row['dose_taper_doses_before'] as int? ?? 0,
          ),
        OnceSchedule.name => OnceSchedule(DateTime.fromMillisecondsSinceEpoch(
            row['once_at'] as int,
            isUtc: true)),
        _ => throw StateError('unknown schedule type $type'),
      },
      reminders: ReminderSettings(
        enabled: row['reminders_enabled'] == 1,
        earlyMinutes: row['early_reminder_minutes'] as int,
        overdueRepeatMinutes: row['overdue_repeat_minutes'] as int,
        alarm: row['alarm_enabled'] == 1,
      ),
      inventoryEnabled: row['inventory_enabled'] == 1,
      initialQuantity: (row['initial_quantity'] as num?)?.toDouble(),
      doseAmount: (row['dose_amount'] as num?)?.toDouble(),
      doseUnit: row['dose_unit'] as String?,
      lowSupplyThreshold: (row['low_supply_threshold'] as num?)?.toDouble(),
      course: switch ((row['course_last_day'], row['course_doses'])) {
        (final String day, _) => EndsAfterDay(tryParseIsoDate(day)!),
        (_, final int doses) => EndsAfterDoses(doses),
        _ => null,
      },
    );
  }
}

/// How a course of a medication ends by itself.
sealed class CourseEnd {
  const CourseEnd();
}

/// Given through [lastDay], a calendar day: the course finishes at local
/// midnight at the end of it.
class EndsAfterDay extends CourseEnd {
  const EndsAfterDay(this.lastDay);
  final DateTime lastDay;
}

/// Finished once [doses] doses have been given, counting all the
/// medication's history: a correction counts in place of what it replaced,
/// not as another dose.
class EndsAfterDoses extends CourseEnd {
  const EndsAfterDoses(this.doses);
  final int doses;
}

/// Per-medication reminder preferences. There is no "unset": see
/// [defaultsFor].
class ReminderSettings {
  const ReminderSettings({
    required this.enabled,
    this.earlyMinutes = 0,
    this.overdueRepeatMinutes = defaultOverdueRepeatMinutes,
    this.alarm = false,
  });

  /// What a new medication starts with: reminders on for scheduled doses,
  /// off for as-needed ones, which have nothing to be late for.
  factory ReminderSettings.defaultsFor(MedicationSchedule schedule) =>
      ReminderSettings(enabled: schedule is! PrnSchedule);

  static const defaultOverdueRepeatMinutes = 30;

  /// The early heads-up choices offered, in minutes; 0 is none.
  static const earlyChoices = [0, 10, 15];

  final bool enabled;

  /// A heads-up this many minutes before the dose is due; 0 for none.
  final int earlyMinutes;

  /// How often an overdue reminder repeats.
  final int overdueRepeatMinutes;

  /// Ring like an alarm when due, rather than a plain notification. Offered
  /// for interval and fixed-time schedules.
  final bool alarm;

  ReminderSettings copyWith({
    bool? enabled,
    int? earlyMinutes,
    int? overdueRepeatMinutes,
    bool? alarm,
  }) =>
      ReminderSettings(
        enabled: enabled ?? this.enabled,
        earlyMinutes: earlyMinutes ?? this.earlyMinutes,
        overdueRepeatMinutes: overdueRepeatMinutes ?? this.overdueRepeatMinutes,
        alarm: alarm ?? this.alarm,
      );
}

/// How a medication's doses are timed.
sealed class MedicationSchedule {
  const MedicationSchedule();

  /// The name stored in the database and backups.
  String get typeName;
}

/// Every [intervalMinutes] after the last dose. Intervals like 4h 45m are
/// normal, so this is minutes rather than hours.
class IntervalSchedule extends MedicationSchedule {
  const IntervalSchedule(this.intervalMinutes);
  final int intervalMinutes;

  static const name = 'interval';
  @override
  String get typeName => name;
}

/// At the same times on the clock every day.
class FixedTimesSchedule extends MedicationSchedule {
  const FixedTimesSchedule(this.times, {this.minimumGapMinutes});
  final List<ClockTime> times;

  /// If set, a dose is never due sooner than this many minutes after the
  /// last one given: a set time after a late dose moves later to keep the
  /// gap. Null, the default, keeps every time where it is. Stored in the
  /// row's `interval_minutes`, which set times otherwise leave empty.
  final int? minimumGapMinutes;

  static const name = 'fixed_times';
  @override
  String get typeName => name;
}

/// As needed, with at least [minimumIntervalMinutes] between doses. Never
/// "due" or "overdue": only available or not yet.
class PrnSchedule extends MedicationSchedule {
  const PrnSchedule(this.minimumIntervalMinutes);
  final int minimumIntervalMinutes;

  static const name = 'prn';
  @override
  String get typeName => name;
}

/// An interval that changes by date, as when a dose is stepped down.
class TaperSchedule extends MedicationSchedule {
  const TaperSchedule(this.rules);
  final List<TaperRule> rules;

  static const name = 'taper';
  @override
  String get typeName => name;
}

/// An interval that changes after a number of doses, as when a dose is
/// stepped down "every 24 hours for 5 doses, then every 36 hours". No dates:
/// a step ends with the dose that completes it, whenever that's given.
///
/// Doses count as for a course: those given and still standing, so a
/// correction counts in place of what it replaced and a skipped dose
/// doesn't count. The first [dosesBefore] of the medication's doses, in
/// order of time, came before the taper and aren't part of it.
class DoseTaperSchedule extends MedicationSchedule {
  const DoseTaperSchedule(this.steps, {this.dosesBefore = 0});

  /// In the order they run. Only the last may be open-ended.
  final List<DoseTaperStep> steps;

  /// How many doses the medication had been given when the taper was set,
  /// which it doesn't count.
  final int dosesBefore;

  /// Doses in the whole taper, or null if its last step is open-ended (or
  /// it has no steps) and it carries on until stopped.
  int? get totalDoses {
    if (steps.isEmpty) return null;
    var total = 0;
    for (final s in steps) {
      if (s.doses == null) return null;
      total += s.doses!;
    }
    return total;
  }

  static const name = 'taper_doses';
  @override
  String get typeName => name;
}

/// One step of a taper by doses: [doses] of them, each [intervalMinutes]
/// after the dose before. Without [doses] it's open-ended.
class DoseTaperStep {
  const DoseTaperStep({this.doses, required this.intervalMinutes});

  final int? doses;
  final int intervalMinutes;

  /// As stored in the `medications` row: "5:1440", or ":2880" open-ended.
  @override
  String toString() => '${doses ?? ''}:$intervalMinutes';

  factory DoseTaperStep.parse(String stored) {
    final [doses, minutes] = stored.split(':');
    return DoseTaperStep(
        doses: doses.isEmpty ? null : int.parse(doses),
        intervalMinutes: int.parse(minutes));
  }
}

/// A single dose at [at], an instant, and then nothing more: finished once
/// it's given or skipped.
class OnceSchedule extends MedicationSchedule {
  const OnceSchedule(this.at);
  final DateTime at;

  static const name = 'once';
  @override
  String get typeName => name;
}

/// One step of a taper: [intervalMinutes] from [startDate] until the day
/// before [endDate]. Both are calendar days; an open-ended step has no end.
class TaperRule {
  const TaperRule({
    required this.startDate,
    this.endDate,
    required this.intervalMinutes,
  });

  final DateTime startDate;
  final DateTime? endDate;
  final int intervalMinutes;

  Map<String, Object?> toRow(String medicationId, int position) => {
        'medication_id': medicationId,
        'position': position,
        'start_date': isoDate(startDate),
        'end_date': endDate == null ? null : isoDate(endDate!),
        'interval_minutes': intervalMinutes,
      };

  factory TaperRule.fromRow(Map<String, Object?> row) => TaperRule(
        startDate: tryParseIsoDate(row['start_date'] as String)!,
        endDate: row['end_date'] == null
            ? null
            : tryParseIsoDate(row['end_date'] as String)!,
        intervalMinutes: row['interval_minutes'] as int,
      );
}
