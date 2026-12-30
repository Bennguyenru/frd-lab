# FRD Lab for iPhone and Android

Both apps wrap the web app in the parent folder with [Capacitor](https://capacitorjs.com). The web files are packed inside the app, so **a change to the site reaches the apps only with a new version**. What the apps add is in `native.js`: reminders kept by the phone, the share sheet for exports, the status bar, the back button and, on Android, a notice when a newer file is out.

* App ID: `io.github.bennguyenru.frdlab` (cannot change after the first release)
* Needs Node 24. iPhone: a Mac with Xcode 26 or later. Android: JDK 21 and the Android SDK (platform 37).

## New version

1. Raise the version: `versionCode` and `versionName` in `android/app/build.gradle`; `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `ios/App/App.xcodeproj/project.pbxproj`; `androidVersion` in `../config.js`; `../download/version.json`.
2. `npm ci && npm run sync`
3. **Android**: `cd android && ./gradlew assembleRelease`, then copy `app/build/outputs/apk/release/app-release.apk` to `../download/frd-lab.apk`.
4. **iPhone**: open `ios/App/App.xcodeproj` in Xcode, Product > Archive, then Distribute App > App Store Connect.

`python3 resources/make-icons.py` redraws the icons and launch images.

## Signing key for Android

`android/keystore.properties` (never committed) holds `storeFile`, `storePassword` and `keyAlias`. **Keep the key**: phones only accept an update signed with the same key, and a lost key means everyone has to remove the app and install it again.
