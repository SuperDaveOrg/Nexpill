import 'package:nexpill/domain/dates.dart';
import 'package:nexpill/domain/wording.dart';
import 'package:nexpill/models/medication.dart';

enum ScheduleKind { interval, fixedTimes, prn, taper, once }

/// How long a medication runs: until stopped, through a last day, or for a
/// number of doses.
enum CourseKind { ongoing, lastDay, doses }

/// One taper step as it's being edited.
class TaperStepDraft {
  TaperStepDraft({required this.start, this.end, this.minutes = 8 * 60});

  DateTime start;
  DateTime? end;
  int minutes;
}

/// One step of a taper by doses as it's being edited. [doses] is as typed;
/// empty on the last step for one that carries on until stopped.
class DoseStepDraft {
  DoseStepDraft({this.doses = '', this.minutes = 8 * 60});

  String doses;
  int minutes;
}

/// The medication form's state: everything editable, kept for every
/// schedule type at once so switching type and back loses nothing. Plain
/// Dart, so its rules are tested without widgets.
class MedicationDraft {
  MedicationDraft.blank(this.patientId, DateTime today)
      : id = null,
        givenSoFar = 0,
        refilledSoFar = 0,
        courseLastDay = _aWeekFrom(today),
        onceAt = _nextHour(today),
        taperDosesBefore = null,
        taperSteps = [TaperStepDraft(start: dateOnly(today))],
        doseSteps = [DoseStepDraft()];

  /// [givenSoFar] is how many of [m]'s doses count, so a course can be set
  /// as the doses still to give, and a supply as how much is left, with
  /// [refilledSoFar] added by its refills.
  MedicationDraft.of(Medication m,
      {this.givenSoFar = 0, this.refilledSoFar = 0})
      : id = m.id,
        patientId = m.patientId,
        name = m.name,
        strength = m.strengthText ?? '',
        purpose = m.purpose ?? '',
        dose = m.defaultDoseText,
        instructions = m.instructions ?? '',
        active = m.active,
        remindersOn = m.reminders.enabled,
        earlyMinutes = m.reminders.earlyMinutes,
        overdueRepeatMinutes = m.reminders.overdueRepeatMinutes,
        alarm = m.reminders.alarm,
        trackSupply = m.inventoryEnabled,
        amountLeft = _left(m, givenSoFar, refilledSoFar),
        perDose = _num(m.doseAmount) ?? '1',
        unit = m.doseUnit ?? '',
        lowAt = _num(m.lowSupplyThreshold),
        remindersTouched = true,
        courseLastDay = switch (m.course) {
          EndsAfterDay(:final lastDay) => lastDay,
          _ => _aWeekFrom(DateTime.now()),
        },
        onceAt = switch (m.schedule) {
          OnceSchedule(:final at) => at.toLocal(),
          _ => _nextHour(DateTime.now()),
        },
        taperDosesBefore = switch (m.schedule) {
          DoseTaperSchedule(:final dosesBefore) => dosesBefore,
          _ => null,
        },
        taperSteps = [],
        doseSteps = [] {
    switch (m.course) {
      case EndsAfterDay():
        courseKind = CourseKind.lastDay;
      case EndsAfterDoses(:final doses):
        courseKind = CourseKind.doses;
        dosesLeft = '${doses - givenSoFar < 0 ? 0 : doses - givenSoFar}';
      case null:
        break;
    }
    switch (m.schedule) {
      case IntervalSchedule(:final intervalMinutes):
        kind = ScheduleKind.interval;
        everyMinutes = intervalMinutes;
      case FixedTimesSchedule(:final times, :final minimumGapMinutes):
        kind = ScheduleKind.fixedTimes;
        this.times = [...times]..sort();
        keepGap = minimumGapMinutes != null;
        gapMinutes = minimumGapMinutes ?? gapMinutes;
      case PrnSchedule(:final minimumIntervalMinutes):
        kind = ScheduleKind.prn;
        prnMinutes = minimumIntervalMinutes;
      case TaperSchedule(:final rules):
        kind = ScheduleKind.taper;
        taperSteps.addAll([
          for (final r in rules)
            TaperStepDraft(start: r.startDate, end: r.endDate, minutes: r.intervalMinutes),
        ]);
      case DoseTaperSchedule(:final steps):
        kind = ScheduleKind.taper;
        taperByDoses = true;
        doseSteps.addAll([
          for (final s in steps)
            DoseStepDraft(doses: '${s.doses ?? ''}', minutes: s.intervalMinutes),
        ]);
      case OnceSchedule():
        kind = ScheduleKind.once;
    }
    // Whichever kind of taper it isn't starts as a new one would.
    if (taperSteps.isEmpty) {
      taperSteps.add(TaperStepDraft(start: dateOnly(DateTime.now())));
    }
    if (doseSteps.isEmpty) doseSteps.add(DoseStepDraft());
  }

