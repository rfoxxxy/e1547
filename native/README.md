# Native e1547

P0–P7 native implementation is integrated; local P8 validation and independent artifact generation are recorded below. Both apps have native onboarding, identities, browsing/media/cache screens, post editing, pools and community workflows on an API-only Kotlin Multiplatform module. Android follows/notifications, durable queues, SAF/sharing, settings/privacy, diagnostics and native backup are integrated, with final API32/API37 emulator receipts below. iOS queues, settings, privacy, diagnostics and own-app backup are integrated. Browse uses a permanently visible native search field on iOS27 and iOS18; other collections keep their own native searchable field. iOS18 retains native upper search and pull-to-reveal collection drawers. Search stays on the existing screen and keeps the submitted query visible. The Flutter project remains the behavior reference. Local build and interaction evidence below does not establish full feature parity or release readiness.

| Module | Responsibility |
|---|---|
| `shared-api` | HTTP, wire models, serialization, typed failures and cancellable requests; OkHttp on Android, Darwin on iOS |
| `androidApp` | Compose/Material 3 Expressive UI, Coil/Telephoto, Media3 and Room 3 with BundledSQLiteDriver |
| `iosApp` | SwiftUI with native system styling, Kingfisher, UIScrollView zoom, AVPlayer and a Swift `async throws` API adapter |
| `contract-fixtures` | Small synthetic JPEG, PNG, animated GIF, WebP, large JPEG, H.264 MP4 and VP9 WebM files used by both apps |

Application IDs are `cc.neonteam.e1547` and `me.alexsyw.e1547`. Minimum systems are Android 12L/API 32 and iOS 18. Android targets API 37 and compiles against 37.1. iOS uses SDK 27.1, with Liquid Glass supplied by system controls on iOS 26+ and native styling on iOS 18. Shared UI, shared application state, old-app data import and extra iOS video decoders are not part of this architecture.

Both apps reuse the reference Android icon artwork. All 16 Android launcher resources are copied unchanged; iOS uses the existing 1024-pixel rendition of that same artwork. App-authored text is English in `strings.xml` / String Catalogs. Android advertises only `en` through `localeConfig`; iOS declares English as its development/supported localization. System app-language selection can become visible when additional real translations are added.

## Reference sync (2026-12-02)

The behavior reference is Flutter `master` at `a7e9c5db`. Ported from it:

- e621 post format v2: posts are bare objects/arrays with `files`, `stats`, `has`; requests send `v2=true&mode=extended`. The availability probe is `HEAD /posts.json?limit=1` (e621 answers 404 for `/status.json`).
- Relock after the app has been hidden for an hour; a new activity/scene after the old one ended starts locked.
- Task lane dedupe, download filename limits, case-insensitive follow lookup.
- Tag category colors and status marks, description fold, "From the artist" (`/posts/{id}/similar/artist.json`), child-post galleries, metatag suggestions (incl. user names via `/users.json`), source favicons, pool cover cards, profile stats, refresh notes, comment/forum avatars, image load progress, hero/zoom transition with drag-down to close (Android setting "Swipe to close"), tile state icons, uploads titles.

Fixtures follow the v2 shape: `contract-fixtures/behavior/server/posts.json` is a verbatim copy of the reference `test/_fixtures/posts.json`. Local gates at this point: Android 127 JVM tests and 149/149 + 1/1 instrumentation on an API 37 emulator; iOS 341/341 unit tests on iOS 27.0, 340 + 1 skip on iOS 18.6, and the UI suite on iOS 27.0. Before running `test_ios.py` after shared-api changes, delete `shared-api/build/xcode-frameworks`: it precedes the fresh framework in `FRAMEWORK_SEARCH_PATHS`.

## Pinned toolchain

The dependency graph was resolved on 2026-10-17. On 2026-10-20, the iOS toolchain moved to Xcode/SDK 27.1; validation targets are the existing iPhone 17 Pro on iOS 27.0 and iPhone 16 Pro on iOS 18.6. Historical 26.5 receipts below do not establish iOS 27 acceptance. The Gradle version catalog, dependency lockfiles and Swift `Package.resolved` record the graph. Material 3 is the intentional Expressive preview dependency.

