---
name: iOS dev/prod split
overview: Use separate iOS build settings so Debug and Profile builds install as a separate "dev" app (own bundle ID, home-screen name and app group) next to the Release "prod" app. The installed data-collection app is never replaced by development builds.
todos:
  - id: pbxproj
    content: Update Runner Debug/Profile/Release build settings in project.pbxproj (bundle ID, entitlements, APP_DISPLAY_NAME)
    status: completed
  - id: infoplist
    content: Set CFBundleDisplayName to $(APP_DISPLAY_NAME) in Info.plist
    status: completed
  - id: entitlements
    content: Create Runner-Dev.entitlements with the .dev app group
    status: completed
  - id: banner
    content: Wrap MaterialApp in lib/main.dart with a 'DEV' Banner when !kReleaseMode and hide the default DEBUG banner
    status: completed
  - id: verify
    content: Verify resolved build settings per configuration, run flutter analyze and flutter build ios --debug --no-codesign
    status: completed
isProject: false
---

# iOS dev/prod split via build settings

## Result
- **dev** (Debug and Profile, from `flutter run` or `flutter run --profile`): bundle ID `com.PhoHale.flutterEmotivLogger.dev`, home-screen name "Emotiv Logger DEV", app group `group.com.PhoHale.flutterEmotivLogger.dev`
- **prod** (Release, from `flutter run --release`, `flutter build ipa` or an Xcode Archive): stays exactly as it is today, with `com.PhoHale.flutterEmotivLogger`, "Flutter Emotiv Logger" and `group.com.PhoHale.flutterEmotivLogger`

- The **dev** app also shows a "DEV" corner banner over the whole UI.

The Android and macOS projects and the Podfile are not touched. The only Dart change is the banner. No `--flavor` flag is needed.

## Changes

1. [ios/Runner.xcodeproj/project.pbxproj](ios/Runner.xcodeproj/project.pbxproj), Runner target only (the Profile block around line 485, Debug around line 675, Release around line 700):
   - Debug and Profile: `PRODUCT_BUNDLE_IDENTIFIER = com.PhoHale.flutterEmotivLogger.dev;`, `CODE_SIGN_ENTITLEMENTS = "Runner/Runner-Dev.entitlements";`, `APP_DISPLAY_NAME = "Emotiv Logger DEV";`
   - Release: add `APP_DISPLAY_NAME = "Flutter Emotiv Logger";` and leave everything else alone
   - Leave the RunnerTests target unchanged

2. [ios/Runner/Info.plist](ios/Runner/Info.plist): change `CFBundleDisplayName` to `$(APP_DISPLAY_NAME)`

3. New [ios/Runner/Runner-Dev.entitlements](ios/Runner/Runner-Dev.entitlements): a copy of [ios/Runner/Runner.entitlements](ios/Runner/Runner.entitlements) with the app group changed to `group.com.PhoHale.flutterEmotivLogger.dev`

4. [lib/main.dart](lib/main.dart), in `EmotivAcquisitionApp.build`: show the banner whenever the build is not Release (`!kReleaseMode`). That matches the native split exactly, since Debug and Profile are dev and Release is prod, and it needs no extra plumbing or async calls. Turn off Flutter's built-in "DEBUG" ribbon so the two banners don't stack:
   ```dart
   return MaterialApp(
     navigatorKey: appNavigatorKey,
     title: 'Emotiv Acquisition',
     debugShowCheckedModeBanner: false,
     theme: ...,
     builder: kReleaseMode
         ? null
         : (context, child) => Banner(
               message: 'DEV',
               location: BannerLocation.topEnd,
               color: Colors.deepOrange,
               child: child!,
             ),
     home: const RootShell(),
   );
   ```
   Add `import 'package:flutter/foundation.dart';` for `kReleaseMode`. Debug and Profile builds on Android and macOS will show the banner too, which is fine because those are also non-production builds.

## Verify
- Check that the build settings resolve to the expected values:
  - `xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Debug -showBuildSettings | grep -E "PRODUCT_BUNDLE_IDENTIFIER|APP_DISPLAY_NAME|CODE_SIGN_ENTITLEMENTS"`
  - Run the same command with `-configuration Release` and confirm the prod values are unchanged
- Run `flutter analyze lib/main.dart`
- Run `flutter build ios --debug --no-codesign` to confirm the project still compiles
- If a debug session is running, hot restart it and confirm the "DEV" banner shows

## Manual step (signing)
- Open `ios/Runner.xcworkspace` in Xcode, go to Runner, then Signing & Capabilities, and select the Debug configuration. Automatic signing with team `45LPKK982V` will register the new App ID and app group. This step needs your Apple Developer account.
- Then run `flutter run` on the device. "Emotiv Logger DEV" should appear next to the existing app.

## Usage notes
- Don't use `--release` while iterating, because Release still targets the prod app.
- For untethered testing on the device, use `--profile`. A Debug build won't relaunch from the home screen once it's disconnected from the debugger.