  final String? id;
  String patientId;

  String name = '';
  String strength = '';
  String purpose = '';
  String dose = strings.defaultDose;
  String instructions = '';
  bool active = true;

  ScheduleKind kind = ScheduleKind.interval;
  int everyMinutes = 4 * 60;
  List<ClockTime> times = [const ClockTime(8, 0)];

  /// Whether set times keep at least [gapMinutes] since the last dose,
  /// moving later after a late one. Off unless chosen.
  bool keepGap = false;
  int gapMinutes = 4 * 60;
  int prnMinutes = 4 * 60;
  final List<TaperStepDraft> taperSteps;

  /// Whether the taper's steps are numbers of doses ([doseSteps]) rather
  /// than dates ([taperSteps]).
  bool taperByDoses = false;
  final List<DoseStepDraft> doseSteps;

  /// For a taper by doses already saved: how many doses came before it. A
  /// taper newly set by doses starts counting from the doses given so far.
  final int? taperDosesBefore;

  /// When a single dose is due, on the phone's clock.
  DateTime onceAt;

  bool remindersOn = true;
  int earlyMinutes = 0;
  int overdueRepeatMinutes = ReminderSettings.defaultOverdueRepeatMinutes;
  bool alarm = false;

  /// Until the reminder switch is touched, it follows the schedule type's
  /// default: off for as-needed, on otherwise.
  bool remindersTouched = false;

  bool trackSupply = false;
  /// How much is left now. Saved as the starting quantity it implies, given
  /// the doses already counted and the refills.
  String? amountLeft;
  String perDose = '1';
  String unit = '';
  String? lowAt;

  CourseKind courseKind = CourseKind.ongoing;
  DateTime courseLastDay;

  /// For a course of doses: how many are still to give.
  String dosesLeft = '';

  /// Doses of this medication already given that count.
  final int givenSoFar;

  /// How much this medication's refills have added.
  final double refilledSoFar;

  bool get isNew => id == null;

  /// A taper's steps say when it ends, and a single dose ends with itself,
  /// so neither has a separate course.
  bool get courseAvailable =>
      kind != ScheduleKind.taper && kind != ScheduleKind.once;

  /// Alarm mode rings for scheduled doses only.
  bool get alarmAvailable =>
      kind == ScheduleKind.interval ||
      kind == ScheduleKind.fixedTimes ||
      kind == ScheduleKind.once;

  void setKind(ScheduleKind k) {
    kind = k;
    if (!remindersTouched) remindersOn = k != ScheduleKind.prn;
  }

  /// What's wrong, field by field; empty when it can be saved. With [self]
  /// it's worded for the phone's owner's own medication.
  Map<String, String> validate({bool self = false}) {
    final errors = <String, String>{};
    if (name.trim().isEmpty) errors['name'] = strings.errorName;
    if (dose.trim().isEmpty) errors['dose'] = strings.errorDose;
    switch (kind) {
      case ScheduleKind.interval when everyMinutes < 1:
        errors['schedule'] = strings.errorHowOften;
      case ScheduleKind.prn when prnMinutes < 1:
        errors['schedule'] = strings.errorShortestGap;
      case ScheduleKind.fixedTimes when times.isEmpty:
        errors['schedule'] = strings.errorAddTime;
      case ScheduleKind.fixedTimes when keepGap && gapMinutes < 1:
        errors['schedule'] = strings.errorShortestGap;
      case ScheduleKind.taper:
        final e = _taperError();
        if (e != null) errors['schedule'] = e;
      default:
        break;
    }
    if (courseAvailable && courseKind == CourseKind.doses) {
      final left = int.tryParse(dosesLeft.trim());
      // Once doses have been given, 0 left means the course is complete.
      if (left == null || left < (givenSoFar > 0 ? 0 : 1)) {
        errors['course'] = givenSoFar > 0
            ? DoseWords(self: self).errorDosesStillToGive
            : strings.errorCourseDoses;
      }
    }
    if (trackSupply) {
      final left = _parse(amountLeft);
      final each = _parse(perDose);
      if (left == null || left < 0) {
        errors['supply'] = strings.errorAmountLeft;
      } else if (each == null || each <= 0) {
        errors['supply'] = strings.errorPerDose;
      } else if (lowAt != null && lowAt!.trim().isNotEmpty && (_parse(lowAt) ?? -1) < 0) {
        errors['supply'] = strings.errorLowAt;
      }
    }
    return errors;
  }

