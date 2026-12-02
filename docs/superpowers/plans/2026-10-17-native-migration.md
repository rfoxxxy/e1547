# Native Android and iOS Migration Implementation Plan

**Date:** 2026-10-17

**Owner scope update (2026-10-21):** Continue all remaining functional parity, lifecycle, accessibility and native design work. Release work is deferred and owner-controlled: do not initiate distribution/signing/publishing, release packaging or remote release workflows without a new explicit request. Use Debug builds and synthetic fixtures for development acceptance. Android Fold must have a phone layout when folded and a tablet layout when unfolded, with edge-to-edge system bars and correct IME/content insets in both. PIN/biometry and Secure display remain independent, as in the reference; an unlocked app with only PIN configured must permit ordinary screenshots on every supported Android version.

**Behavioral parity includes lifecycle:** Compare committed versus unsubmitted input, Cancel and interactive dismissal, account isolation, cold relaunch, History/deep-link reopening and route-local versus global preferences. A screen existing is insufficient. Home restores the last committed account-specific expression (`lib/post/widget/search/home.dart`); Hot and contextual searches must not overwrite Home. Explicitly clearing and submitting Home must persist the empty expression, while an unsubmitted draft must not replace the committed expression.

**Reference:** Flutter 21.0.1+103, commit `c382cace81a5d41f10e5c51e2f1ad6590c9cb3b4`

**Status:** P0–P7 implementation is integrated on both native clients. Local P8 contract/state/UI gates and unsigned independent artifacts are available; the [platform acceptance matrix](../../../native/ACCEPTANCE.md) records exact results and remaining field/accessibility permutations. P14 restores the ordinary visible native search bar on iOS26 Browse and corrects its glass disappearing during post return; ordinary and interactive/cancelled transitions have frame-by-frame simulator evidence. Other collections retain native searchable fields. Home/Hot stays inside Browse, pool/profile post lists retain state on Back, Android post media scrolls with the whole page, and both clients support Select all/Deselect all and source-link copying. Search remains on its owning screen; no dedicated Search tab or copied content surface is used. P14 complete post-editing scenarios and bulk follow/history interactions pass on both supported iOS simulators; exact per-case receipts and remaining field acceptance are recorded in the matrix. Onboarding/account scenarios pass on both supported iOS simulators; Android follow/history interactions have scoped API37 acceptance. Artifact versions and exact receipts are recorded separately in the acceptance matrix. The owner explicitly skipped physical iPhone12 checks and left native product endpoints unset. Remote CI, distribution signing and publishing have not occurred.

**Goal:** Reimplement all existing mobile user functions in two independent native applications, sharing only the remote API layer through Kotlin Multiplatform.

**Architecture:** KMP provides HTTP contracts, request/response models, serialization, authentication protocol and transport errors. Android and iOS independently own application logic, state, navigation, persistence, background work, media and presentation. Both use the same behavioral fixtures and parity criteria, without a shared UI or shared ViewModels.

**Tech stack:** Kotlin Multiplatform, Ktor and kotlinx.serialization for API; Kotlin/Jetpack Compose/Material 3 Expressive on Android; Swift/SwiftUI/Liquid Glass on supported iOS versions. Native persistence and operating-system services on each platform.

Implementation proceeds in the stages below, with implementation followed by focused verification. No TDD workflow is required. A stage is complete only when its assigned functions work on both clients and the shared API contracts they use are covered. This document is a full-scope roadmap, not an assertion that a complete rewrite can be performed as one small patch.

## 1. Settled requirements

| Decision | Value |
|---|---|
| Android application ID | `cc.neonteam.e1547` |
| Android minimum | Android 12L / API 32 |
| Android target | Android 17 / targetSdk 37; current stable compile SDK satisfying the selected dependencies |
| Android UI | Jetpack Compose with Material 3 Expressive |
| iOS bundle ID | `me.alexsyw.e1547` |
| iOS minimum | iOS 18 |
| iOS build SDK and language | SDK 27.1; installed Xcode 27.1 / Swift 6.4 (owner update, 2026-10-20), Swift 6 language mode and strict concurrency checking |
| iOS UI | Native SwiftUI; Liquid Glass on iOS 26+, standard native styling on iOS 18 and other supported pre-26 systems |
| iOS custom animation | SwiftUI for lightweight local changes only; heavy custom animation uses UIKit-hosted Core Animation |
| Visual reference | Refresh the existing Android design; design iOS independently around Apple conventions |
| App icon | Reuse the existing Android reference artwork on both native apps |
| Visual character | Practical, content-first, recognizable product design; avoid generic AI-generated dashboard/marketing aesthetics |
| Native ORM | SwiftData on iOS; Room 3 with BundledSQLiteDriver on Android |
| Images | Kingfisher on iOS; Coil 3 on Android |
| iOS playback | AVPlayer with server-provided MP4 variants; original-byte downloads retained, no extra video decoder |
| App language | English only, with app-authored copy in native string resources and system per-app language infrastructure |
| Dependency policy | Latest stable Android toolchain/libraries; preview only for required Expressive components/dependencies. iOS dependencies remain compatible with SDK 27.1 |
| Sharing | API only; no Compose Multiplatform or common application state |
| Distribution identity | Separate new applications, installable alongside the old app |
| Existing data | Clean start; no legacy database importer or data-transfer requirement |
| Function scope | All existing Android/iOS user functions, subject to the documented native platform differences |
| Desktop | Not part of this migration |

The detailed source inventory, endpoint table, existing limitations and acceptance scenarios are in [Native feature inventory](../specs/2026-10-17-native-feature-inventory.md). F01–F30 cover reference features; F31 adds cache management and F32 adds English string resources/system language readiness. Together F01–F32 are the coverage contract.

## 2. Delivery approach

Build a sibling native project in this repository, leaving the existing Flutter tree as a behavior reference during the migration. Use end-to-end feature slices: implement the needed API contract, then the Android and iOS workflows, then verify both. The first useful slice is guest/account browsing, search, post detail and media.

Alternatives considered:

- Replacing the existing Flutter `android/` and `ios/` shells in place would couple native development to Flutter tooling and encourage accidental reuse of old IDs. It does not fit separate clean-start applications.
- Building the complete shared client and then one complete platform before starting the other postpones Swift interop, media and behavior discrepancies until expensive late stages.
- The selected sibling-project/feature-slice approach keeps a working reference and exposes both platforms' constraints early. API endpoints can still be implemented in small cohesive groups.

