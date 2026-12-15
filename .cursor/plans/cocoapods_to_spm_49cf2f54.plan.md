---
name: CocoaPods to SPM
overview: Remove CocoaPods from the iOS and macOS runners. Plugins and the Flutter engine already build through Swift Package Manager on Flutter 3.47.9; the only CocoaPods-only piece is iOS Dropbox, which will become a local plugin package that compiles ObjectiveDropboxOfficial 7.4.2 from a git submodule.
todos:
  - id: dropbox-spm
    content: Add path-based dropbox_client with Package.swift, ObjectiveDropboxOfficial submodule target, and OAuth bridge
    status: completed
  - id: deintegrate
    content: pod deintegrate iOS and macOS, delete Podfiles, and strip leftover Pods references from xcconfigs, workspaces, and RunnerTests
    status: completed
  - id: verify-builds
    content: Confirm pub get does not recreate Podfiles and that iOS simulator and macOS debug builds succeed
    status: completed
isProject: false
---

# Convert iOS and macOS from CocoaPods to SPM

Flutter 3.47.9 already builds both runners with Swift Package Manager (`swift_package_manager_enabled` is true for iOS and macOS). CocoaPods is only still in the loop because one iOS plugin cannot be an SPM package yet, and because the Podfiles were never deleted.

`environment.sdk: ^3.10.0` in [pubspec.yaml](pubspec.yaml) is a Dart SDK floor: Dart 3.10.0 up to the next major. [.fvmrc](.fvmrc) pins Flutter 3.47.9, whose bundled Dart is 3.13.7, and [pubspec.lock](pubspec.lock) already requires Dart `>=3.13.0 <4.0.0`. This migration stays on that Flutter pin.

```mermaid
flowchart LR
  subgraph today [Today]
    Gen[FlutterGeneratedPluginSwiftPackage]
    Pods[CocoaPods]
    Pods --> DropboxPod[dropbox_client pod]
    Pods --> SdkPod[ObjectiveDropboxOfficial 7.4.2]
    Pods --> EnginePod[Flutter or FlutterMacOS pod]
  end
  subgraph next [After]
    Gen2[FlutterGeneratedPluginSwiftPackage]
    Gen2 --> DropboxSpm[dropbox_client package]
    DropboxSpm --> SdkSpm[ObjectiveDropboxOfficial target]
    Gen2 --> EngineSpm[FlutterFramework package]
  end
```

macOS plugins are already all SPM. [macos/Podfile.lock](macos/Podfile.lock) contains only the `FlutterMacOS` placeholder pod. iOS lockfile contains only `dropbox_client`, `ObjectiveDropboxOfficial` 7.4.2, and the `Flutter` placeholder. `liblsl` is a Dart native asset, not a pod.

Flutter keeps running `pod install` for as long as [ios/Podfile](ios/Podfile) or [macos/Podfile](macos/Podfile) exists. It stops creating a Podfile only when every plugin with native code has `ios/<name>/Package.swift` or `macos/<name>/Package.swift`. That is the gate for this migration.

## 1. Local SPM `dropbox_client`

Copy pub.dev `dropbox_client` 1.2.2 into [packages/dropbox_client](packages/dropbox_client) and point [pubspec.yaml](pubspec.yaml) at it:

```yaml
dropbox_client:
  path: packages/dropbox_client
```

Keep the Dart API and the Android plugin as they are. Do not copy the plugin example app.

Add the Swift package where Flutter looks for it: `packages/dropbox_client/ios/dropbox_client/Package.swift`. Move `ios/Classes` into `Sources/dropbox_client` with public headers under `include/`. Delete `ios/dropbox_client.podspec` so the plugin is SPM-only. Product name must be `dropbox-client` (Flutter links the hyphenated product). Depend on `FlutterFramework` at `../FlutterFramework`, same as the other plugins. Minimum iOS 15.0, matching the app.

Pin the Dropbox Objective-C SDK as a git submodule **inside that package directory**, so Flutter’s symlink of `ios/dropbox_client` still contains the sources:

- Path: `packages/dropbox_client/ios/dropbox_client/Vendor/dropbox-sdk-obj-c`
- URL: `https://github.com/dropbox/dropbox-sdk-obj-c.git`
- Tag: `7.4.2`

