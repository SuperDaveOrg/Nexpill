import 'package:flutter/material.dart';

import 'package:nexpill/domain/dose_history.dart';
import 'package:nexpill/domain/inventory.dart';
import 'package:nexpill/domain/scheduling.dart';
import 'package:nexpill/domain/status.dart';
import 'package:nexpill/domain/wording.dart';
import 'package:nexpill/models/medication.dart';
import 'package:nexpill/models/patient.dart';
import 'package:nexpill/services/preferences.dart';
import 'package:nexpill/ui/care_store.dart';
import 'package:nexpill/ui/everyone_screen.dart';
import 'package:nexpill/ui/forecast_screen.dart';
import 'package:nexpill/ui/give_dose_sheet.dart';
import 'package:nexpill/ui/history_screen.dart';
import 'package:nexpill/ui/language.dart';
import 'package:nexpill/ui/layout.dart';
import 'package:nexpill/ui/medication_card.dart';
import 'package:nexpill/ui/medication_editor.dart';
import 'package:nexpill/ui/patients_screen.dart';
import 'package:nexpill/ui/refill_dialog.dart';
import 'package:nexpill/ui/settings_screen.dart';

/// The home screen: one patient's medications, what needs doing first at
/// the top, each with a button to give it. Caring for more than one person,
/// it starts on [EveryoneScreen], and back from a person returns there.
class CareScreen extends StatefulWidget {
  const CareScreen({
    super.key,
    required this.store,
    required this.patientId,
    required this.onSelectPatient,
    required this.onShowEveryone,
  });

  final CareStore store;

  /// Whose medications are on screen; null for everyone.
  final String? patientId;
  final ValueChanged<String> onSelectPatient;
  final VoidCallback onShowEveryone;

  @override
  State<CareScreen> createState() => _CareScreenState();
}

class _CareScreenState extends State<CareScreen> with WidgetsBindingObserver {
  bool _notificationsAllowed = true;

