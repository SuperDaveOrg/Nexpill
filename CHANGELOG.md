# Changelog

What changed in each release of Nexpill, newest first. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
the rules in [docs/RELEASING.md](docs/RELEASING.md).

New entries go under **Unreleased** as work lands; `tool/bump_version.sh`
turns that section into the release's own when it's cut.

## [Unreleased]

### Added
- At set times, a medication can keep a minimum gap since the last dose.
  Turn on "Keep at least this long since the last dose" under the times
  and choose the gap. With 09:00 and 13:00 and a 4-hour gap, a morning
  dose given at 09:40 moves the next one to 13:40, and the card says it
  was moved from 13:00. A dose on time moves nothing. It's off unless
  chosen, for each medication on its own: only turn it on if the
  prescriber says doses need a minimum gap. Backups are now format
  version 9; older backups still restore.

## [0.10.0] - 2026-11-23

### Added
- A taper can be set by number of doses instead of dates: "every 24 hours
  for 5 doses, then every 36 hours". Choose "By doses" under Taper. Each
  step lasts for its doses however late or early they're given, and the
  next dose is always the new step's interval after the last one. The card
  shows how many doses of the step are left. Leave the last step's number
  empty to carry on until stopped; with a number on every step, the taper
  finishes at its last dose. Backups are now format version 8; older
  backups still restore.

### Fixed
- A taper could leave too long between doses when it moved to its next
  step. The new step was counted from midnight on its first day instead of
  from the last dose: going from every 24 hours to every 36, a dose at
  10:00 was followed by one 50 hours later. The next dose is now due the
  new step's interval after the last one, 36 hours in that example. The
  card shows that time from the start, where it used to show the old
  step's time until midnight and then change. If you are on a taper, check
  the times under "Coming up" after updating.
  Thanks to Nessie for the careful report.

## [0.9.0] - 2026-11-20

### Fixed
- At set times, a dose given late could silently cancel the next one. A
  morning dose marked given nearer to the afternoon's time was counted as
  the afternoon's taken early, so that reminder never came. "Mark given"
  on a reminder now counts for the dose the reminder was about. Logging in
  the app between two times asks which dose it is, and history shows the
  answer. Backups are now format version 7; older backups still restore.

### Changed
- Intervals can now be set in days as well as hours and minutes, up to 30
  days, for a medication taken every 5 days, say. The longest interval
  used to be 72 hours.
- Your own medications are taken, not given. For "Me", Nexpill now says
  "Take", "Not taken yet", "Can be taken now" and "Last taken", and the
  reminder button reads "Mark taken", in every language. Logging your own
  dose no longer asks who gave it. Everyone else's wording is unchanged,
  and so are the columns of the exported history.

## [0.8.1] - 2026-11-06

### Fixed
- Reminders could all silently stop. If a reminder came due while the plan
  was being rebuilt, for instance after tapping a button on a notification
  just before the minute, the rebuild failed partway with the old alarms
  already cancelled, leaving nothing scheduled until Nexpill was next opened
  or changed. That reminder now rings straight away and the rest stay set.
- Snoozing now keeps a reminder quiet until the snooze ends. The medication's
  repeats used to ring during a snooze anyway, and snoozing one of them
  started a second snooze alongside the first.
- Snooze on a due or overdue dose now lasts as long as that medication's
  "Repeat while overdue" setting, instead of always 5 minutes, and the button
  says so ("Snooze 30 min"). Early heads-ups and as-needed reminders still
  snooze for 5 minutes.

## [0.8.0] - 2026-11-05