Second target `ObjectiveDropboxOfficial` compiles `Vendor/dropbox-sdk-obj-c/Source/ObjectiveDropboxOfficial` (iOS platform sources plus shared sources; skip any macOS-only tree in the tag). Link `Foundation`, `UIKit`, `SafariServices`, and `SystemConfiguration`. Ship `PrivacyInfo.xcprivacy` as a resource. Header search paths must make `#import <ObjectiveDropboxOfficial/ObjectiveDropboxOfficial.h>` work, which is what [DropboxPlugin.m](ios/Runner/GeneratedPluginRegistrant.m) and the plugin sources use. The CocoaPods checkout imports public headers as quoted names from a flat umbrella, so the first simulator compile is expected to need header-path adjustments.

Add a small public ObjC bridge on the `dropbox_client` target, `DropboxOAuthBridge`, that calls `DBClientsManager.handleRedirectURL`. Switch [ios/Runner/AppDelegate.swift](ios/Runner/AppDelegate.swift) and [ios/Runner/DropboxFlutterSceneDelegate.swift](ios/Runner/DropboxFlutterSceneDelegate.swift) from `import ObjectiveDropboxOfficial` to `import dropbox_client` and call that bridge. Runner then does not need its own package reference to the SDK.

Add one setup line to the existing README steps: `git submodule update --init --recursive`. A clone without the submodule cannot compile the iOS Dropbox target.

## 2. Remove CocoaPods integration

Do this only after `dropbox_client` has a `Package.swift` and `fvm flutter pub get` has refreshed `.flutter-plugins-dependencies`. Otherwise Flutter will recreate the Podfile on the next build.

In `ios/` and `macos/`, with the Podfile still present:

- `pod deintegrate`
- Delete `Podfile` and `Podfile.lock`
- Delete generated `Pods/` (already gitignored)

`pod deintegrate` removes `[CP] Check Pods Manifest.lock`, `[CP] Embed Pods Frameworks`, `Pods_Runner.framework`, and the Pods xcconfig file references. Confirm nothing named `Pods_` or `[CP]` remains in either `project.pbxproj`.

Then match the Flutter 3.47 templates:

- [ios/Flutter/Debug.xcconfig](ios/Flutter/Debug.xcconfig) and [ios/Flutter/Release.xcconfig](ios/Flutter/Release.xcconfig) become only `#include "Generated.xcconfig"`
- [macos/Flutter/Flutter-Debug.xcconfig](macos/Flutter/Flutter-Debug.xcconfig) and [macos/Flutter/Flutter-Release.xcconfig](macos/Flutter/Flutter-Release.xcconfig) become only `#include "ephemeral/Flutter-Generated.xcconfig"`
- Remove the `Pods/Pods.xcodeproj` file ref from [ios/Runner.xcworkspace/contents.xcworkspacedata](ios/Runner.xcworkspace/contents.xcworkspacedata) and [macos/Runner.xcworkspace/contents.xcworkspacedata](macos/Runner.xcworkspace/contents.xcworkspacedata) if deintegrate left it

iOS `RunnerTests` currently uses `Pods-RunnerTests.*.xcconfig` as its base configuration. After deintegrate, clear those base-configuration references so the test target does not point at deleted files. macOS has stale `Pods_RunnerTests` references and no test target; deintegrate should drop them.

Custom Podfile behavior does not need a new home:

- `PERMISSION_NOTIFICATIONS=1` already defaults on in the `permission_handler_apple` SPM manifest. The Podfile flag only applied to leftover pod targets.
- `IPHONEOS_DEPLOYMENT_TARGET` 15.0 is already set on the Runner project.
- The `lsl.framework` `CFBundleShortVersionString` patch scanned Pods and plugin symlinks. Current liblsl is a native asset, not that embedded framework.

## 3. Verify

- `fvm flutter pub get` does not recreate `ios/Podfile` or `macos/Podfile`
- Generated `ios/Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage/Package.swift` lists `dropbox_client`
- `fvm flutter build ios --simulator --debug`
- `fvm flutter build macos --debug`

OAuth against a live Dropbox account is not part of this check. The compile has to get through `DBClientsManager.handleRedirectURL` via the new bridge.