Do not remove the Flutter source or redirect its deployment jobs while the new clients are incomplete. New CI should be scoped to the native tree and explicit new distribution targets.

## 3. Module boundaries

```mermaid
flowchart TD
    A[Android Compose screens] --> B[Android state and workflows]
    C[iOS SwiftUI screens] --> D[iOS state and workflows]
    B --> E[KMP API client]
    D --> E
    E --> F[e621-compatible HTTP APIs]
    B --> G[Android storage, media and OS services]
    D --> H[iOS storage, media and OS services]
```

| Responsibility | Owner and implementation direction |
|---|---|
| HTTP and endpoint encoding | `shared-api`: Ktor; OkHttp engine on Android and Darwin engine on Apple; multipart/query/JSON/status contracts explicit per endpoint |
| API models | `shared-api`: server DTOs and transport-facing results, including optional media URLs and alternate metadata; do not export Ktor internals |
| Auth/session protocol | `shared-api`: construct Basic auth, apply explicit host/account request context, classify challenges; native apps own account selection, storage and WebView cookies |
| Pagination | `shared-api`: request page/query types and raw page information; native apps own scroll position, accumulated results, visibility filters and end-of-list policy |
| Error handling | `shared-api`: typed transport/HTTP/auth/forbidden/not-found/validation/rate-limit/challenge/payload failures; cancellation remains cancellation |
| Cache and optimistic state | Separate native repositories; account/host-scoped keys and mutation reconciliation; no shared cache database |
| Follows/history/tasks | Separate native stores and orchestration; these are local features, not server resources |
| Search expression/blacklist/DText | Kotlin implementation in Android and Swift implementation in iOS, using common language-neutral fixture data; they do not silently expand the KMP API boundary |
| Android persistence | Room 3 + BundledSQLiteDriver for native records/text; DataStore for preferences, Android Keystore-backed secrets; no legacy schema compatibility |
| iOS persistence | SwiftData for native records/text, UserDefaults for preferences, Keychain for secrets; native services own contexts and deletion |
| Media and files | Coil 3/Telephoto/Media3/SAF/MediaStore on Android; Kingfisher/UIScrollView/AVPlayer/Photos/document export on iOS |
| Background work | WorkManager + local notifications on Android; BGTaskScheduler + UserNotifications on iOS |
| Backups | Each new app's versioned native export/restore; exclude credentials, cookies, PIN/biometric state, permission grants and regenerable caches; no old-app or cross-platform interchange promise |