| Component | Version |
|---|---|
| JDK / Gradle / AGP | 27 / 9.8.1 / 9.4.1 |
| Kotlin / KSP | 2.4.21 / 2.3.12 |
| Ktor / Coroutines / Serialization | 3.6.0 / 1.11.0 / 1.11.0 |
| Compose BOM / resolved core / Material 3 | 2026.09.00 / 1.12.1 / 1.5.0-beta01 |
| Activity / Lifecycle | 1.13.0 / 2.11.0 |
| Coil / Telephoto / Media3 | 3.6.3 / 0.19.0 / 1.11.1 |
| Room 3 / SQLite | 3.0.3 / 2.7.1 |
| AndroidX Test runner / Espresso | 1.7.0 / 3.7.0 |
| Navigation 3 / DataStore / Hilt / Paging | 1.2.0 / 1.2.1 / 2.60.1 / 3.5.3 |
| AndroidX Browser | 1.10.0 |
| WorkManager | 2.12.0 |
| Xcode / iOS SDK / Swift compiler | 27.1 / 27.1 / 6.4 |
| Swift language / concurrency checking | 6 / complete |
| Kingfisher | 8.13.0 |
| Interactive build, test and device tools | Official Apple Xcode MCP |

The Gradle distribution SHA-256 is pinned in `gradle-wrapper.properties`. The wrapper JAR was generated by that verified distribution; its SHA-256 is `3b8a25775a69158b5ad2b1d17a80a88dc7b40a352a73eb27d06c612a7ce68e98`. JDK 27 runs the build; Android/JVM bytecode remains Java 17.

