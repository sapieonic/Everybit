# Everybit

One private place to track whatever you choose about your health. Android first, built with Flutter. What you enter and what it reads stays on the phone: no server and no login. It goes online for one thing only: to estimate the calories of food, it sends the photo and the words you typed for that to an AI service, if you build the app with one.

The full plan is in [plan/index.html](plan/index.html). All of its steps are built:

- **Trackers and quick log**, with usuals, undo and a home screen widget.
- **Fitbit data** through Health Connect: your night and your day on one arc, Sleep, Trends, and your own score.
- **Calories**: what you ate next to what you burned, day by day. You enter the calories of your food, or an AI service estimates them from a photo or your words, if you build the app with one. What you burned comes from the Fitbit, or from an estimate on days without it. See [Calories](#calories).
- **Medicines** with reminders: on set days, every other day, until a last day, or without times for what you take only when needed. The app keeps a record. It never suggests a dose.
- **An evening reminder** to log, if you turn it on. It stays away when you already have.
- **Explain**, which says in plain sentences what your numbers show. Everybit writes every sentence itself, so it works on every phone. If it can't tell which number a typed question is about, it can ask the AI on the phone, if there is one. The AI gets that question and a list of topic names, and can only choose from that list. It isn't asked when Everybit finds a word from the name of a medicine, a tag or a tracker of your own in the question, also with one typing slip, or a word it knows about medicine or illness.
- **A backup file** locked with your password. It holds everything you enter yourself, but not the copy of your Fitbit data. The questions you asked Explain and its answers are in it too, with the Fitbit numbers those answers mention. You can delete an answer in Explain.

### Where the app differs from the plan

- The plan let the AI put a trend into words. Everybit writes every sentence itself, and the AI may only choose the topic, because it could get numbers wrong. See Explain above.
- The plan had no internet permission at all. Everybit now has it, for the calories of food and nothing else, and only when you take a photo of it there or tap "Estimate calories". Google's library for the AI on the phone still can't send its reports: the app is built without the parts for that. See "How it fits together".
- Calories aren't in the plan.
- There is one score of your own, for sleep and recovery together, instead of two.
- The first trackers are Water, Coffee, Meals and Mood. The plan drew Meal, Drink, Mood, Stomach and Note. You can add any of those yourself.
- You add tags to trackers that record words. Entries keep theirs when the type changes.
- A tracker's type and unit can change after you have logged something. The app shows what your entries turn into and asks first, except when it only names the unit ("1" becomes "1 cup") or spells it another way. No entry loses anything: what the new type has no room for goes to its note. A usual has no note, so the app names the ones that lose words. When something doesn't fit, such as a "No" that should be an amount, the app offers to delete the tracker and put a new one in its place. `lib/domain/retype.dart` holds the rules. The form opens from Trackers, or with the button at the top right where you log something.
- Trackers have "Delete" where the plan had "Hide". A deleted tracker is no longer offered, and what you logged stays: on its days, and in Week, Month and Trends, marked "(deleted)". Explain leaves it out. You can bring it back from the list under Trackers. One without any entries goes altogether. "Delete for good" in that list takes the entries along, after saying how many there are and offering a backup.
- A deleted entry can be brought back from its day for 24 hours, unless its tracker has another type or unit by then. It waits in a table of its own, which backups leave out.
- A form you leave unfinished is kept for 24 hours, and Today offers to go on with it (`lib/data/draft_store.dart`). It stays in the encrypted database. Android's own way of keeping a form would hand the text to the system.
- A unit can't hold a number, as "250 ml" in that field gives "1 250 ml". The form takes it apart: the unit is ml, and 250 goes under Usual amount.
- Amounts of a day add up, except readings such as a weight or a pulse: there the latest one counts. `showsLatest` in `lib/domain/summary.dart` decides: by your own choice in the form, else by the unit, else by the name. Everything the app knows about units is in `lib/domain/units.dart`, and the names of readings are in `reading_names.dart`.
- Blood pressure is two trackers, the upper and the lower number, and the app offers to make both. An entry holds one amount.
- A tracker's icon follows its name until you pick one yourself. The icons and the names they suit are in `lib/ui/tracker_icon.dart`.
- The look is its own: green, with one colour for each tracker. The colours are in `lib/ui/theme.dart`, and `lib/ui/tracker_icon.dart` says which icon gets which. The plan's pictures show the first look.
- Today opens with an arc from falling asleep to midnight, or to 04:00 when something happened after midnight, with what you logged on it. Without a Fitbit it starts at 04:00. It doesn't say what is still missing, such as "dinner to log".
- The round plus on a tile logs the usual amount of that tracker with one tap, with Undo. A tap beside it opens the form.
- "Taken" for a medicine shows on Today only when exactly one dose is open: due, or due within the hour. With two open, a tap would have to guess which one you mean, so the tile opens Medicines, where each dose has its own buttons. A tap that could mean two things asks first: a dose more than an hour before its time, or more than two hours after it (`lib/domain/marking.dart`).
- The evening reminder isn't in the plan.
- Sleep looks like every other screen. The plan drew it dark.
- Exercise shows as minutes a day. The kind of workout and its distance are stored, but not shown.
- The reminder to back up is a tile on Today, not a notification.
- "Earlier answers" in Explain keeps answers about your numbers. It leaves out how many doses you took, and answers that first say what they can't tell you, as for "Is my sleep normal?".

## Read this before you install a new version

Your entries live only inside the app. Removing the app removes them.

1. **Back up first**, from the Data tab, and keep the file somewhere other than the phone.
2. **Keep the signing key.** Android updates an app only if the new version is signed with the same key. The key is `android/everybit-release.jks`, with its passwords in `android/key.properties`. Neither is in git. Keep a copy of both somewhere safe. Without them, you can only remove the app and restore from a backup. A backup restores into the same version or a newer one, but not always into an older one.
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

### With the AI that estimates calories

It works with any service that understands OpenAI's chat completions. Copy `ai.example.json` to `ai.json`, which git ignores, and fill it in:

- `AI_BASE_URL`: the address up to and with `/v1`, such as `https://api.openai.com/v1`. For Gemini it ends in `/v1beta/openai`, and for Azure in `/openai/v1`. It has to be https, and can't have a `?` in it. Only a debug build also takes `http` for a service on your own computer: `localhost`, `127.0.0.1`, or `10.0.2.2` from the emulator.
- `AI_API_KEY`: your key. For a service without one, any word will do.
- `AI_MODEL`: a model that can see pictures.

Then build with it:

```bash
flutter build apk --release --split-per-abi --dart-define-from-file=ai.json
```

`flutter run` takes the same `--dart-define-from-file=ai.json`. Without it, the app works and shows nothing of the AI. You then enter calories yourself. When the file is there but can't be used, as with a typing mistake in the address, "Log food" says what is wrong.

**The key is inside the APK**, and whoever has that file can read it out. So set a spending limit at the service, and don't share that APK. To share the app, put a small server of your own in between, which holds the key and passes the questions on. `AI_BASE_URL` is then the address of that server.

## Tests

```bash
flutter test
```

GitHub runs them all for every pull request and every push to `main`, in four parts side by side, with the format, `flutter analyze` and the tests of the Kotlin part below (`.github/workflows/tests.yml`). It fails when the tests run less than 97.5% of the lines in `lib`, and lists the files with the most lines that no test runs (`tool/check_coverage.dart`). Generated code doesn't count, and a file that no test loads is named but can't be counted. It doesn't build the release app, as the signing key isn't there. When you move to another Flutter version, change it in that file too.

Besides the tests of single rules and screens, there are some that look at the app as a whole:

- `usability_*_test.dart` open every screen in light and dark, with large text, and on small, wide and turned phones, and the dialogs on those where they are tightest. They check what a person with poor sight, a screen reader or large fingers needs. A new screen belongs in there.
- `journey_*_test.dart` use the whole app as a person does, over days, with `journey.dart` as the phone.
- `store_model_test.dart`, `dose_months_test.dart`, `period_sums_test.dart` and others like them make up long random histories, and compare the app with a second, simpler calculation. A failure names the seed that shows it again.
- `goes_online_test.dart` fails when anything in the app's own code but `lib/platform/food_ai.dart` goes online.
- `backup_whole_test.dart` fails when a new table or column is neither in the backup nor on its list of what is left out.

The Kotlin part has tests of its own, in `android/app/src/test`. Robolectric runs them on the computer with Android's own code, as Android 8 and as the newest version it knows, so they need no phone, no emulator and no signing key. They need JDK 21 or newer and the Android SDK, as under "Build and install". The first line makes `gradlew`, which isn't in git, and is needed only once:

```bash
flutter build apk --config-only --debug
cd android && ./gradlew :app:testDebugUnitTest
```

- `ReleaseManifestTest.kt` reads the manifest of the release app as all packages together make it: no permissions but those it lists, no backup by Android, nothing left of Google's reports, and only the doors for other apps that are meant to be there.
- `NoReportsTest.kt` hands in a report as Google's AI library does, and checks that it is dropped and not kept.
- `NotificationPluginTest.kt` runs the notification plugin itself, as Everybit relies on names and files that the plugin keeps to itself.
- `NamesTest.kt` compares the names that stand both in Kotlin and in Dart.

## How it fits together

| Folder | Job |
| --- | --- |
| `lib/domain` | Plain rules: which day an entry belongs to, totals, goals. |
| `lib/data` | The encrypted database, and every change the app can make to it. |
| `lib/backup` | The locked backup file, and restoring it. |
| `lib/platform` | The only code that touches the phone's key storage, file screen, home screen, notifications, camera, AI and Health Connect, or goes online (`food_ai.dart`). An iPhone version starts here. |
| `android/app/src/main/kotlin` | What only Android can do: the home screen widget, the alarms behind reminders, the AI on the phone, and the way into Health Connect's settings. `lib/platform` is the Dart side of each. |
| `lib/ui` | Screens. |

- A day runs from 04:00 to 04:00 (`dayStartHour` in `lib/domain/day.dart`). Each entry stores its day, so changing this later needs a migration of old entries.
- Today also shows a week or a month: tap Today again, or the switch on top. `lib/domain/period.dart` holds every sum and sentence there, and `test/period_test.dart` checks them. A day without an entry is left out of an average and never counted as 0. Today isn't over, so what still grows counts up to yesterday, with today on a line of its own. The number of things you logged includes today, and so do readings such as your weight, as they don't add up. An unfinished week or month is set next to as many days at the start of the one before, and called higher or lower only by the test that Trends uses. With fewer than 28 days in the two together, that test asks for a larger gap (`lib/domain/noise.dart`). A day in the past is judged by the goal you have now, as older goals aren't kept. The first day of the week goes by the phone's country (`lib/ui/phone_week.dart`).
- Trends reads one summary for each day (`lib/domain/daily.dart`), never single readings. A habit on one day is compared with the night you wake up from on the next (`lib/domain/links.dart`). It speaks of a change or a link only when the gap is clearly bigger than chance would make it, and counts days next to each other as alike (`lib/domain/noise.dart`). For a link it needs 10 days on each side, and compares a night only with nights from the same two weeks, weekdays with weekdays and weekends with weekends. `test/false_claims_test.dart` measures how often that goes wrong; run it after any change to these rules.
- Your own score, what you pick on Trends and what colours the month are kept in the Preferences table, so they are in the backup. Text that can't be read falls back to the first settings.
- Sleep with a break of up to six hours awake counts as one night, except by day, in the evening and before a night shift (`lib/domain/sleep.dart`). A day without a recorded night is left out when the average heart rate is compared, as waking hours alone give a higher number.
- A new field in a form with a draft (logging and medicines) must be added where the draft is written, read and emptied, or a draft loses it.
- After changing the tables, raise `schemaVersion` in `lib/data/database.dart`, add an upgrade step, and run `dart run build_runner build`. Then save a snapshot with `dart run drift_dev schema dump lib/data/database.dart drift_schemas/`, and write the test's copies of all versions with `dart run drift_dev schema generate drift_schemas/ test/generated_migrations/`, so that `test/migration_test.dart` upgrades from every older version.
- The home screen widget is drawn while the app is closed, so what it shows can't stay in the encrypted database. It sits in the app's private storage in plain text: the names of up to four usuals, one day's totals and the last sync time, and for a short while the last tap. Never notes, tags or the words of an entry, though a usual saved without a name of its own is named after its words. It is deleted when you remove the last widget.
- A new kind of data you enter by hand must also be added to `lib/backup/backup_service.dart`, or backups will leave it out.
- Explain shows only sentences that `lib/domain/statements.dart` writes from the daily numbers, and the words of Trends for a link (`explain_topics.dart`). A sentence says "higher" or "lower" only after the same test as on Trends. `test/explain_statements_test.dart` works out every number in them again from made-up days; run it after any change to the wording or the sums.
- A typed question is first sorted by `explain_question.dart`: an emergency, a doctor's question, doses, a judgement, the meaning of a word (`meanings.dart`), your own numbers, the app itself (`explain_app.dart`, which has to change with the screens it describes), or none of these. The rules are lists of English words, and those for an emergency are in `explain_emergency.dart`. They prefer a false alarm, but can't catch every way to ask for help. `explain_subjects.dart` then finds the subject and the time, and `explain_reply.dart` picks the sentences.
- Only when those words don't settle it, Gemini Nano, the AI inside Android on some phones, may choose up to three topics by number. `topicPrompt` in `explain_reply.dart` holds everything it gets: the typed question, and the names of health numbers and of the starter trackers. It never gets notes, tags, units, values, or the names of your medicines and own trackers from the app. `mayAskAi` keeps a question from it when it finds a word about medicine or illness, or a word from such a name. That holds for a telling word of the name as it is (not "my" or "day"; a name of only such words, like "Late drink", counts when all of them are there), joined or split ("t 4" for T4), in another form ("smoking" for Smoke), or, from three letters on, with one slip: a letter missing, added, wrong, or swapped with the next. A common word such as "was" is never taken for a slip. A name with two or more slips, or another word for it, isn't recognised. Nor is any other private word, also one from your notes or meals, as only the names of medicines, tags and trackers are checked. The AI then gets it as part of your question. Whatever the AI replies is never shown or kept.
- Google's library for Gemini Nano reports its own use, and the app has the internet permission, so those reports would really be sent. `AndroidManifest.xml` takes out the parts that would send them. Without those, the library finds nowhere to send a report and drops it. After updating that library, run `ReleaseManifestTest.kt` and `NoReportsTest.kt`, and look through the merged release manifest for new parts.
- Fitbit data comes through Health Connect and is only ever read. `lib/data/health_sync.dart` keeps a copy up to date, and `lib/domain/health_summary.dart` turns it into daily numbers, which run from midnight to midnight like Google's own. Android 14's Health Connect doesn't report every deletion, so once a day, and on "Sync now", the last 30 days (a week of heart rate) are read again and compared. After more than two days away, that is all 30 days of heart rate too, and with the history permission everything older as well, at most once a week. If you clear days in Health Connect itself, they can disappear from Everybit too. The copy isn't in backups: a new phone reads it again, as far back as Health Connect allows. The `health` package leaves out the time zone a record was made in, so data that is first synced after a flight can land on the wrong day.
- To try the sync on an emulator, the development build can write made-up records. See the comment in `android/app/src/debug/kotlin/com/sapieonic/everybit/TestHealthData.kt`.

## Calories

- Food is logged on an ordinary tracker in kcal, called Food, so usuals, undo, backups, Week, Month, Trends and the widget work with it. A meal is one entry, with what was in it as its note. The tracker is made with the first food, unless you have one that is clearly meant for it. A line in the Preferences table says which one it is, so you can rename it (`lib/data/energy_store.dart`). With more trackers in kcal, the Calories screen lets you choose. If you delete it, what is on it still counts, and your next meal brings it back.
- A meal opens in the same form again, with each food on its own line, which is read back from the note. When you change "2 pieces" into "3 pieces", the calories go along, until you type them yourself.
- `lib/domain/energy.dart` holds the sums. Food counts from 04:00 to 04:00, as everything you log does, and what you burned from midnight to midnight, as in Google Health. Only the hours between midnight and 04:00 fall on another side. You burn about the same in them every night, so the two totals can be compared as they are.
- The Fitbit's number is all you burned, rest included, so workouts are never added to it. When it is clearly less than your body needs at rest, the Fitbit missed a part of the day, and the estimate takes its place. That takes your height, year of birth and weight. Without them, less than 800 kcal in a whole day shows as nothing. For today, this goes by the hours so far, and the Fitbit may be 4 hours behind.
- The estimate is what a body needs at rest (the formula of Mifflin and St Jeor) × 1.2 for a day of sitting and standing, plus walking by your steps, plus the workouts that steps don't show, such as cycling, or show as if you had walked on level ground, such as running and hiking. Your height, year of birth and sex are under "Your body" on the Calories screen, in the Preferences table. The weight comes from your scales. The one under "Your body" counts without scales, or when they are silent for more than 180 days. Without these, a day without a Fitbit number shows nothing burned.
- Today gets no "more" or "less", as it isn't over. Days without food are left out of the average and never counted as 0. Everybit sets no goal here, and doesn't say what you should eat. Wherever a number of what you burned is an estimate, the screen says so.
- The AI is asked when you take or choose a photo of your food, and when you tap "Estimate calories". `lib/domain/food_estimate.dart` holds all it is told, and how its reply is read. It gets the photo and the words you typed there, and nothing else from the app. Every estimate lands in the form, where you can correct it before you save it. A second estimate never replaces what you corrected, or another plate, without asking.
- A photo is made smaller, to at most 1024 pixels, and turned upright. Where and when it was taken, and all else the phone wrote into it, is taken out. Everybit keeps no photo (`lib/platform/food_photo.dart`). If Android closes the app behind the camera, the photo waits until you go on with the unfinished form on Today, and is deleted after a day. What the service does with it is up to the service.
- Before the first time, the app asks whether you agree, and names the service. The answer is kept for that address in the Settings table, which isn't in the backup. Another address, or a restored backup on a new phone, asks again.
- The camera and the photo picker are the phone's own, so the app needs no permission for them. Don't add `CAMERA` to the manifest: then Android would ask for it.

## Medicine reminders

- `lib/domain/reminder_plan.dart` works out which reminders there should be. `lib/data/reminder_sync.dart` compares them with what the phone has, and changes only the difference. It runs after every change to medicines, when the app opens, at 04:00 while it is open, and after a restart, an update, or a change of clock or time zone.
- Each dose time has one alarm for each of its weekdays. They repeat by themselves, so reminders keep coming if you never open the app. A reminder says which day and time it is for, because Android may deliver it late. When you answer a dose early, that weekday switches to single alarms for eight weeks. It repeats again once you open the app or answer any reminder. Without either for eight weeks, that one weekday goes quiet.
- "Every other day" moves through the weekdays, so it only has single alarms, for eight weeks. A course gets them for its last weeks, so that they end when it does. If the app hasn't run since, a long course may remind you once more after its last day.
- On a locked screen that hides private content, a reminder says "A dose is due" and not which (from Android 9 on). The notification plugin can't pass such words on, so `LockScreenWords.kt` adds them right after the reminder has come. `AppParts` in the same file puts our own receiver in the place of the plugin's `ScheduledNotificationReceiver`. After updating that plugin, run `NotificationPluginTest.kt`.
- Android allows an app 500 alarms. Everybit stops at 50 reminded doses a day, which stays below that in every case, also with the at most 14 of the evening reminder.
- The notification plugin keeps each coming reminder, with the medicine's name and dose, in the app's private storage in plain text, because it must show them while the app is closed. Android's own backup leaves that out.
- A reminder can miss its time: the phone was off, or you flew east over it. The next sync shows it if the dose is still open and belongs to the current day. `ReminderAlarms.kt` finds these by reading what the notification plugin saved. `NotificationPluginTest.kt` checks that it still can.
- `lib/platform/notifications.dart` holds what both kinds of reminders share. The notification plugin can be started only once, and keeps only the last listener.
- `ReminderReceiver.kt`, the icon `ic_reminder` and the Dart function `rebuildReminders` are found by name. Rename them together.
- After a restart, reminders start once you have unlocked the phone, because medicine names are not readable before that.

## The evening reminder

- Off until you turn it on under Trackers. Then it comes once a day, at 21:00 unless you pick another time. The choice is one line in the Preferences table (`EveningChoice` in `lib/domain/evening_reminder.dart`), so it is in the backup.
- It stays away on a day with an entry. If you pick trackers for it, each of those needs one. Doses and Fitbit data don't count. A picked tracker that you delete counts no longer, and counts again when you bring it back. With no picked tracker left, any entry counts.
- It works like the reminders of medicines, with a sync of its own (`lib/data/evening_sync.dart`): seven weekly alarms. Once you have logged, today's weekday gets single alarms for the eight weeks after it. It repeats again the next time you open the app, log with the widget or use a button on a medicine's reminder, on another day. Without any of those for eight weeks, that one weekday goes quiet.
- The sync runs after every change to entries, trackers or this choice, and after you log or undo with the widget. When you delete an entry after the reminder's time, it doesn't come late for that day. If you move the time, or the clock goes back, after it has come, it comes again at the new time, as long as you haven't logged.
- Its alarms have numbers above 1,000,000 (`eveningNumbers`), and those of medicines count up from 1. Each sync sees only its own kind. The one for medicines removes every reminder that it can't read.
- It names the weekday it is about, never "today", as Android may deliver it late. It never names a tracker, so a locked screen may show it whole, and `LockScreenWords.kt` leaves it alone. It has a group of its own, or Android would bundle it with a medicine and show the words of neither there. Android 16 bundles them all the same, as it does two medicines: this one keeps its words, and a phone that hides private notifications says "Unlock to view" for the medicine until you open the bundle. Its icon is a moon, as the capsule of the others would hint at medicines.
- `LateEvening.kt` makes a late one leave when its day ends, and keeps one quiet that comes after that. It changes what the notification plugin saved, by the plugin's own names. `NotificationPluginTest.kt` checks that they are still the same. It needs Android 9 or newer. On Android 8, the next sync clears such a reminder.
- A tap opens Add for the day it is about. If exactly one of the trackers you picked has no entry yet, it opens that one. `MainActivity.kt` forgets the tap when Android makes the app anew later, so an old one never opens Add for a past day.
- It has its own notification channel, so you can turn it off in the phone's settings and keep the reminders of medicines.