### Added
- Nexpill in German, Spanish, French, Italian, Portuguese (Portugal) and
  Russian, as well as English. It follows the phone's language, or pick one
  in Settings → Language (or, on Android 13 and later, in the phone's
  settings for the app). Reminders, the printable summary and the
  dose-history spreadsheet are in the same language. Times still follow the
  phone's 12- or 24-hour setting. Thanks to mrCabez for reviewing the
  Italian ([#46](https://github.com/SuperDaveOrg/Nexpill/pull/46)). The
  others are first drafts that no native speaker has checked yet; corrections
  are welcome on [Hosted Weblate](https://hosted.weblate.org/engage/nexpill/)
  and will go out as they come in.
- Refill a medication's supply: "Refill" in the card's menu adds a new
  pack to what's left, leaving its schedule and doses as they were
  ([#44](https://github.com/SuperDaveOrg/Nexpill/issues/44)). Each refill
  is kept in the medication's history and in the dose-history spreadsheet;
  one logged by mistake can be deleted there.
- Coming up: what someone has to take over the next 12 hours, 24 hours,
  3 days or 7 days, by time and in total, for loading a pill dispenser.
  It's in the calendar button at the top of their medications, and counts
  medications with reminders off as well. As-needed medications, and ones
  counted from a first dose not yet given, are listed without times.

### Changed
- The Supply section's "Starting amount" is now "Amount left": it shows
  what's left, and changing it sets that. Turning supply tracking on for a
  medication already being given now starts from the amount entered,
  rather than counting the doses already given against it.
- Backups are format version 6, which can hold refills. Older versions of
  Nexpill can't restore them; this version restores every earlier file.

## [0.7.0] - 2026-10-25

### Added
- A single dose at a set date and time: choose "Once" under When, then the
  day and time. It's due and reminded like any other dose, can ring as an
  alarm, and is finished once it's given or skipped, staying in history.

### Changed
- Backups are format version 5, which can hold a single dose. Older
  versions of Nexpill can't restore them; this version restores every
  earlier file.

## [0.6.0] - 2026-10-20

### Added
- Track your own medications without making up a name for yourself. The
  first screen asks who the medications are for: "Me" or "Someone I care
  for". You're "you" throughout: "Your doses", and reminders that say
  "For you". A name is optional, and the printable summary asks for one if
  it's missing. Someone already added as "Me" can become you with "This
  is me" in Rename. There can be one of you on a phone, listed first.

### Changed
- Backups are format version 4, which records who on the phone is you.
  Older versions of Nexpill can't restore them; this version restores every
  earlier file.

## [0.5.1] - 2026-10-17

### Fixed
- A medication's set times ("At 8:00 AM and 8:00 PM") follow the phone's
  12- or 24-hour setting, like every other time in the app, on its card and
  in the printable summary. They were always 24-hour before (#15).

## [0.5.0] - 2026-10-17

### Added
- Skip a dose. When a dose is due, Skip sits next to Give on its card and
  on its reminder; before then, "Skip the 8:00 PM dose" is in the card's ⋮
  menu. The medication carries on as if the dose had been given on time: at
  set times, the next time; every few hours, one interval after the skipped
  dose. Its reminders stop. If it's given after all, Give works as usual and
  the next dose counts from then. The skip is kept in dose history and the
  spreadsheet export; it uses no supply and doesn't count towards a course.
  As-needed medications have nothing to skip. After three skips in a row,
  Skip offers to turn that medication's reminders off; it stays on the list
  to give whenever it's wanted.
- Backups are now format version 3, to carry skipped doses. Older backups
  still restore.

### Changed
- Caring for more than one person, Nexpill now opens on Everyone: each
  person with the medication that needs doing first ("Amoxicillin, Overdue
  25 min") and how many more are due, so a glance says who's next. Tap
  someone to see all their medications; back returns to Everyone instead
  of leaving the app. With just one person, it opens straight on their
  medications as before.

## [0.4.0] - 2026-10-16

### Added
- What each medication is for. Fill in "What it's for" when adding or
  editing one ("blood pressure", "pain after surgery") and it shows on the
  medication's card under its name, in its reminders, and in the printable
  summary. It's optional, and it's kept in backups.

## [0.3.0] - 2026-10-11

### Added
- A course with an end. Under "How long" when adding or editing a
  medication, choose a last day ("until the 14th") or a number of doses
  ("10 doses"). Its card shows what's left, and when the course is over its
  reminders stop by themselves and it moves to the bottom of the list,
  history kept. Open it there to make the course longer.
- Backups are now format version 2, to carry courses. Older backups still
  restore; an older Nexpill refuses a new backup and asks to be updated,
  rather than restoring it without its courses.

### Changed
- A taper now finishes when its last step ends: from midnight on the end
  date it stops reminding and moves to the bottom of the list as "Taper
  finished", instead of showing the dose as overdue. A taper whose last
  step has no end date carries on as before.
- Saved summaries and dose histories are named the same way, e.g.
  `nexpill-alex-summary-2026-06-10.txt` and `nexpill-alex-doses-2026-06-10.csv`.

### Fixed
- Times follow the phone's 24-hour setting, on screen and in reminders.
  They always read "7:15 PM" before.
- The "Log dose" button no longer sits partly under a 3-button navigation
  bar, where a tap on it landed on the bar instead.
- Correcting a dose whose "Given by" was left blank no longer fills in
  the last name used.
- After a restore, Settings shows the restored people straight away. It
  showed none, and no summary, until it was reopened.
- Correcting a dose now saves exactly what you enter. Before, clearing
  "Given by" or the notes, or setting the dose back to the usual one, kept
  the original entry's value.

## [0.2.2] - 2026-10-02

### Fixed
- The "logged" and "stopped" messages with an Undo button now go away by
  themselves after a few seconds. They stayed on screen until you tapped
  Undo, covering the buttons at the bottom of the next screen.

## [0.2.1] - 2026-09-29

### Changed
- Smaller downloads from F-Droid: it now offers an APK built for your phone's
  processor, about a third of the size of the one that runs on any phone.
  The website still offers that universal APK, and each release's APKs are
  all on its GitHub release page.

## [0.2.0] - 2026-09-29

### Added
- Settings → About has links to Nexpill's website and its feedback form. They
  open in your browser; Nexpill itself still has no internet permission.

### Changed
- Nexpill is now licensed under the GNU General Public License, version 3
  or later. Version 0.1.0 remains available under the MIT licence.

## [0.1.0] - 2026-09-27

### Changed
- Rebuilt as a native Android app in Flutter, replacing the web app, so
  reminders can be real alarms scheduled by the phone. The optional cloud
  account, sync and emailed reminders are gone: everything stays on the
  phone.
- A dose given for a fixed-time medication now counts: given at 08:05 for
  the 08:00 slot, it's next due at the following slot instead of showing
  overdue until then. Each dose counts for the slot nearest to when it was
  given.
- Taper steps begin at midnight on the phone's clock, not UTC midnight.
- A taper dose long overdue is marked missed, as interval doses already were.

- A new medication starts with reminders on (off for as-needed ones), with
  no early heads-up; settings are always saved as shown.
- Overdue reminders stop after six repeats, rather than for as long as the
  app was open.

### Added
- The medication timing engine, ported from the web app and checked against
  its answers for over 2,000 scenarios.
- Reminders as exact alarms held by the phone, which arrive on the minute
  with no network, including "ring like an alarm" for chosen medications.
  Mark a dose given or snooze straight from the notification.
- Backups to a documented file, saved wherever you choose; restore checks
  the whole file before replacing anything.
- Dose history as a spreadsheet (CSV) and a printable summary per patient.
- New screens throughout, in the SuperDaveLab look shared with LedgerDock
  and LedgerSprout: medications sorted by what needs doing first, a warning
  before giving a dose early, undo, dose history by day, and a test reminder
  in Settings.
- A new site at nexpill.superdavelab.com, replacing the web app, with
  downloads, screenshots and where your data lives.
- A new logo in the family style: a pill clock, with a capsule as the hand
  of a clock face.