WorkManager 2.12.0 was checked against the [official stable release notes](https://developer.android.com/jetpack/androidx/releases/work#2.12.0) on 2026-10-18 for the native background-work integration.

## Build and verify

Run the following from the repository root. Select an installed JDK 27 with `E1547_JAVA_HOME` (or `JAVA_HOME`); the wrapper helper rejects other major versions. Set `ANDROID_HOME` to the SDK or put `sdk.dir` in ignored `native/local.properties`. Install `platforms;android-37.1` and `build-tools;37.0.0`. Kotlin/Native builds require macOS and the selected Xcode 27.1 installation.

```sh
native/scripts/gradle.sh \
  :shared-api:jvmTest :shared-api:testAndroidHostTest \
  :androidApp:testDebugUnitTest :androidApp:assembleDebug :androidApp:assembleDebugAndroidTest :androidApp:lintDebug

# On Apple silicon macOS with Xcode 27.1:
native/scripts/gradle.sh \
  :shared-api:iosSimulatorArm64Test \
  :shared-api:linkDebugFrameworkIosSimulatorArm64 \
  :shared-api:linkDebugFrameworkIosArm64
python3 native/scripts/test_ios.py --runtime 27.0
```

`test_ios.py` uses Apple command-line tools for unattended CI and selects the existing iPhone 17 Pro on iOS 27.0 or iPhone 16 Pro on iOS 18.6 (or an explicitly provided UUID) and owns a loopback fixture server on port 18087. It uses the already-built matching SharedAPI framework. Install the runtime first; `--runtime 18.6` verifies the older supported UI. `--external-server` reuses an explicitly started server. To use the app's API probe interactively, run `python3 native/scripts/fixture_server.py` alongside the iOS simulator. Images and videos are bundled and work without that server.

Use `--simulator-id <existing-UUID>` to target a particular device and `--derived-data-path <path>` to reuse a matching build. The separate `--scheme E1547-UI` runs native interaction tests serially. Its explicit DEBUG launch creates an in-memory synthetic account, private preferences and a unique localhost fixture namespace; normal app data, Keychain and OS notifications are not used. UI tests operate real controls and the local WKWebView verification page. Fixture audits count accepted mutations, so a challenged attempt followed by one explicit retry is one committed edit, not one HTTP attempt.

The loopback server also supports stateful post/community writes with the synthetic `reader:test-key` account. `X-Fixture-Session` isolates a run; `POST /__reset` resets only that session. `X-Fixture-Data: workflow` adds a connected pool (`900001`, deliberately containing a missing post), owned comment/reply and locked topic. `X-Fixture-Scenario: fail-write`, `fail-vote`, or `delayed-write` exercises failure recovery and a completed write whose response arrives late. `X-Fixture-Scenario: challenge-write` permits sign-in but requires the local verification cookie before writes. `GET /__mutations` exposes successful synthetic fields, without credential headers. The HTTP/1.0 server explicitly advertises connection closure. Recorded source fixtures are never modified. Run its 22 HTTP checks with `python3 -m unittest discover -s native/scripts -p 'test_fixture*.py'`. This fixture intentionally implements only the search/filter subset used by native integration checks, not the full production query engine.

For interactive development, use the official Apple Xcode MCP with `native/iosApp/E1547.xcodeproj`, scheme `E1547`. Select the existing iPhone 17 Pro or iPhone 16 Pro; do not create replacement simulators. The standalone scripts use `xcodebuild`, `simctl` and `xcresulttool` for CI, with no third-party XcodeBuildMCP dependency. Its normal build phase invokes Gradle to produce the matching framework. GUI Xcode needs JDK 27 discoverable by `/usr/libexec/java_home`, or `E1547_JAVA_HOME` in its environment. `SKIP_KOTLIN_BUILD=YES` is only for a matching prebuilt framework. The iOS [README](iosApp/README.md) records platform-specific probes.

The Android APK is `native/androidApp/build/outputs/apk/debug/androidApp-debug.apk`. The Android runner requires an explicit serial, builds and installs matching app/test APKs, and parses instrumentation results rather than trusting adb's exit code. Set `ANDROID_HOME`/`ANDROID_SDK_ROOT` or make `adb` available on PATH:

```sh
# CI baseline: excludes the two classes requiring a real DocumentsUI grant.
python3 native/scripts/test_android.py \
  --serial "${E1547_ANDROID_SERIAL:?Select an emulator}" --skip-saf

# Local SAF acceptance: first choose a download folder in the app's Settings.
python3 native/scripts/test_android.py \
  --serial "$E1547_ANDROID_SERIAL" --include-saf --reuse-apks
```

`--skip-saf` is the default and explicitly excludes `DownloadSafTest` and `FileArtifactRecoveryTest`; it does not claim SAF coverage. `--include-saf` checks for an existing persisted write grant and never fabricates permission. On API33+, the runner grants notification permission for baseline tests, separately revokes it for the single denial case, then restores the original permission. That phase is inapplicable on API32. `--reuse-apks --app-apk <path> --test-apk <path>` installs an existing matching pair without rebuilding. Each run writes SHA256 inputs, per-phase logs/counts and `summary.json` to a new `native/artifacts/android-runtime-*` directory; failed, empty or incomplete instrumentation returns failure even if adb exits 0. Android tests use loopback servers and temporary databases; real SAF tests clean their own files.

The iOS jobs use the [official Xcode 27 runner image](https://github.blog/changelog/2026-10-15-xcode-27-runner-image-generally-available/) and select Xcode 27.1. The [native CI workflow](../.github/workflows/native-validation.yml) builds/lints Android, runs Android instrumentation on API 32 and API 37 with 16 KiB pages, and builds/tests the Apple-silicon iOS target against SDK 27.1. Device compilation is unsigned. The workflow has not yet run remotely; local results are recorded below.

## Artifact generation

The manually dispatched [native artifact workflow](../.github/workflows/native-artifacts.yml) is separate from validation and publishing. It prepares a debug APK, unsigned release APK/AAB, a simulator application and an unsigned iOS archive, with SHA-256 manifests. Local equivalents:

```sh
python3 native/scripts/build_artifacts.py android --output native/artifacts/distribution/android
python3 native/scripts/build_artifacts.py ios --output native/artifacts/distribution/ios \
  --runtime 27.0 --simulator-id <existing-simulator-UUID>
```

Choose a new output directory for each run. iOS uses an existing simulator only to select the compile destination; it does not launch, reset or create one. `--derived-data-path` can reuse an idle build cache. The Android artifact gate requires both arm64-v8a and armeabi-v7a native libraries. Device artifacts remain unsigned until product signing and distribution are configured; an unsigned iOS archive is not an installable IPA. No command uploads a release or submits to a store.

The latest iOS P14 artifact checkpoint passed on 2026-10-19: `me.alexsyw.e1547` 0.1.0 (1), minimum iOS18, SDK26.5. `/private/tmp/e1547-p14-ios-final-artifacts/manifest.json` records the unsigned device archive and arm64 simulator Release app, including the ordinary native search-bar transition fix, onboarding/account refinements, native tag input, the legacy post-editor keyboard layout and follow/history selection. Both builds report zero compiler warnings/errors. Simulator ZIP SHA256 `178f9e67125cd000645ef765e25a1cc07af6e277e5ededc4714f423b07bd638b`; unsigned archive ZIP `03458311f79dc66abeabee009f5eeacaa0a3013c442e2aee3e3727165bd28b52`. Both hashes, identifiers, SDK/minimum OS and absence of Debug media fixtures were independently verified. `source-inputs.json` verifies the same 145 production/project files in the packaging source and the Debug test mirror. These supersede P13 artifacts. Remote CI, distribution signing and publishing have not occurred.

The latest Android P14 artifacts are recorded in `/private/tmp/e1547-p14-android-artifacts/manifest.json`: `cc.neonteam.e1547` 0.1.0 (1), minSDK32/targetSDK37, Debug APK and unsigned Release APK/AAB, retaining arm64-v8a, armeabi-v7a, x86 and x86_64. Debug SHA256 `77fabe52a79dd318cc1e1c0084c522aab06946e9f7dad1c6129d51d9058cc942`, Release APK `04f444b717d5b058d7a0f5187ca8874786b0b05ae77835477ab54b7eaa82ef8d`, AAB `ea9a51ea63c56b2b578e94682da242023f91b1f4bec5a40da01bfce757b1dfb4`. Hashes were independently verified; the visible API37 emulator uses this Debug app. P14 adds accepted follow/bookmark bulk management and History interactions; exact per-case receipts and remaining API32/physical checks are in `ACCEPTANCE.md`. Release lint reports zero errors and 54 warnings. This supersedes F31/F32 and the P8 distribution checkpoint preserved below. No release key, publishing or store delivery is configured.

New native update, support and community destinations remain unset by the owner's decision on 2026-10-18. Original-project links and bundled supporters are attribution. They must never deliver a Flutter binary as a native update. Remote release queries/channel filtering and donor feeds remain deferred until the new product provider and endpoints are configured.

## Local verification and remaining acceptance

The current Android F31/F32 report, `/private/tmp/e1547-f31-f32-report.json`, records **59 JVM tests**, successful Debug/Release builds and both lint variants. Focused Russian-first runtime gates pass **12/12 on API37** and **11/11 on API32**; separate cache-surface checks pass **3/3 per emulator**, and the 21-post notification grammar check passes **1/1 per emulator**. Cache checks cover measurement/clear failure and retry, blocked repeat clears, actual refill and active-share/durable-file preservation. The resource audit covers 604 strings and 12 plurals with Russian, Arabic and Japanese configurations and representative quantities; API37 explicit English app preference also passes 2/2. Quantity templates follow the supported language without changing application/system locale, while numbers keep the formatting locale. Original language state was restored. These focused receipts do not replace the earlier full-suite history or establish TalkBack/physical-device acceptance; the known resource-configuration lint warning is recorded in [ACCEPTANCE.md](ACCEPTANCE.md).

Android's earlier complete local gate passes **51 JVM tests**, Debug/test/unsigned Release builds and both lint variants. Existing ARM64 API32 `emulator-5582` passes **92/92 instrumentation/UI tests** in `/private/tmp/e1547-android-final-api32-full-runtime.log`; the explicit-serial runner repeats 92/92 with real SAF access in `/private/tmp/e1547-android-script-api32/summary.json`. API37/16KiB `emulator-5580`, using the workflow's disabled-animation configuration, passes **86/86 baseline + 1/1 notification-denied** in `/private/tmp/e1547-android-script-api37-ci/summary.json`. The test APK at that earlier checkpoint is `/private/tmp/e1547-android-p8-api32-final/test.apk`, SHA256 `40fa40e73ca1cf7d20cc3d1e63a67a5752cce07165964e96476a31a3b6c2f141`; only the API33-specific permission test received an SDK gate, leaving product APKs unchanged. CI excludes the two manual-grant SAF classes; local SAF receipts are separate. An earlier normal-animation Search footer-tap timeout was detected as a failing run; the unchanged isolated test and the full CI-configuration rerun passed. No automatic retries hide failures.

The earlier UI correction checkpoint passes **57 JVM tests** and affected native UI suites on API32/API37. All five selection controls toggle Select all/Deselect all; source URLs support long-press Copy/Open; the whole post page scrolls, with exact fullscreen return position and the same video player; Settings measures its actual database+WAL+SHM footprint. Seven affected cases pass on API32, with corresponding API37 cases and the corrected two-case detail gate passing. The expanded test APK is `/private/tmp/e1547-android-final-ui-checkpoint/test.apk`, SHA256 `c81bd3057c425ccf18bc3842ed4b6432d6b93aad747c4614915b5cd97d090358`; earlier full-suite receipts cover untouched behavior. The existing API37 emulator is kept visible through its live scrcpy window; it remains awake without changing power settings or restarting the AVD.

Android emulator UI evidence includes real folder selection/original saves, bulk favorite/unfavorite, the native Share chooser, backup export/replacement preview/Cancel, Logs/About, PIN/device-credential flows, actual incognito IME flags, a 2400x1600 window with navigation rail, Light/Dark and fontScale1.6. These are distinct from physical Android, tablet, TalkBack, complete non-English-device and measured hardware-performance acceptance. **On API37, PIN-only protection does not hide a live Overview tile while the activity remains RESUMED**; its stored thumbnail is blank after Home/STOPPED, and explicit Secure display conceals immediate Overview. API32 deliberately keeps FLAG_SECURE while any app lock is configured, even after unlock; that behavior and cleanup after removing a temporary PIN were verified. Native device-credential fallback is not physical biometric recognition. See the [feature acceptance matrix](ACCEPTANCE.md) for per-feature coverage and remaining boundaries.

The 2026-10-19 iOS source update adds honest cache calculating/clearing/error/retry states, actual remainder/refill measurement and entry/foreground refresh. Cleanup preserves Kingfisher backend directories and durable files. Database size asynchronously counts unique configured DB/WAL/SHM paths and reports Unavailable/retry for read failures. Account editing cannot save an empty credential snapshot after an initial vault failure; it requires a successful retry. Pool/reply/unseen labels now use English numeric plurals, preserving the unseen `+` threshold, and range sliders distinguish Minimum/Maximum. The final full unit/hosted suite passes **259/259 on iOS26.5**. iOS18.6 passes **256 with one iOS26-only skip**, followed by **9/9 affected editor cases** after the final native-input publication correction. These include `CacheStorageTests`, `DatabaseSizeTests`, `IdentityEditorTests`, `NativeLocalizationTests` and Unicode/input-state coverage. The quantity resolver separates supported-language grammar from regional number formatting; compiled strings and actual SwiftUI labels pass ru/fr/ar checks. Real Settings size/clear/refill also passes on both simulators. The actual Files export/import/preview/cancel/restore flow, exact long DText input and links/anchors, third-page reply/profile Back, largest-Type author layout, landscape post insets, PIN-over-editor and source copying pass on both simulators. The DText editor uses native UITextView to avoid stale Swift String.Index selections and input feedback while typing. Current per-case UI receipts and remaining field/VoiceOver checks are distinguished in the acceptance matrix.

The reviewed iOS P7 checkpoint passes 190 tests on iOS 18.6, with one iOS-26-only hosted gallery case skipped. This includes transactional native backup validation/replacement, durable preference replay after missing defaults, account/credential isolation, PIN state, queues and diagnostics. Real native UI checks on both 18.6 and 26.5 cover long-press opening of the selected scrolled post, return position, adjacent grid hit areas, Photos add-only saving and PIN locking above a presented editor after background/foreground. The mixed/all-favorites queue interaction passes on both versions; Favorites refreshes after accepted removals. The iOS 18 P6 UI gate passes all four scenarios. These use synthetic local accounts and private test storage. The earlier P8/P9 bottom-search design and preference were superseded by the owner-approved native upper search placement; their coordinator-specific receipts describe historical code. Browse retains independent Home/Hot feeds and pool/profile post lists retain loaded pages and scroll positions after gallery Back. Current search and interaction receipts are recorded in the acceptance matrix. Physical iPhone 12 checks are skipped at the user's request.

Both release variants of SharedAPI now compile for iOS ARM64 and Simulator ARM64. Physical-device timing, OS background scheduling/expiration, real biometric prompts, iPad/tablet accessibility, final distribution signing and remote CI execution remain separate acceptance steps.

### Earlier foundation checks

Historical Android P8 artifact generation passed on 2026-10-18. `/private/tmp/e1547-p8-android-artifacts-final-ui/manifest.json` records `cc.neonteam.e1547` 0.1.0 (1), minSDK32/targetSDK37, Debug APK and unsigned Release APK/AAB, all four ABIs and no Release contract/media fixtures. Debug SHA256 `fef1f6c32955f0ea1b58f4a5ef039f8848874267df1729cef2ea7aeec00afd2b`, Release APK `be62ffb34f29288db08568ac4b217ed599b939e54eddb2399938c291eb849b65`, AAB `099344d9dcc2d39fb32fe717b92f491cfd858d4ee2907d7c40552cda2e7e98e8`. Root verified their bytes/checksums. The F31/F32 manifest above is the newer distribution checkpoint.

Earlier incremental checks (2026-10-18; superseded for Android by the final receipts above): 32 shared API contract tests pass on JVM, Android host and iOS Simulator ARM64, including UTF-8 auth, cookie merging, origin restrictions, challenge classification, strict blacklist metadata, exact multipart fields, favorites/votes the ticket-only 302 contract, and bounded GET/HEAD transport recovery without replaying writes. iOS P1 has 27 passing XCTest probes on both iOS 18.6 and 26.5; Android P1 storage/secret/restart probes pass on API 37. Protected video rendering and paused seeking pass with a displayed AVKit controller on iOS 18.6; the fixture verifies scoped credentials and byte ranges. Both native DText parsers independently pass all 162 canonical AST cases in standalone runs; rendering/editor integration is still being verified. The expanded iOS suite passes 68 tests on iOS 18.6, with a further 16 bridge/workflow checks after the read-recovery update. Native post context menus support opening, sharing, copying the post link and original-file export; authenticated sessions also expose favorite/vote actions. Context-menu previews and opening the selected post were checked on iOS 18.6 and 26.5. On iOS 26.5, original export reached the system Files picker; actual swiping and a fullscreen page change retained the matching image, metadata and post ID after returning. A separate hosted UI test verifies the real horizontal offset for initial and subsequent selection. These are incremental results, not a declaration that P1–P8 are complete.

Current interaction direction: wide bottom flow actions at normal native height; iOS 26 uses `safeAreaBar` without a rectangular material backdrop, with local Liquid Glass footer morphing and native page transitions. Skip stays visible and setup titles identify their stage. Android uses its own amber/neutral Material 3 Expressive system, directional setup/navigation motion and bottom bar/rail. Representative populated browse/detail screens remain part of ongoing visual acceptance.

- Shared API: five contract tests passed on each of JVM, Android host and iOS Simulator ARM64. Nullable URLs, equal-resolution format alternatives, typed errors, cancellation reaching the HTTP engine and disposal suppressing callbacks are covered.
- Android: Debug app/test APKs build, lint reports zero errors, and all 11 instrumentation probes passed on an API 37 emulator with 16 KiB pages. Espresso 3.7.0 avoids the removed InputManager reflection path. The GIF probe checks Coil's wrapped animated drawable rather than assuming an unwrapped result.
- iOS: 13 XCTest probes passed on iOS 26.5 and 18.6 simulators. Unsigned device ARM64 compilation and the normal simulator build with the Xcode-to-Gradle framework phase also passed. No physical-device installation is implied.
- Media: both clients decode JPEG/PNG/GIF/WebP and the 4096-square JPEG. iOS downsampling and UIScrollView zoom are checked. Android's double-tap probe verifies a rendered zoom change and return to the grid; raw screenshot comparison confirms that the toolbar and footer stay unchanged. Media3 rendered real MP4/WebM frames; AVPlayer played and sought the MP4 alternative while preserving original WebM metadata and original-byte export. No-compatible-MP4 exposes unsupported/export/external-open controls.
- Storage: the actual Android bundled driver round-trips two Unicode columns independently exceeding 2 MiB, preserves them after reopen, and passes rollback/paged-ID checks. Native account stores, SwiftData workflows and backup round-trips belong to later feature stages.
- WebView: loopback probes verify HttpOnly cookie access and custom user-agent propagation on both systems. They do not prove live challenge recovery or transfer of a real service session.
- Associated domains: public GET checks on 2026-10-17 returned 404 for both e621 association paths and e926's `/.well-known/apple-app-site-association`; e926's root association path returned 403. No valid association for `me.alexsyw.e1547` was established. No Associated Domains entitlement is declared. External Universal Links require cooperation from the domain owner and the final signing identity.
- No heavy custom animation was needed. Physical-device playback, gestures, memory, live challenge recovery, external links and release signing remain later acceptance work. Android's final API32/API37 emulator receipts are recorded above; remote CI remains unexecuted.

The [migration plan](../docs/superpowers/plans/2026-10-17-native-migration.md) and [feature inventory](../docs/superpowers/specs/2026-10-17-native-feature-inventory.md) define P1–P8. Cache size and clearing remain required on both platforms in P2; these P0 probes are not the final Settings or browsing UI.