  CareStore get _store => widget.store;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkNotifications();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkNotifications();
  }

  Future<void> _checkNotifications() async {
    final allowed = await _store.notifications.notificationsAllowed();
    if (mounted) setState(() => _notificationsAllowed = allowed);
  }

  void _push(Widget screen) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => screen));

  Future<void> _give(Patient patient, Medication m) async {
    // Whether it's early is judged from the doses actually given: a skip
    // moves the schedule on, but giving the dose after all isn't early.
    final given = [for (final d in _store.care.doses) if (!d.skipped) d];
    final status = computeMedicationStatus(m, given, _store.now);
    if (!await confirmEarlyDose(context, m, status, _store.now,
        self: patient.isSelf)) {
      return;
    }
    if (!mounted) return;
    final entry = await showGiveDoseSheet(context,
        medication: m, self: patient.isSelf, doses: _store.care.doses);
    if (entry == null) return;
    // Their own dose asks for no name, and mustn't forget the one in use
    // for everyone else's.
    if (!patient.isSelf) await Preferences.setLastGivenBy(entry.givenBy);
    final dose = await _store.change((repo) => repo.logDose(
          m.id,
          givenAt: entry.givenAt,
          doseText: entry.doseText,
          givenBy: entry.givenBy,
          notes: entry.notes,
          countsFor: entry.countsFor,
        ));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(context.l
          .doseLogged(m.name, whenText(dose.givenAt, DateTime.now()))),
      persist: false,
      action: SnackBarAction(
        label: context.l.undo,
        onPressed: () => _store.change((repo) => repo.deleteDose(dose.id)),
      ),
    ));
  }

  /// Skips in a row after which Skip offers to turn the reminders off.
  static const _skipsBeforeOfferingQuiet = 3;

  /// Logs the dose due at [dueAt] as skipped, so the medication moves on as
  /// if it had been given on time. After several in a row, offers to turn
  /// its reminders off rather than undo; it stays on the list either way.
  Future<void> _skip(Medication m, DateTime dueAt) async {
    final skip = await _store.change((repo) => repo.skipDose(m.id, dueAt));
    if (!mounted) return;
    final inARow = skipsInARow(m.id, _store.care.doses);
    final offerQuiet = m.reminders.enabled && inARow >= _skipsBeforeOfferingQuiet;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(offerQuiet
          ? context.l.skippedInARow(m.name, inARow)
          : context.l.medicationSkipped(m.name, skippedText(dueAt))),
      // Long enough to read and decide, for the offer.
      duration: offerQuiet ? const Duration(seconds: 10) : const Duration(seconds: 4),
      persist: false,
      action: offerQuiet
          ? SnackBarAction(
              label: context.l.remindersOffShort, onPressed: () => _quiet(m))
          : SnackBarAction(
              label: context.l.undo,
              onPressed: () => _store.change((repo) => repo.deleteDose(skip.id)),
            ),
    ));
  }

  /// Turns [m]'s reminders off, keeping it on the list to give when wanted.
  Future<void> _quiet(Medication m) async {
    await _store.change((repo) => repo.saveMedication(
        m.copyWith(reminders: m.reminders.copyWith(enabled: false))));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(context.l.remindersOffFor(m.name)),
      persist: false,
      action: SnackBarAction(
        label: context.l.undo,
        onPressed: () => _store.change((repo) => repo.saveMedication(m)),
      ),
    ));
  }

  /// Logs a new pack added to [m]'s supply, kept in its history. Its doses
  /// and schedule are untouched.
  Future<void> _refill(Medication m) async {
    final care = _store.care;
    final amount = await showRefillDialog(context,
        medication: m,
        inventory: computeInventoryStatus(m, care.doses, care.refills));
    if (amount == null) return;
    final ready = withShortfallCleared(m, care.doses, care.refills);
    final refill = await _store.change((repo) async {
      if (!identical(ready, m)) await repo.saveMedication(ready);
      return repo.logRefill(m.id, amount);
    });
    if (!mounted) return;
    final after = _store.care;
    final left = computeInventoryStatus(
            after.medication(m.id) ?? ready, after.doses, after.refills)
        .remaining!;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(context.l
          .refilled(m.name, MedicationCard.leftText(context, left, m.doseUnit))),
      persist: false,
      action: SnackBarAction(
        label: context.l.undo,
        onPressed: () => _store.change((repo) async {
          await repo.deleteRefill(refill.id);
          if (!identical(ready, m)) await repo.saveMedication(m);
        }),
      ),
    ));
  }

  Future<void> _action(Patient patient, Medication m, CardAction action) async {
    switch (action) {
      case CardAction.edit:
        _push(MedicationEditor(store: _store, patient: patient, existing: m));
      case CardAction.history:
        _push(HistoryScreen(store: _store, patient: patient, medicationId: m.id));
      case CardAction.refill:
        await _refill(m);
      case CardAction.stop:
        await _store.change((repo) => repo.setMedicationActive(m.id, false));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(context.l.medicationStopped(m.name)),
          persist: false,
          action: SnackBarAction(
            label: context.l.undo,
            onPressed: () =>
                _store.change((repo) => repo.setMedicationActive(m.id, true)),
          ),
        ));
      case CardAction.resume:
        await _store.change((repo) => repo.setMedicationActive(m.id, true));
    }
  }

  Future<void> _switchPatient(Patient current) async {
    final choice = await showModalBottomSheet<Object>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final p in _store.care.patients)
            ListTile(
              leading: Icon(p.id == current.id
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off),
              title: Text(personName(p)),
              onTap: () => Navigator.pop(context, p),
            ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.person_add_alt),
            title: Text(context.l.addSomeone),
            onTap: () => Navigator.pop(context, 'add'),
          ),
          ListTile(
            leading: const Icon(Icons.people_outline),
            title: Text(context.l.managePeople),
            onTap: () => Navigator.pop(context, 'manage'),
          ),
        ]),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case Patient p:
        widget.onSelectPatient(p.id);
      case 'add':
        final p = await addPatient(context, _store);
        if (p != null) widget.onSelectPatient(p.id);
      case 'manage':
        _push(PatientsScreen(store: _store, onOpen: widget.onSelectPatient));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        if (!_store.loaded) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        final patients = _store.care.patients;
        if (patients.isEmpty) return _Welcome(store: _store, onAdded: widget.onSelectPatient);
        if (patients.length == 1) return _patientView(context, patients.single);
        final patient =
            patients.where((p) => p.id == widget.patientId).firstOrNull;
        if (patient == null) {
          return EveryoneScreen(store: _store, onOpen: widget.onSelectPatient);
        }
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) widget.onShowEveryone();
          },
          child: _patientView(context, patient, backToEveryone: true),
        );
      },
    );
  }

  Widget _patientView(BuildContext context, Patient patient,
      {bool backToEveryone = false}) {
    final theme = Theme.of(context);
    final care = _store.care;
    final now = _store.now;
    final meds = care.medicationsFor(patient.id);
    final taking = [
      for (final m in meds)
        if (m.active) (m, computeMedicationStatus(m, care.doses, now)),
    ];
    // A finished course or taper has nothing more to give, so it goes below
    // with the stopped ones.
    final active = [
      for (final e in taking)
        if (e.$2.label != MedicationStatusLabel.finished) e,
    ]..sort((a, b) => compareByUrgency(a.$2, b.$2));
    final finished = [
      for (final (m, status) in taking)
        if (status.label == MedicationStatusLabel.finished) m,
    ];
    final stopped = [for (final m in meds) if (!m.active) m];
    final ended = finished.length + stopped.length;
    final wantsReminders = patient.notificationsEnabled &&
        active.any((e) => e.$1.reminders.enabled);

    return Scaffold(
      appBar: AppBar(
        leading: backToEveryone
            ? BackButton(onPressed: widget.onShowEveryone)
            : null,
        title: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _switchPatient(patient),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(child: Text(personName(patient), overflow: TextOverflow.ellipsis)),
              const Icon(Icons.expand_more),
            ]),
          ),
        ),
        actions: [
          IconButton(
            tooltip: context.l.comingUp,
            icon: const Icon(Icons.event_note_outlined),
            onPressed: () =>
                _push(ForecastScreen(store: _store, patient: patient)),
          ),
          IconButton(
            tooltip: context.l.doseHistory,
            icon: const Icon(Icons.history),
            onPressed: () => _push(HistoryScreen(store: _store, patient: patient)),
          ),
          IconButton(
            tooltip: context.l.settings,
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => _push(SettingsScreen(
                store: _store, onSelectPatient: widget.onSelectPatient)),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _push(MedicationEditor(store: _store, patient: patient)),
        icon: const Icon(Icons.add),
        label: Text(context.l.addMedication),
      ),
      body: RefreshIndicator(
        onRefresh: _store.refresh,
        child: ListView(
          padding: readablePadding(context,
              base: const EdgeInsets.fromLTRB(16, 4, 16, 96)),
          children: [
            if (wantsReminders && !_notificationsAllowed)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Card(
                  child: ListTile(
                    leading: Icon(Icons.notifications_off_outlined,
                        color: theme.colorScheme.error),
                    title: Text(context.l.remindersAreOff),
                    subtitle: Text(context.l.allowNotificationsHint),
                    trailing: FilledButton(
                      onPressed: () async {
                        await _store.notifications.requestPermission();
                        await _checkNotifications();
                      },
                      child: Text(context.l.allow),
                    ),
                  ),
                ),
              ),
            if (!patient.notificationsEnabled && active.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12, left: 8),
                child: Text(context.l.remindersAreOffFor(personInSentence(patient)),
                    style: theme.textTheme.bodySmall),
              ),
            if (active.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 64),
                child: Column(children: [
                  Icon(Icons.medication_outlined,
                      size: 48, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(height: 12),
                  Text(
                      meds.isEmpty
                          ? context.l.noMedicationsYet
                          : DoseWords.of(patient).nothingToGiveNow,
                      style: theme.textTheme.titleLarge),
                  const SizedBox(height: 6),
                  Text(
                    switch ((meds.isEmpty, patient.isSelf)) {
                      (true, true) => context.l.addYourFirst,
                      (true, false) => context.l.addPersonsFirst(patient.displayName),
                      (false, true) => context.l.allEndedForYou,
                      (false, false) =>
                        context.l.allEndedForPerson(patient.displayName),
                    },
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    icon: const Icon(Icons.add),
                    label: Text(context.l.addAMedication),
                    onPressed: () =>
                        _push(MedicationEditor(store: _store, patient: patient)),
                  ),
                ]),
              ),
            for (final (m, status) in active) ...[
              MedicationCard(
                medication: m,
                status: status,
                inventory: computeInventoryStatus(m, care.doses, care.refills),
                course: courseShortText(m, care.doses),
                taper: switch (m.schedule) {
                  final DoseTaperSchedule t =>
                    doseTaperPosition(t, m.id, care.doses),
                  _ => null,
                },
                now: now,
                forSelf: patient.isSelf,
                lastGivenBy: latestDose(m.id, care.doses)?.givenBy,
                onGive: () => _give(patient, m),
                // The dose due now, or the next one before it's due; a set
                // time moved later to keep a gap is skipped as that time.
                onSkip: m.schedule is PrnSchedule
                    ? null
                    : () => _skip(m, status.schedule.scheduledAt),
                onAction: (a) => _action(patient, m, a),
              ),
              const SizedBox(height: 12),
            ],
            if (active.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.add),
                  label: Text(patient.isSelf
                      ? context.l.addAnotherMedication
                      : context.l.addMedicationFor(patient.displayName)),
                  onPressed: () =>
                      _push(MedicationEditor(store: _store, patient: patient)),
                ),
              ),
            if (ended > 0)
              Theme(
                data: theme.copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  title: Text(
                      finished.isEmpty
                          ? context.l.endedStopped(ended)
                          : stopped.isEmpty
                              ? context.l.endedFinished(ended)
                              : context.l.endedBoth(ended),
                      style: theme.textTheme.titleSmall),
                  children: [
                    // Tapping one opens it, to set a longer course.
                    for (final m in finished)
                      ListTile(
                        title: Text(m.name),
                        subtitle: Text(finishedText(m, self: patient.isSelf)),
                        onTap: () => _push(MedicationEditor(
                            store: _store, patient: patient, existing: m)),
                      ),
                    for (final m in stopped)
                      ListTile(
                        title: Text(m.name),
                        subtitle: Text(scheduleText(m.schedule)),
                        onTap: () => _push(MedicationEditor(
                            store: _store, patient: patient, existing: m)),
                        trailing: TextButton(
                          onPressed: () => _action(patient, m, CardAction.resume),
                          child: Text(context.l.resume),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// First run: nobody to care for yet, not even yourself.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.store, required this.onAdded});

  final CareStore store;
  final ValueChanged<String> onAdded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(actions: [
        IconButton(
          tooltip: context.l.settings,
          icon: const Icon(Icons.settings_outlined),
          onPressed: () => Navigator.push(context,
              MaterialPageRoute(
                  builder: (_) =>
                      SettingsScreen(store: store, onSelectPatient: onAdded))),
        ),
      ]),
      body: Readable(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Image.asset('assets/brand/nexpill_logo_512.png',
                  width: 112, height: 112, semanticLabel: context.l.logoLabel),
              const SizedBox(height: 20),
              Text('Nexpill',
                  textAlign: TextAlign.center, style: theme.textTheme.displaySmall),
              const SizedBox(height: 12),
              Text(
                context.l.welcomeWhat,
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 8),
              Text(
                context.l.welcomePrivate,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 32),
              Text(context.l.whoAreTheMedicationsFor,
                  textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              FilledButton.icon(
                icon: const Icon(Icons.person_outline),
                label: Text(context.l.me),
                onPressed: () async => onAdded((await addSelf(store)).id),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                icon: const Icon(Icons.person_add_alt),
                label: Text(context.l.someoneICareFor),
                onPressed: () async {
                  final p = await addPatient(context, store, offerSelf: false);
                  if (p != null) onAdded(p.id);
                },
              ),
              const SizedBox(height: 12),
              Text(
                context.l.addMoreLater,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
