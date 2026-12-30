# Developing the getaload app

## Layout

`main.dart` picks the web or the Android app, once. What belongs where (`test/structure_test.dart` checks it):

| Folder | Holds | Must not know |
|---|---|---|
| `core/` | Server client (`api`, `transport*`; pinned on Android, fetch on web), saved servers, this device's choices (`settings`), what kind of device this is (`device`), links from other apps (`incoming`), sizes and times in words (`format`) | Screens |
| `shared/` | Everything both products show: downloads (`jobs`, `add`), `files`, media (`library`), `player` with its subtitles and proxy, `discover`, settings pages, signing in (`pair`), menus, rows and dialogs (`ui`), selecting with mouse and keyboard (`select`) | `web/`, `android/` |

## How a few things work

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
