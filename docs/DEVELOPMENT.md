# Developing the getaload app

## Layout

`main.dart` picks the web or the Android app, once. What belongs where (`test/structure_test.dart` checks it):

| Folder | Holds | Must not know |
|---|---|---|
| `core/` | Server client (`api`, `transport*`; pinned on Android, fetch on web), saved servers, this device's choices (`settings`), what kind of device this is (`device`), links from other apps and tapped notifications (`incoming`), what only Android can do (`system`), sizes and times in words (`format`), errors in plain words (`problem`) | Screens |
| `state/` | What the app knows, without widgets: where the person is (`place`), the downloads of who is signed in with live progress and everything that can be done with them (`downloads`), the open folder with its order, search and selection (`files`, `selection`), what can be played, folder by folder, and where to go on (`media`), files on this phone and on their way here (`phone`) | Screens |
| `shared/` | Everything both products show: downloads (the list `downloads`, its `download_row`, `download_details`, `download_tools` and `torrent_files`; `add` for links and torrents), files (the page `files`, its `file_rows`, `file_tools`, `pick_folder` and `trash`), media (`library`), what concerns the whole server (`strips`), file icons and cards (`icons`), names shortened in the middle (`middle_text`), `player` with its subtitles and proxy, `discover`, settings pages, signing in (`pair`), the sections and their bars (`sections`), who is signed in (`person`), menus, sheets, panels, messages and rows (`ui`), window sizes (`window`), selecting with mouse and keyboard (`select`), the ring around what has the keyboard (`focus_ring`) | `web/`, `android/` |
| `web/` | The web client's frame: header with links; Downloads with a field that is always there (`downloads`); `/`, `?` and the list of keys (`shortcuts`). What the page itself needs is in `web/page.js`: real links, the browser's own menu, the keyboard | `android/` |
| `android/` | The app's frame: bar at the bottom or the side, the system's Back; Downloads with an Add button and its sheet (`downloads`); the phone's top bars with title, search and selection (`top_bars`); Files with "On this phone" (`files`, `phone_files`); notifications (`notices`) | `web/` |

## How a few things work

- **Where the person is:** one `Place` (`state/place.dart`), e.g. `files / Series / Season 1`. `main.dart` turns it into
  pages; the web shows it as the address, Android's Back calls `place.back()`. To open something, call `place.go(…)`,
  never `Navigator.push` for a page that should have an address. Dialogs, sheets and the player do sit above the pages;
  the browser's Back closes them first.
- **Four shared pieces for everything that pops up:** `say`/`tell` (a message; pass the error itself, not its text),
  `showContextMenu` (a sheet for fingers, a compact menu for a mouse), `showPanel` with a `Panel` (choices: a sheet in
  small windows), `confirm`. New known errors go into the table in `core/problem.dart`, with a test.
- **Downloads:** `main.dart` keeps one `Downloads` for who is signed in; the page, the details, the number in the
  navigation and the browser's tab title listen to it. A new action goes into `Downloads` (state) and `DownloadTools`
  (row, menu, details), a new state of the server into `Download.label` and `Download.group`.
- **Files and Media** work the same way: `main.dart` keeps one `Files` and one `Media` beside `Downloads`. The pages are shared; on Android phones they are `bare`, because the app's top bar has the title, the search and the selection. A new action on files goes into `FileTools`.
- **What was watched:** a position is `w_<hash>`, a finished file `d_<hash>` in the person's preferences on the server (`shared/watch.dart` writes them, `state/media.dart` reads them).
- **Saving to the phone:** `state/phone.dart` fetches the files, three at a time, into `name.part`, and goes on from there with
  `Range` and `If-Range` after a break, a pause, or when the app was ended. The native part (`android/…/kotlin`) only keeps
  the app running and shows the notification: `Work.kt` is a user-initiated data transfer job on Android 14 and newer and a
  `dataSync` foreground service on older ones; `Engine.kt` lets the Flutter engine outlive the screen while something is
  being saved, and the next screen takes it over; `Bridge.kt` answers the calls of `core/system.dart`.
- **Notifications:** "ready" and "on this phone" (`android/notices.dart`), while the app runs; there is no push. A tap comes back
  through `opened` in `core/incoming.dart`. Android asks for the permission when the first file is saved.
- **On a phone:** debug builds are a separate app, "GetALoad dev", and leave the released one alone.
- **Pictures of the Android screens without a phone:** a widget test with the Roboto and MaterialIcons fonts of the Flutter SDK can render `AndroidShell` to a PNG.
- **A row that can be clicked must not contain a progress bar for screen readers** (`ExcludeSemantics`): in the browser
  the whole row becomes a progress bar then, and clicks on it do nothing.
- **Window sizes:** `WindowSize.of(context)`, never a number of pixels in a screen.

- **Server control:** a person's sign-in token reaches only their own data. Server-wide changes use the device's
  admin key (`Server.adminKey`, from a `sudo getaload admin` code in Settings, Server control): build those calls with
  `Api(server.asAdmin)`. A refused admin key never signs anybody out.
- **Watch progress:** one position per file per person, stored on the server as the preference `w_<hash>` (see
  `watch.dart`). Every place that plays a server file uses the identity `server:<url>::<path>` with `source` set, so
  Downloads, Files and Media share one position and one Continue watching entry. The player asks the server first and
  saves nothing before the resume point is reached.
- **Web client:** the same app, built into the server (below).

## Develop (on the Windows host, not Docker)

```
flutter analyze
flutter test
GETALOAD_TEST_URL=https://127.0.0.1:8080 GETALOAD_TEST_TOKEN=... flutter test   # also runs the live check against a test server
flutter build web --release --wasm --no-web-resources-cdn -o build/web_srv   # then in the server repo:
                                              # sh scripts/webapp.sh ../download_me_not_app/build/web_srv, preview "webui-users"
flutter build apk --release
```

Rules from the server repo apply: never commit tokens, keystores or personal data; test only
against our own local servers and content (rule 7).

## CI

Every push: format (`dart format -l 120`), analysis, tests, the web build and a debug APK (`.github/workflows/ci.yml`).

## Releases

Tag `vX.Y.Z` and push the tag: `.github/workflows/release.yml` builds the APKs signed with the release key (repo
secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`; alias `getaload`), checks the signature and publishes
them with `checksums.txt`. Installed apps find the release under Settings, About this app. Local builds are signed
with the debug key and cannot update a release install. After an app release, the server repo bundles it as the web
client: set `internal/webui/APP_VERSION` to the tag, then release the server.