Ktor officially provides [OkHttp and Darwin client engines](https://ktor.io/docs/client-engines.html) and [MockEngine for deterministic contract tests](https://ktor.io/docs/client-testing.html). Engine choice does not make media downloads or background scheduling common application logic.

The public shared API should expose immutable request/response values and a session-scoped client. Native code creates or replaces a session on account/host/cookie changes and cancels obsolete work. A response from a previous session must not update the active screen or another account's cache. Account profile loading, avatar resolution, blacklist synchronization and UI permissions are native orchestration over individual shared calls.

### Selected native stack

| Capability | Android | iOS |
|---|---|---|
| Navigation/state | Navigation 3, Lifecycle ViewModel, StateFlow, Coroutines | TabView/NavigationStack, Observation, MainActor screen models, Swift Concurrency |
| Dependency injection | Hilt with KSP | AppServices and protocols passed through initializers/Environment |
| Image loading | Coil 3 Compose + OkHttp + GIF + Cache-Control modules | Kingfisher KFImage, downsampling and prefetch; AnimatedImageView for animated images |
| Fullscreen images | Telephoto integration for Coil 3 | UIScrollView with UIImageView/AnimatedImageView bridged into SwiftUI |
| Video | Media3 ExoPlayer | AVPlayer/AVFoundation with compatible MP4 variants |
| Pagination | Paging 3 PagingSource over the API, without an offline RemoteMediator catalog | Native async page controller |
| Data/preferences | Room 3 + BundledSQLiteDriver; DataStore | SwiftData; UserDefaults/AppStorage |
| Background/downloads | WorkManager, durable native queue, OkHttp transfers, SAF/MediaStore | BGTaskScheduler, URLSession download tasks, Photos/document export |
| Secrets/biometrics | Keystore, AndroidX Biometric | Keychain, LocalAuthentication |
| Browser/challenge | Custom Tabs, WebView | SFSafariViewController, WKWebView |
| DText | Native parser, AnnotatedString/Compose blocks and text editor | Native parser, attributed text/blocks and UITextView editor |
| Diagnostics/tests | Structured redacted logs + Logcat; Kotlin/JUnit, coroutines-test, Compose UI Test, Macrobenchmark/Perfetto | Structured redacted logs + OSLog; Swift Testing, XCTest/XCUITest, Instruments |

At the research snapshot, [Coil](https://coil-kt.github.io/coil/getting_started/) is 3.6.3, [Kingfisher](https://github.com/onevcat/Kingfisher/releases/tag/8.13.0) is 8.13.0 and [Telephoto](https://saket.github.io/telephoto/zoomableimage/) is 0.19.0. Resolve the newest stable compatible releases again before implementation, then pin exact versions. Do not downgrade Android dependencies to stale numbers copied from earlier planning. Verify the complete modern AGP/Gradle/KMP combination in P0; a version newer than the published KMP test matrix is not automatically a proven compatible version. The owner replaced the SDK 26.5 constraint on 2026-10-20: use SDK 27.1 and the official Apple Xcode MCP. Validate on the existing iPhone 17 Pro (iOS 27.0) and iPhone 16 Pro (iOS 18.6), retaining deployment minimum iOS 18.0. The completed 26.5 checks remain historical evidence, not iOS 27 acceptance.

### ORM and large-content storage

Use SwiftData on iOS and Room 3 with `BundledSQLiteDriver` on Android, in native modules only. [Room 3](https://developer.android.com/jetpack/androidx/releases/room3) is based on SQLiteDriver rather than Android Cursor APIs; the [bundled driver](https://developer.android.com/kotlin/multiplatform/room#select-a-sqlite-driver) uses its own compiled SQLite. Do not add the legacy SupportSQLite compatibility wrapper. This avoids the CursorWindow path that motivated the 2 MiB concern; it does not justify unbounded eager loading into UI memory.

- Persist local records, required text/DText, relationships and indexes in the native ORM. Use lightweight projections and paged queries for lists. No mandatory per-text ContentStore or complete persistent API-response catalog is needed.
- Media stays in library-managed file caches or explicit user downloads, not database BLOBs. Do not serialize entire result pages/account collections into one ORM field or silently truncate user text.
- SwiftData contexts remain isolated; transfer value snapshots across actors instead of sharing mutable persistent models.
- After implementation, verify text larger than 2 MiB, multibyte UTF-8, several large columns, long lists, transactions and native backup round-trip on the actual bundled Android driver. Keep a test that detects accidental introduction of legacy cursor-backed reads.

### iOS bridge

Use a Kotlin/Native framework with the established Objective-C-compatible export as the baseline, integrated directly into Xcode in this monorepo. Add a small Swift adapter exposing typed `async throws` operations and explicit cancellation. Verify errors, optional fields, collections and cancellation on iOS before expanding the endpoint surface. Do not expose `Flow`-based application state to Swift.

Expose an explicit cancellable `ApiCall`; Swift Task cancellation cancels the coroutine/HTTP request and completes the adapter once. Keep `ApiSession`, typed `ApiError` and raw `PageInfo` at the shared boundary. `MediaVariant` is a list of URL/container/codec/width/height/FPS/role values parsed from original, variants and samples; never collapse alternatives into a resolution-keyed map. Swift adapters return safe native values across concurrency boundaries.

As checked on 2026-10-17, [direct Swift export remains Alpha](https://kotlinlang.org/docs/native-swift-export.html), although it now supports suspending functions and flows. It is not a prerequisite of this plan. Use [documented framework integration](https://kotlinlang.org/docs/multiplatform/multiplatform-ios-integration-overview.html); produce an XCFramework only if binary distribution is needed later.

### Image cache and user cache controls (F31)

Coil/Kingfisher own image memory/disk caches. Use size-appropriate thumbnails in grids, higher resolution in the viewer, cancellation/prefetch tied to visible content, account/host-aware cache keys and request-scoped credentials. Do not enable a second duplicate disk HTTP cache. Original downloads use original bytes, not processed image-cache output.

Both Settings screens include `Cache on device`, a formatted disk size and `Clear cache`. A native CacheService on each platform measures library-managed disk caches and other owned disposable files across all identities without double counting. It clears disposable disk and library memory caches asynchronously, then measures the actual remaining size. Show calculating/clearing states, disable repeated clears, show errors honestly and permit retry; new requests may refill the cache immediately. Never report zero just because a clear was requested.

Keep accounts, secrets, settings, history, follows, drafts, task records, active downloads and user-saved files. Do not forcibly stop playback. Recalculate on Settings entry, app return and after clearing. Kingfisher exposes disk-size calculation and memory/disk clearing; Coil exposes its disk-cache size/clear operations. Test empty cache, growing cache, clear/repopulate, failure, active requests and preservation of durable data.

### English resources and system app language (F32)

Ship **English only**. All app-authored user-visible copy lives in native resources with stable semantic keys: Android `res/values/strings.xml` (including plural resources), iOS `Localizable.xcstrings` and `InfoPlist.xcstrings` for app metadata/permission explanations. English values belong in those files, not screen/service string literals. Use native resource lookup, placeholders and plural variants for buttons, errors, accessibility labels, notifications, units and status text. KMP returns typed errors/data; native apps supply presentation text. User/server content, identifiers and diagnostic protocol data are not translated.

- **Android:** default English resources, an explicit `res/xml/locales_config.xml` advertising only `en`, and the manifest `android:localeConfig` declaration. Package only the supported app/dependency localization resources so library translations do not create an accidentally mixed-language app. On API 33+ the OS `LocaleManager`/per-app language settings own the preference. API 32 has no equivalent system per-app page; English fallback is sufficient, with no custom picker/backport required for this English-only release. See [Android per-app languages](https://developer.android.com/guide/topics/resources/app-languages).
- **iOS:** English development/source language and only English shipped localization; system bundle resolution respects the user's app-language preference. Do not write `AppleLanguages`, swizzle Bundle or maintain a competing language preference. Use normal app Settings access if a settings link is needed later, not private URL schemes. See [String Catalogs](https://developer.apple.com/documentation/xcode/localizing-and-varying-text-with-a-string-catalog) and [Apple localization](https://developer.apple.com/localization/).
- A system language selector is not guaranteed to appear while only English is shipped, particularly on iOS. Do not add fake locales or extra translations to force it visible. Future languages are added as genuine resource translations and declared support; the OS remains authoritative. No custom App Language Controller or in-app language menu is part of this scope.
- Do not permanently force an English locale at startup, which would defeat future system selection. Use native date/number/size formatting with appropriate regional conventions; app-authored labels remain English. System-owned permission sheets/keyboards may follow system language and are not replaced.
- Validate English UI on English and non-English devices, full resource-key coverage, placeholders/plurals, accessibility/notification/permission strings and the supported locale list in the built artifacts. Verify API32 fallback and API33+/iOS system preference behavior where offered; no other release languages are added for tests.

### Native UI direction

The user considers the existing Android design a good starting point that needs refreshing. It is the Android visual reference; on iOS the Flutter app is a functional reference only. Shared capabilities do not require matching layouts, typography, controls, navigation or transitions.

**Android refresh:** use the bundled screenshots in `fastlane/metadata/android/en-US/images/phoneScreenshots/` together with the current source. Screenshots 1 and 3 were inspected for this update; they are repository reference images, not a freshly captured build. Preserve the dense media grid, quiet dark surfaces, image prominence, compact useful metadata and recognizable amber accent from `lib/app/data/theme.dart`. Refresh spacing, typography, touch targets, shape hierarchy, icons, system bars, contextual actions and motion through Material 3 Expressive. Keep square/masonry/comic/timeline modes and user-controlled density. Do not let larger chrome or decorative cards materially reduce visible content without a concrete usability reason.

**Selected Android navigation:** four primary areas in a visible bottom navigation bar, adapting to a navigation rail on wide windows. Keep search immediately accessible and retain direct links to every existing destination:

| Primary area | Existing destinations and access |
|---|---|
| Browse | Home, Hot and Search; clear search/filter entry |
| Follows | Timeline and Subscriptions |
| Favorites | Own favorite posts and ordering |
| Library | Pools, Bookmarks, Forum, History and Tasks, grouped as existing functions rather than a decorative dashboard |
| Account/settings access | Persistent account/avatar entry for identities, Settings, Blacklist and About; not another crowded primary tab |

The four-area grouping is user-approved; the real-screen checkpoint refines its layout without reopening the grouping. [Navigation drawers remain supported](https://developer.android.com/develop/ui/compose/components/drawer), but the primary phone shell uses the selected visible navigation. [Adaptive navigation](https://developer.android.com/develop/ui/compose/layouts/adaptive/build-adaptive-navigation) provides the bar/rail direction. Secondary panels are acceptable where they serve a specific context.

**Independent iOS design:** use `TabView`/`NavigationStack`, SF Symbols, native typography, sheets/menus/toolbars, swipe-back and adaptive iPad presentation. Derive hierarchy and action placement for iOS instead of copying Android's drawer, FABs, spacing or control shapes. Preserve branding where appropriate, while respecting semantic system surfaces. Use system Liquid Glass for controls/navigation on iOS 26+ and availability-gated custom glass only where needed; iOS 18 retains normal SwiftUI equivalents. Apple's [materials guidance](https://developer.apple.com/design/human-interface-guidelines/materials) places glass in the control/navigation layer; [accessibility adaptations](https://developer.apple.com/videos/play/wwdc2025/219/) remain effective. Do not emulate glass throughout old-iOS content surfaces.

**Visual acceptance:** the app should look like a deliberate media browser. Images and reading content dominate; hierarchy, spacing and controls explain the available actions. Avoid unsolicited hero banners, decorative statistics, gradient/glow backgrounds, nested oversized rounded cards, excessive pills/badges, emoji decoration and gratuitous glass. Do not add ornamental sections or remove expert functions to make a mockup look clean. Dark, AMOLED, light and blue choices retain their intent within each platform's design language.

Before spreading a design system across the app, review representative Browse/search, post detail/fullscreen, subscriptions and settings screens using the same realistic content and busy/empty/error states. Compare Android with the existing reference; evaluate iOS as its own native app. Include a compact phone and a wide layout, light/dark variants and large text. Refine the selected navigation layout and resolve reusable component styles at that checkpoint instead of leaving "fresh, non-AI-looking" as an untestable adjective. All feature states retain appropriate loading, retry, permission and authentication behavior.

### Animation policy

**User refinements (2026-10-18):** lower flow actions are wide and easy to reach, with normal native control height; do not stack a large label minimum height on native button padding. iOS 26 custom bottom action areas use `safeAreaBar` and hide their bottom scroll edge effect without an extra rectangular material background; iOS 18 uses the native inset fallback. Apply this consistently to setup, editors and subsequent flows. Give Android its own reference-led design pass, including density, typography, colors, controls and navigation. Use directional, interruptible transitions throughout setup/settings/detail navigation; native iOS push/pop/sheet/fullscreen transitions are explicitly preferred. Android uses Material-appropriate transitions and predictive back. Preserve state and reduced-motion behavior.

This is an explicit project preference, not a claim that every SwiftUI animation is slow or that Core Animation automatically makes an expensive effect cheap.

- **iOS lightweight custom motion:** SwiftUI may animate a small local opacity/selection/icon/state change. Keep the scope narrow; do not attach broad animation to the app root, entire media grid or a large changing content tree. Keep standard system navigation/sheet/control transitions rather than reimplementing them merely to enforce a technology label.
- **iOS heavy custom motion:** use a UIKit view/controller with `CALayer`/Core Animation, bridged at a meaningful component boundary through `UIViewRepresentable` or `UIViewControllerRepresentable`. Examples include custom interactive media transitions, complex coordinated transformations or sustained animation of many visual elements. SwiftUI owns start/end intent, not per-frame state updates. Do not build these effects around a timer/display-link feeding `@State` or a large `matchedGeometryEffect` tree.
- The Core Animation component owns animation lifecycle, retarget/cancel behavior and final model-layer values. It must not jump when interrupted, fight SwiftUI layout or keep animating after leaving the screen/backgrounding. Heavy blur, masks, shadows and offscreen rendering still require measurement; follow Apple's [Core Animation performance guidance](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/CoreAnimation_guide/ImprovingAnimationPerformance/ImprovingAnimationPerformance.html).
- **Android default:** use official Compose/Material motion with locally scoped state. Prefer layer/draw/placement updates for effects that do not require remeasurement, keeping fast-changing values out of broad composition. The [Compose animation guide](https://developer.android.com/develop/ui/compose/animation/quick-guide) documents these options. Do not introduce a custom View/rendering backend preemptively; isolate a measured bottleneck and choose a lower-level component only if needed.
- Verify custom motion while images load, the grid scrolls and video plays, in a release/profile build on representative devices. Inspect frame timing/hitches and allocations with Instruments on iOS and Android frame/performance tooling. Honor reduced-motion preferences and the display's supported refresh rate. Remove or simplify effects that harm navigation responsiveness or content readability; animated screenshots alone are not performance evidence.

## 4. Proposed file layout

These are new paths to create during implementation; they do not exist yet. `A` and `I` in later stages denote the Android and iOS source roots below.

```text
native/
  settings.gradle.kts
  build.gradle.kts
  gradle/libs.versions.toml
  gradlew, gradle/wrapper/
  shared-api/
    build.gradle.kts
    src/commonMain/kotlin/e1547/api/
      ApiClient.kt, ApiSession.kt, ApiError.kt, PageRequest.kt
      transport/, model/, endpoint/
    src/androidMain/kotlin/e1547/api/AndroidHttpEngine.kt
    src/iosMain/kotlin/e1547/api/AppleHttpEngine.kt
    src/commonTest/kotlin/e1547/api/
  androidApp/
    build.gradle.kts
    src/main/AndroidManifest.xml
    src/main/res/values/strings.xml
    src/main/res/xml/locales_config.xml
    src/main/kotlin/cc/neonteam/e1547/             # A
      MainActivity.kt, App.kt
      core/{api,identity,storage,media,files,background,links,privacy,logs}/
      ui/{theme,components,navigation}/
      feature/{onboarding,posts,pools,comments,forum,tags,wiki,users}/
      feature/{markup,blacklist,follows,history,tasks,settings,about}/
    src/test/, src/androidTest/
  iosApp/
    E1547.xcodeproj
    E1547/                                      # I
      E1547App.swift, Info.plist
      Resources/{Localizable,InfoPlist}.xcstrings
      Core/{API,Identity,Storage,Media,Files,Background,Links,Privacy,Logs}/
      Design/{Theme,Components,Navigation}/
      Features/{Onboarding,Posts,Pools,Comments,Forum,Tags,Wiki,Users}/
      Features/{Markup,Blacklist,Follows,History,Tasks,Settings,About}/
    E1547Tests/, E1547UITests/
  contract-fixtures/{api,dtext,blacklist,links,workflows}/
  README.md
.github/workflows/native-validation.yml
.github/workflows/native-artifacts.yml
```

Keep the initial Android app and shared API as separate Gradle modules; use feature packages rather than prematurely creating a Gradle module per screen. Keep iOS as a native Xcode target with a small shared-framework adapter. Test fixture sharing is data sharing, not shared application logic.

## 5. Implementation stages

Source implementation is integrated through P7. Checked items have implementation and the cited local evidence; broader physical-device, accessibility and exhaustive interaction gates remain unchecked where the [acceptance matrix](../../../native/ACCEPTANCE.md) records a boundary. User-requested iPhone 12 checks are skipped, and only the existing simulators/emulators are used. This is not a claim of store delivery or measured performance superiority.

### P0 — Establish the toolchain and resolve platform risks

**Dependencies:** none. **Coverage:** technical prerequisites for F03, F10, F21, F26, F30.

**Create:** `native/settings.gradle.kts`, `native/build.gradle.kts`, `native/gradle/libs.versions.toml`, both app build projects, `shared-api/build.gradle.kts`, `native/README.md`, `.github/workflows/native-validation.yml`; focused probe tests inside the new targets.

- [x] Create minimal independently launchable apps with the exact IDs/minimums in section 1, separate development build identities where needed, and no Flutter/CMP dependency.
- [x] Resolve and pin the latest stable Android toolchain and library set, with preview limited to required Expressive dependencies. Use Android targetSdk 37, not the Flutter SDK defaults. Initial P0 used SDK 26.5 and Swift 6.3.2; the owner has since required SDK 27.1 and Swift 6.4 in Swift 6 language mode. Revalidation is tracked in native/ACCEPTANCE.md. Record exact versions and validate AGP/Gradle/KMP/Xcode compatibility; do not claim success from release tables alone or silently downgrade requirements.
- [x] Add Android/iOS builds and shared API checks to CI immediately, extending the gates with each implemented feature. Verify Swift 6 concurrency diagnostics and Android dependency resolution before growing the app. The workflow is authored and reviewed locally; its remote execution awaits a push.
- [x] Build one shared mocked request from Android and Swift. Prove nullable DTO values, list mapping, error mapping, session cancellation and no callback after disposal; no live credentials required.
- [x] Verify Coil/Telephoto and Kingfisher/native zoom using JPEG/PNG/GIF/WebP and large-image samples; verify Media3 and AVPlayer with original/alternate metadata and representative media. JSON fixtures do not substitute for actual playable-file checks.
- [x] Apply the selected iOS policy: AVPlayer uses compatible server MP4 variants, without an additional decoder. Preserve all original/variants/samples metadata; label playback quality honestly. If no compatible variant exists, show the unsupported state with original download/external-open actions. Original downloads always preserve original bytes.
- [x] Verify challenge-WebView cookie access/user-agent propagation on both systems; inspect actual associated-domain availability for the new iOS ID before promising external Universal Links. Loopback probes passed; association URLs yielded no valid AASA (404/403), so external Universal Links are not claimed.
- [x] If the first native screens need heavy custom motion, verify its UIKit/Core Animation bridge on iOS and locally scoped Compose implementation on Android with representative media load. Keep system transitions otherwise; do not invent a showcase animation to satisfy this probe. P0 uses system/library interactions and needs no heavy custom animation.

**Exit:** both app shells build; the API bridge has an executed cancellation/error probe; the media compatibility matrix records a path for required formats; the Expressive dependency set is known. This is the first implementation milestone, not a feature-complete release.

**Executed evidence:** 5 shared contract tests passed on each of JVM, Android host and iOS Simulator ARM64; 11 Android instrumentation probes passed on API 37/16 KiB; 13 XCTest probes passed on iOS 26.5 and 18.6. Android Debug build/lint, both KMP frameworks, unsigned iOS ARM64 compilation and the integrated Xcode-to-Gradle simulator build passed. The Android runtime suite includes real zoom/video frames and multiple Unicode database columns above 2 MiB. Exact dependencies, commands and remaining device/site acceptance are recorded in [native/README.md](../../../native/README.md).

Android [Media3 format support](https://developer.android.com/media/media3/exoplayer/supported-formats) depends on container and decoder support. Apple provides [AVURLAsset codec/container capability queries](https://developer.apple.com/documentation/avfoundation/avurlasset/1387142-isplayableextendedmimetype); device playback remains the acceptance evidence.

### P1 — API foundation, app shells, identities and onboarding

**Dependencies:** P0. **Coverage:** F01–F03, F32 foundation; foundations of F25–F27.

**Create:** `shared-api/.../ApiClient.kt`, `ApiSession.kt`, `ApiError.kt`, `transport/RequestEncoding.kt`, `transport/ChallengeClassifier.kt`, `endpoint/AccountApi.kt`; `A/core/identity/IdentityRepository.kt`, `A/core/api/ApiSessionProvider.kt`, `A/feature/onboarding/OnboardingScreen.kt`; `I/Core/Identity/IdentityStore.swift`, `I/Core/API/NativeAPI.swift`, `I/Features/Onboarding/OnboardingView.swift`; native navigation/theme/credential/logging files.

- [x] Implement explicit host/auth/user-agent/cookie context, timeout/cancellation and typed error handling. API requests may not leak Basic auth across hosts; expected 302 behavior is configured per operation, not globally.
- [x] Implement native identity stores and secret storage, account switch/remove, guest e926 default and configurable host. Account status/profile fetch is shared HTTP; native code applies profile/blacklist/avatar state.
- [x] Establish the visual/navigation checkpoint described above: refreshed Android reference and independently designed iOS screens, with visible primary navigation and every existing destination mapped. Record the selected grouping and component styles before duplicating them across features.
- [x] Build onboarding, login/API-key help, identity management and all root destination routes. Preserve saved intent until onboarding/unlock/account activation completes.
- [x] Implement native WebView challenge resolution and CF cookie cleanup; retain normal forbidden/server error states. A background challenge fails/defer-reports safely until the app is opened.
- [x] Add account-scoped native cache/repository skeletons, basic structured redacted logging and global/per-account preference stores.
- [x] Implement Room 3/BundledSQLiteDriver and SwiftData schemas with lightweight list queries. Verify oversized text, transactions and account isolation; do not add a mandatory file-per-text ContentStore.
- [x] Establish the English string resources and system-language declarations from F32 before writing screen copy. Only English is shipped; all app-authored text uses resource keys, placeholders and plural variants.
- [x] Add fixture checks after implementation for Basic auth, wrong credentials, anonymous mode, hosts, cookies/challenge classification, session switch and native launch state.

**Exit:** fresh installs enter the guest/account shell; switching/removing accounts cannot mix records or in-flight results; challenge recovery works interactively. Shells use M3 Expressive and the iOS18/Glass theme split, with English resource-based copy. Post browsing becomes usable in P2, not P1.

### P2 — Search, blacklist foundation, detail and media

**Dependencies:** P1. **Coverage:** F04–F05, F08–F10, initial F19, F30–F31.

**Create:** `shared-api/.../endpoint/PostsApi.kt`, `TagsApi.kt`, server post/tag DTOs; `A/feature/posts/{PostsViewModel,PostsScreen,PostDetailScreen,FullscreenScreen}.kt`, `A/feature/blacklist/BlacklistMatcher.kt`, `A/core/media/MediaSession.kt`; `I/Features/Posts/{PostsModel,PostsView,PostDetailView,FullscreenView}.swift`, `I/Features/Blacklist/BlacklistMatcher.swift`, `I/Core/Media/MediaPlaybackSession.swift`; native image/cache services and search-expression parsers.

- [x] Port server response parsing and endpoint query encoding, including optional URLs, relationships, category tags and all media variants. Preserve codec/container and duplicate resolutions; keep raw records/page counts separate from visibility decisions. Shared contracts pass on JVM, Android host and iOS ARM64; invalid blacklist-critical metadata returns a typed invalid-response failure.
- [x] Build Home, Hot, raw/structured search, cursor-token autocomplete, loaded-tag context, grids/readers, refresh/retry and paging. Port blacklist semantics and temporary exceptions before exposing real media.
- [x] Preserve the accumulated query and post identity across list/detail/fullscreen; implement zoom, chrome, gestures, adjacent preloading and hidden/deleted/unsupported states. Apply the platform animation policy to any custom transitions and verify interruption without jumps or lost navigation state.
- [x] Implement the selected native image/video engines, quality selection and mute settings. Keep one active playback owner per visible context; verify fullscreen handoff and pause on swipe/pop/background without stale-player callbacks.
- [x] Integrate native CacheService and the Settings size/clear controls as the Coil/Kingfisher caches are introduced. Verify measurement, asynchronous clear, refill and preservation of records, active downloads and saved files.
- [ ] Verify short/hidden pages, filter changes during loading, null files, errors, fast scrolling and returning from detail. Export current blacklist/link/seek test vectors to language-neutral fixtures, then check each native implementation.

**Exit:** the first usable browse/search/detail/media slice works on both apps with blacklist protection. DText-bearing fields must remain readable as text until P3/P4 supplies full rendering; they are not yet counted as fully migrated.

### P3 — Post mutations, pools and DText foundation

**Dependencies:** P2. **Coverage:** F06, F08, F11–F12, F17 foundation.

**Create:** `shared-api/.../endpoint/{FavoritesApi,PoolsApi}.kt` and post write contracts; `A/feature/posts/PostEditorScreen.kt`, `A/feature/pools/PoolScreen.kt`, `A/feature/markup/{DTextParser,DTextDocument,DTextView}.kt`; `I/Features/Posts/PostEditorView.swift`, `I/Features/Pools/PoolView.swift`, `I/Features/Markup/{DTextParser,DTextDocument,DTextView}.swift`; native mutation coordinators.

- [x] Implement favorites list/order and favorite/unfavorite/vote/retract with native optimistic state and rollback. Optional upvote failure does not undo a successful favorite.
- [x] Implement full post editor and native edit-diff construction, then exact multipart serialization in the shared API. Retain draft on failure; unchanged save makes no request; clearing parent differs from omitting parent.
- [x] Implement pool search/info/reader, ordered ID chunk loading, missing IDs, comic/grid switching and pool relations. Use the same post/media machinery rather than another player implementation.
- [x] Port DText grammar/AST into native Kotlin and Swift, with the existing canonical fixtures shared as data. Implement core rendering for post/pool/wiki descriptions; expand interactive cases in P4.
- [x] Verify the complete edit/favorite/vote/pool request contracts with mocks, including operations missing from the old fake server. Verify native cache reconciliation and error recovery.

**Exit:** existing posts can be edited, voted and favorited correctly; pools preserve server order; DText parsers pass the chosen canonical corpus. Selection-driven bulk actions close in P6.

**Foundation evidence (2026-10-18, superseded by the current acceptance matrix):** shared mutation contracts cover multipart edit fields/null parent, favorites/votes and comment/reply requests. The loopback fixture adds isolated stateful writes, failure scenarios, ordered/missing pool IDs, locked-topic/owner restrictions and ticket 302 responses; 22 HTTP checks pass. Subsequent native reconciliation, foreground/queued mutations and representative screen workflows are recorded in the acceptance matrix.

### P4 — Community, discovery and reporting

**Dependencies:** P3. **Coverage:** F13–F18, full F17 and internal F26.

**Create:** `shared-api/.../endpoint/{UsersApi,WikiApi,CommentsApi,TopicsApi,RepliesApi,FlagsApi,TicketsApi}.kt`; parallel native feature files under `A/feature/{comments,forum,tags,wiki,users,markup}/` and `I/Features/{Comments,Forum,Tags,Wiki,Users,Markup}/`; `CommentEditor`, `ReplyEditor`, `ReportForm`, `FlagForm`, `DTextEditor` in each app.

- [x] Complete tag info/actions, wiki, user profiles/avatars/stats and favorites/uploads browsing with block/unblock behavior.
- [x] Implement comments and forum/replies, all existing filters/sorting, hidden/moderation markers, ownership/lock/auth restrictions and count/list refresh after writes.
- [x] Complete DText editor/preview, quotes, sections/spoilers, tables/lists/code, selectable styles, links and anchors using native rendering. Keep unsupported destinations external; route known links internally.
- [x] Implement reports and deletion flags as distinct operations. Enforce reasons/parent requirements and the exact ticket reason IDs/302 success contract.
- [ ] Verify fixture parsing plus UI interactions, quote/edit drafts, blocked authors, locked topics, navigation to reply/user/wiki/post and submission failures. Use local mock writes; do not exercise mutations against production as automated acceptance.

**Exit:** all existing community read/write/report workflows work on both apps, with complete DText behavior. No new-post upload, new-topic creation or pool editing is added.

### P5 — Follows, timeline, history and notification scheduling

**Dependencies:** P3/P4. **Coverage:** F19–F22.

**Create:** `A/feature/follows/{FollowRepository,FollowSync,SubscriptionsScreen,TimelineScreen}.kt`, `A/feature/history/HistoryRepository.kt`, `A/core/background/FollowWorker.kt`, `A/core/links/NotificationRouter.kt`; `I/Features/Follows/{FollowStore,FollowSync,SubscriptionsView,TimelineView}.swift`, `I/Features/History/HistoryStore.swift`, `I/Core/Background/FollowRefresh.swift`, `I/Core/Links/NotificationRouter.swift`.

- [x] Implement native follow/bookmark/notify records, compound/pool searches, multiline and bulk editing, aliases, previews, unseen state, mark-read and inactive-pool behavior.
- [x] Build timeline from the same simple-tag subset as the reference. Keep local follows separate from server favorites. Preserve force-sync, progress/cancel and unseen-first fallback.
- [x] Complete blacklist editing and optional account pull/push with native rollback and profile state reconciliation.
- [x] Implement native visit/search history, filters/date selection/open/share/delete/clear, recording setting, duplicate suppression and optional retention.
- [x] Add each platform's background registration/cancellation/expiration handling and local notification deltas/images/grouping. Persist progress safely, route taps through the payload identity, and defer navigation behind the lock if necessary.
- [ ] Check denied notifications, background expiry, failed account/challenge, deleted identity, repeated refresh without duplicate alerts, cold/warm notification launch and read-state cancellation.

**Exit:** local records and sync remain account-scoped; foreground functions work independently of background scheduling. iOS background checks are best-effort: [Apple chooses when background tasks run](https://developer.apple.com/documentation/backgroundtasks/choosing-background-strategies-for-your-app). Preserve polling semantics without inventing an exact hourly delivery guarantee or a push backend.

### P6 — Bulk actions, durable queues, downloads and sharing

**Dependencies:** P3; uses P5 account/background boundaries. **Coverage:** F07, F23–F24.

**Create:** `A/feature/tasks/{TaskRepository,TaskRunner,TasksScreen}.kt`, `A/core/files/{DownloadService,MediaExporter}.kt`; `I/Features/Tasks/{TaskStore,TaskRunner,TasksView}.swift`, `I/Core/Files/{DownloadService,MediaExporter}.swift`; selection adapters and native share presenters.

- [x] Implement loaded-item selection semantics and mixed/all-favorited bulk actions; enqueue durable records scoped to the initiating identity.
- [x] Implement download workers and sequential API mutation lane, progress, cancellation, dismiss/retry/clear-done and restart recovery. Reference behavior is four concurrent downloads and one mutation lane; adjust only with evidence, not an arbitrary new cap.
- [x] Distinguish canceled transfer, completed remote operation and unknown write outcome. Reconcile favorite state after an interrupted response before replay; cancellation must not later mark a task successful or falsely claim to undo a server write.
- [x] Add original-byte downloads and filename rules, Android SAF grants/folder selection/gallery discovery, iOS Photos save, file/text/link share and native permission/error handling. Use native transfer facilities appropriate to foreground/background constraints; no promise of indefinite iOS execution.
- [ ] Verify permission revocation/denial, no selected directory, full disk, stream failure, account switch, process restart and retry of a partial batch. Assert completed/canceled cleanup and failed-task visibility.

**Exit:** users can complete and inspect the same bulk/download actions on both apps, including interruptions. Stored jobs do not run using another identity's credentials.

### P7 — Settings, privacy, diagnostics, backup and About

**Dependencies:** P1–P6. **Coverage:** F25, F27–F32.

**Create:** `A/feature/settings/{SettingsScreen,BackupService}.kt`, `A/core/privacy/AppLock.kt`, `A/feature/about/AboutScreen.kt`, native logs UI; `I/Features/Settings/{SettingsView,BackupService}.swift`, `I/Core/Privacy/AppLock.swift`, `I/Features/About/AboutView.swift`; `shared-api/.../endpoint/ReleaseMetadataApi.kt` for remote release/donor data if shared.

- [x] Complete every setting in F25 and the source settings/traits inventory, including theme variants, page size, history, media, post info, beta and developer/log controls. Preserve Android-only keyboard behavior and iOS Photos download UX.
- [x] Implement PIN/biometric locking and app-switcher concealment. Startup, failed/canceled auth, settings changes and deferred-entry paths have local state/UI evidence in the acceptance matrix; physical biometry remains a field check. Apply the owner's independent Android Secure display policy: PIN alone permits ordinary unlocked screenshots, including API32, with the recorded live-Overview limitation. Do not claim that iOS can prohibit screenshots as a general platform feature.
- [x] Complete live/saved diagnostics, levels, stable scrolling, selected copy, redacted export and confirmed deletion.
- [x] Implement versioned own-app backup/restore of non-secret records/settings/text with validation, transactional replacement and a preview of affected records. Require sign-in and permissions again; restore unfinished tasks paused for explicit resumption. Exclude cached media/secrets/lock state/system-owned language preferences. No old Flutter SQLite reader or mandatory content-file archive is needed.
- [x] Audit F31 cache controls and F32 string resources across the finished screens. Verify size/clear/refill/error handling, numeric plural grammar and English fallback with regional formatting on supported runtimes; record remaining VoiceOver/physical-device/system-language field acceptance separately in the matrix.
- [x] Add offline About, version/build, attribution, bundled supporters/licenses and native developer controls.
- [ ] **Deferred by the owner:** configure new native support/release/donation providers before enabling remote links, update prompts, channel filtering or feeds. Original-project links remain attribution; no native update points to a Flutter binary.
- [ ] Verify restart persistence, backup round-trip/rejection, lock/privacy presentation, missing biometrics, large text, screen readers, motion/transparency settings, phone/tablet and iOS18 versus iOS26+ styling. Recheck the visual brief on real feature-rich screens so the design does not drift into generic decorative layouts.

**Exit:** no existing settings/support capability is silently omitted; clean-start and privacy boundaries hold. Backup is a capability of the new apps, not a migration project.

### P8 — Full parity verification and release readiness

**Dependencies:** P0–P7. **Coverage:** all F01–F32, external/platform F26, distribution.

**Create:** `.github/workflows/native-artifacts.yml`; extend the validation workflow already active since P0 and update `native/README.md` with reproducible commands, pinned tools and device evidence; native release metadata/configuration only.

- [x] Turn every inventory acceptance scenario into an explicit Android/iOS result entry with build/device/runtime version. No row is complete because only the API or only one platform works.
- [x] Run common API contract checks on JVM/Android and iOS targets; native unit/UI suites for state workflows, parser corpora, account isolation and queues. Reuse scenarios from the 43 reference test files; fill the documented fake-server/queue gaps.
- [ ] Run representative real-device checks for playback/seek/swipe/large-grid memory, notifications/expiration, Photos/SAF, biometrics, app-switcher privacy and system link routing. Simulator/host tests do not establish those results.
- [ ] Exercise Android API32 and a current Android release, iOS18 and a Liquid Glass-capable release, iPhone/iPad and an Android tablet/large-window layout. Compare startup/scroll/media memory with measured reference traces; do not claim the framework switch itself proves better performance.
- [x] Validate external links within actual OS constraints. Android declares e621/e926 VIEW handling with the new ID. iOS internal routes work unconditionally; external Universal Links need the domains' association files to authorize the new team/bundle ID. [Apple requires website cooperation](https://developer.apple.com/documentation/xcode/supporting-associated-domains); do not invent entitlement-only support. If unavailable, document that boundary and retain external browser/internal-link paths.
- [x] Generate independent Android debug/release artifacts and iOS simulator/archive artifacts with the new identifiers and independent version streams; local distribution artifacts are explicitly unsigned pending product signing configuration. Keep arm64 Android output and verify armeabi-v7a viability against selected native dependencies; avoid accidentally dropping reference ABI support without a recorded decision.
- [x] Make artifact generation separate from publishing. Preserve existing license/attribution files and point support/release links to the new products. Store/sideload channels, signing teams/keys and publishing are release configuration tasks; this planning request does not deploy or publish anything.

**Exit:** F01–F32 have platform-specific acceptance evidence, known platform differences are documented, both native apps are independently buildable/installable and release artifacts are ready for the chosen distribution channels. Flutter retirement is a separate decision, not an automatic action.

## 6. Verification commands and evidence policy

P0 established these targets and the `E1547` scheme. Run from the repository root with JDK 27 selected; setup details and actual results are in [native/README.md](../../../native/README.md):

```sh
native/scripts/gradle.sh :shared-api:jvmTest :shared-api:testAndroidHostTest \
  :androidApp:lintDebug :androidApp:assembleDebug :androidApp:assembleDebugAndroidTest

# Apple silicon macOS / Xcode 27.1:
native/scripts/gradle.sh :shared-api:iosSimulatorArm64Test \
  :shared-api:linkDebugFrameworkIosSimulatorArm64 :shared-api:linkDebugFrameworkIosArm64
python3 native/scripts/test_ios.py --runtime 27.0

# Dedicated CI emulator only; local explicit-serial ADB commands are in native/README.md.
native/scripts/gradle.sh :androidApp:connectedDebugAndroidTest
```

Add the shared JVM test target as a test harness, not as a new supported desktop product. Keep Android/iOS native tests beside their owning features. Test writes through mocks/loopback servers; real service smoke checks are read-only unless a dedicated test account and explicit write exercise are intended. Device install/interaction belongs to the implementation validation step with user authorization, not this source review.

For each completed stage record: implemented files, exact checks/results, host versus device evidence, unresolved behavior and build identifiers. Local commit, push, artifact generation, publishing and device acceptance are separate states. Do not repeatedly rerun broad checks after documentation-only edits or equate source inspection with passing tests.

## 7. Decisions remaining at execution time

These do not prevent the plan from being complete; each has a concrete resolution point:

| Decision | Resolution point |
|---|---|
| Exact dependency patches | P0 pinned and built the graph: AGP 9.4.1, Gradle 9.8.1, JDK 27, Kotlin 2.4.21; the complete table and locks are in `native/` |
| Media runtime verification | P0 exercised actual bundled files through Media3 and AVPlayer/MP4 on emulators/simulators; physical-device acceptance continues in P2/P8 |
| Concrete visual designs | P1 representative-screen checkpoint, then P2 working screens; four Android primary areas are already selected, and iOS follows its native design brief |
| New app display name, support/release metadata | Keep e1547 as working name and reuse the Android reference icon. User decision on 2026-10-18: leave new-product support and update endpoints unconfigured; original-project links are attribution only. No native update prompts point to Flutter releases. |
| iOS Universal Link association | P0 found no valid public association for the new app; P8 needs domain-owner cooperation and the final signing identity, or a documented OS/site limitation |
| Signing identities and store/sideload destinations | P8, after concrete buildable native apps exist |

No unresolved question remains about platform choice, application IDs, OS minimums, clean-start data scope or the KMP boundary.
