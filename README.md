# Everybit

One private place to track whatever you choose about your health. Android first, built with Flutter. Everything stays on the phone: no server, no login, and no internet permission in the release app.

The full plan is in [plan/index.html](plan/index.html). This is step 1: trackers, quick log and backup.

## Read this before you install a new version

Your entries live only inside the app. Removing the app removes them.

1. **Back up first**, from the Data tab, and keep the file somewhere other than the phone.
2. **Keep the signing key.** Android updates an app only if the new version is signed with the same key. The key is `android/everybit-release.jks`, with its passwords in `android/key.properties`. Neither is in git. Keep a copy of both somewhere safe. Without them, you can only remove the app and restore from a backup.
3. **Raise the number after `+`** in the `version` line of `pubspec.yaml` for each new version.
4. **Update with `adb install -r`**, never `flutter install` or `flutter run --release`. If those can't update the app, they uninstall it first, and your entries go with it.

Plain `flutter run` is safe. It installs a separate app called "Everybit dev".

## Build and install

You need Flutter 3.50.4, JDK 17 or newer, and the Android SDK with platform 36.

```bash
flutter build apk --release --split-per-abi
```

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
| `lib/platform` | The only code that touches the phone's key storage and file screen. An iPhone version starts here. |
| `lib/ui` | Screens. |

- A day runs from 04:00 to 04:00 (`dayStartHour` in `lib/domain/day.dart`). Each entry stores its day, so changing this later needs a migration of old entries.
- After changing the tables, raise `schemaVersion` in `lib/data/database.dart`, add an upgrade step, and run `dart run build_runner build`. Fitbit readings and medicines should get tables of their own.
- A new kind of data you enter by hand must also be added to `lib/backup/backup_service.dart`, or backups will leave it out.
