# Everybit

One private place to track whatever you choose about your health. Android first, built with Flutter. Everything stays on the phone: no server, no login, and no internet permission in the release app.

The full plan is in [plan/index.html](plan/index.html). All of its steps are built:

- **Trackers and quick log**, with usuals, undo and a home screen widget.
- **Fitbit data** through Health Connect: Today on one line, Sleep, Trends, and your own score.
- **Medicines** with reminders. The app keeps a record. It never suggests a dose.
- **Explain**, which puts your numbers into words on phones that have Gemini Nano. Other phones show the plain numbers. Ask about your medicines, a symptom or your own notes, and only the plain numbers show, on every phone.
- **A backup file** locked with your password. It holds everything you enter yourself, but not the copy of your Fitbit data.

## Read this before you install a new version

Your entries live only inside the app. Removing the app removes them.

1. **Back up first**, from the Data tab, and keep the file somewhere other than the phone.
2. **Keep the signing key.** Android updates an app only if the new version is signed with the same key. The key is `android/everybit-release.jks`, with its passwords in `android/key.properties`. Neither is in git. Keep a copy of both somewhere safe. Without them, you can only remove the app and restore from a backup.
3. **Raise the number after `+`** in the `version` line of `pubspec.yaml` for each new version.
4. **Update with `adb install -r`**, never `flutter install` or `flutter run --release`. `flutter install` always removes the app first, and `flutter run --release` does so when it can't update it. Your entries go with it.

Plain `flutter run` is safe. It installs a separate app called "Everybit dev".

## Build and install

You need Flutter 3.50.4, JDK 17 or newer, and the Android SDK with platform 37.0. The first build also downloads the encrypted SQLite library and a few more Android SDK parts, so it needs the internet and accepted licences:

```bash
flutter doctor --android-licenses
```

**Put the signing key in place first.** Copy `everybit-release.jks` and `key.properties` into `android/`. Without them the build still reports success, but Android refuses to install the result.

Then build:

```bash
flutter build apk --release --split-per-abi
```

On the phone, turn on USB debugging in Developer options and plug it in. `adb` is in the Android SDK's `platform-tools` folder.

```bash
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

Always use the `--split-per-abi` files. Android treats the combined file as an older version.

## Tests

```bash
flutter test
```

## How it fits together

| Folder | Job |
| --- | --- |
| `lib/domain` | Plain rules: which day an entry belongs to, totals, goals. |
| `lib/data` | The encrypted database, and every change the app can make to it. |
| `lib/backup` | The locked backup file, and restoring it. |
| `lib/platform` | The only code that touches the phone's key storage, file screen, home screen, notifications, AI and Health Connect. An iPhone version starts here. |
| `android/app/src/main/kotlin` | Draws the home screen widget, and passes its taps on to `lib/platform/home_screen.dart`. |
| `lib/ui` | Screens. |

- A day runs from 04:00 to 04:00 (`dayStartHour` in `lib/domain/day.dart`). Each entry stores its day, so changing this later needs a migration of old entries.
- Trends reads one summary for each day (`lib/domain/daily.dart`), never single readings. A habit on one day is compared with the night you wake up from on the next (`lib/domain/links.dart`). It speaks of a change or a link only when the gap is clearly bigger than chance would make it, and counts days next to each other as alike (`lib/domain/noise.dart`). For a link it needs 10 days on each side, and compares a night only with nights from the same two weeks, weekdays with weekdays and weekends with weekends. `test/false_claims_test.dart` measures how often that goes wrong; run it after any change to these rules.
- Your own score and what you pick on Trends are kept in the Preferences table as JSON, so they are in the backup. Text that can't be read falls back to the first settings.
- After changing the tables, raise `schemaVersion` in `lib/data/database.dart`, add an upgrade step, and run `dart run build_runner build`. Then save a snapshot with `dart run drift_dev schema dump lib/data/database.dart drift_schemas/`, so that a test can upgrade from every older version.
- The home screen widget is drawn while the app is closed, so what it shows can't stay in the encrypted database. It sits in the app's private storage in plain text: the names of up to four usuals, one day's totals and the last sync time, and for a short while the last tap. Never notes, tags or the words of an entry, though a usual saved without a name of its own is named after its words. It is deleted when you remove the last widget.
- A new kind of data you enter by hand must also be added to `lib/backup/backup_service.dart`, or backups will leave it out.
- Explain puts numbers into words with Gemini Nano, the AI inside Android on some phones. It runs only after a tap. Google's library reports its own use, so `AndroidManifest.xml` takes out the parts that would send it. After updating that library, check the merged release manifest again.
- Explain allows what it knows, and turns away the rest. `explain_question.dart` lets a typed question through only when it is about your own numbers; what a word means is written by hand in `meanings.dart`. Doses, symptoms, medicines and notes are never given to the AI (`explain_words.dart`, `dose_facts.dart`). A question about a habit and a night gets the same comparison as Trends (`explain_link.dart`), and anything else gets this week next to the three before (`week_facts.dart`).
- `explain_check.dart` shows an answer only if every word is on its list and every number, direction and side fits the facts. When in doubt it refuses, and the plain numbers show. It reads the labels that `explain_topics.dart` and `week_facts.dart` write, so change them together; `test/explain_check_test.dart` uses facts made by the app and fails when they drift apart.
- Fitbit data comes through Health Connect and is only ever read. `lib/data/health_sync.dart` keeps a copy up to date, and `lib/domain/health_summary.dart` turns it into daily numbers, which run from midnight to midnight like Google's own. The copy isn't in backups: a new phone reads it again, as far back as Health Connect allows. The `health` package leaves out the time zone a record was made in, so data that is first synced after a flight can land on the wrong day.
- To try the sync on an emulator, the development build can write made-up records. See the comment in `android/app/src/debug/kotlin/com/sapieonic/everybit/TestHealthData.kt`.

## Medicine reminders

- `lib/domain/reminder_plan.dart` works out which reminders there should be. `lib/data/reminder_sync.dart` compares them with what the phone has, and changes only the difference. It runs after every change to medicines, when the app opens, at 04:00 while it is open, and after a restart, an update, or a change of clock or time zone.
- Each dose time has one alarm for each of its weekdays. They repeat by themselves, so reminders keep coming if you never open the app. A reminder says which day and time it is for, because Android may deliver it late. When you answer a dose early, that weekday switches to single alarms for eight weeks. It repeats again once you open the app or answer any reminder. Without either for eight weeks, that one weekday goes quiet.
- Android allows an app 500 alarms. Everybit stops at 50 reminded doses a day, which stays below that in every case.
- The notification plugin keeps each coming reminder, with the medicine's name and dose, in the app's private storage in plain text, because it must show them while the app is closed. Android's own backup leaves that out.
- A reminder can miss its time: the phone was off, or you flew east over it. The next sync shows it if the dose is still open and belongs to the current day. `ReminderAlarms.kt` finds these by reading what the notification plugin saved. Check it after updating that plugin.
- `ReminderReceiver.kt`, the icon `ic_reminder` and the Dart function `rebuildReminders` are found by name. Rename them together.
- After a restart, reminders start once you have unlocked the phone, because medicine names are not readable before that.
