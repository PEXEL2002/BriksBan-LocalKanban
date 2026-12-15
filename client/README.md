# BriksBan Client

Flutter app for Windows and Android. It works offline on a local SQLite database (Drift) and syncs with the server every 30 s and 2 s after each change.

Back to the [root README](../README.md).

## Preview

![Client UI](../docs/images/client-ui.png)
*Capture: the Board screen of the running app.*

## Key Components

| Path | Responsibility |
|---|---|
| `lib/main.dart` | startup: API address, database, sync |
| `lib/data/` | Drift database, `TaskRepository` (validation, transactions), `SyncService`, `ApiClient`, `.env` loading |
| `lib/ui/` | screens (Board, List, Details, Settings), progress rules, theme |
| `lib/ui/widgets/` | task card, filters, sync indicator, category dialog and other components |
| `test/data/` | repository, sync (mock and live server), sorting, config |
| `test/ui/` | widget tests |

`lib/data/database.g.dart` is generated. Do not edit it by hand.

## Configuration

Copy `.env.example` to `.env`. The file is bundled into the app, so changing the address needs a rebuild.

| Key | Use |
|---|---|
| `API_BASE_URL` | API address on Windows (and on Android if the key below is missing) |
| `API_BASE_URL_ANDROID` | API address on Android, e.g. `http://10.0.2.2:8000` for the emulator |

`--dart-define=API_BASE_URL=...` takes precedence over `.env`.

## Local Setup and Testing

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # after changing database.dart
flutter run -d windows                                     # or -d emulator-5554
flutter analyze
flutter test
```

`test/data/sync_integration_test.dart` needs a running API (`API_URL`, default `http://localhost:8000`). Without it these tests are skipped.

## Build

```bash
flutter build windows --release   # build/windows/x64/runner/Release/ (copy the whole folder)
flutter build apk --release       # build/app/outputs/flutter-apk/app-release.apk
```

The APK is signed with the debug key: fine for your own devices, not for a store.

Local data: on Windows `%USERPROFILE%\Documents\briksban.sqlite`. On Android, `adb shell pm clear pl.briksban.briksban` wipes it.