  String? _taperError() {
    if (taperByDoses) {
      if (doseSteps.isEmpty) return strings.errorNoSteps;
      for (final (i, s) in doseSteps.indexed) {
        if (s.minutes < 1) return strings.errorStepInterval;
        final doses = int.tryParse(s.doses.trim());
        final open = s.doses.trim().isEmpty && i == doseSteps.length - 1;
        if (!open && (doses == null || doses < 1)) {
          return strings.errorStepDoses;
        }
      }
      return null;
    }
    if (taperSteps.isEmpty) return strings.errorNoSteps;
    final steps = [...taperSteps]..sort((a, b) => a.start.compareTo(b.start));
    for (final (i, s) in steps.indexed) {
      if (s.minutes < 1) return strings.errorStepInterval;
      if (s.end != null && !s.end!.isAfter(s.start)) {
        return strings.errorStepEnds;
      }
      if (i < steps.length - 1) {
        if (s.end == null) return strings.errorOpenEnded;
        if (s.end!.isAfter(steps[i + 1].start)) return strings.errorStepsOverlap;
      }
    }
    return null;
  }

  /// The medication to save, with [newId] used when it's new. Call only
  /// once [validate] is empty.
  Medication build(String Function() newId) {
    String? opt(String s) => s.trim().isEmpty ? null : s.trim();
    final steps = [...taperSteps]..sort((a, b) => a.start.compareTo(b.start));
    return Medication(
      id: id ?? newId(),
      patientId: patientId,
      name: name.trim(),
      strengthText: opt(strength),
      purpose: opt(purpose),
      instructions: opt(instructions),
      active: active,
      defaultDoseText: dose.trim(),
      schedule: switch (kind) {
        ScheduleKind.interval => IntervalSchedule(everyMinutes),
        ScheduleKind.fixedTimes => FixedTimesSchedule(
            times.toSet().toList()..sort(),
            minimumGapMinutes: keepGap ? gapMinutes : null),
        ScheduleKind.prn => PrnSchedule(prnMinutes),
        ScheduleKind.taper when taperByDoses => DoseTaperSchedule(
            [
              for (final s in doseSteps)
                DoseTaperStep(
                    doses: int.tryParse(s.doses.trim()),
                    intervalMinutes: s.minutes),
            ],
            dosesBefore: taperDosesBefore ?? givenSoFar,
          ),
        ScheduleKind.taper => TaperSchedule([
            for (final s in steps)
              TaperRule(
                  startDate: dateOnly(s.start),
                  endDate: s.end == null ? null : dateOnly(s.end!),
                  intervalMinutes: s.minutes),
          ]),
        ScheduleKind.once => OnceSchedule(onceAt),
      },
      reminders: ReminderSettings(
        enabled: remindersOn,
        earlyMinutes: kind == ScheduleKind.prn ? 0 : earlyMinutes,
        overdueRepeatMinutes: overdueRepeatMinutes,
        alarm: alarmAvailable && alarm,
      ),
      inventoryEnabled: trackSupply,
      initialQuantity: trackSupply
          ? _parse(amountLeft)! + givenSoFar * _parse(perDose)! - refilledSoFar
          : null,
      doseAmount: trackSupply ? _parse(perDose) : null,
      doseUnit: trackSupply ? opt(unit) : null,
      lowSupplyThreshold: trackSupply ? _parse(lowAt) : null,
      course: !courseAvailable
          ? null
          : switch (courseKind) {
              CourseKind.ongoing => null,
              CourseKind.lastDay => EndsAfterDay(dateOnly(courseLastDay)),
              CourseKind.doses =>
                EndsAfterDoses(givenSoFar + int.parse(dosesLeft.trim())),
            },
    );
  }

  /// The last day of a week's course starting on [today]: a calendar day,
  /// so a daylight-saving change can't shift it.
  static DateTime _aWeekFrom(DateTime today) =>
      DateTime(today.year, today.month, today.day + 6);

  /// The start of the hour after [now]: a sensible first guess for a single
  /// dose.
  static DateTime _nextHour(DateTime now) =>
      DateTime(now.year, now.month, now.day, now.hour + 1);

  static double? _parse(String? s) =>
      s == null ? null : double.tryParse(s.trim().replaceAll(',', '.'));

  static String? _num(double? q) => q == null ? null : quantityText(q);

  /// What [m]'s card says is left: never below zero.
  static String? _left(Medication m, int givenSoFar, double refilledSoFar) {
    final start = m.initialQuantity;
    if (start == null) return null;
    final left = start + refilledSoFar - givenSoFar * (m.doseAmount ?? 0);
    return quantityText(left < 0 ? 0 : left);
  }
}
