#!/bin/bash
# ─── Claude Code rules (.claude/rules/*.md) ──────────────────────────────────
#
# Every rule is path-scoped: it starts with YAML frontmatter holding `paths:`,
# so Claude Code loads it only when Claude reads or edits a matching file.
# Invalid YAML silently turns a scoped rule into an always-on rule, so keep the
# frontmatter exactly as written (CI parses it). No unscoped rules here: an
# unscoped rule costs the same as CLAUDE.md.
#
# Text is written with quoted heredocs (no shell expansion, so backticks, `$()`
# and globs are literal) and piped through _claude_render, which replaces
# __TOKENS__. Every substituted value is validated to [A-Za-z0-9._-] plus
# backticks and spaces, so it is safe in a sed replacement.
#
# Rules quote real generated paths and patterns. When you rename a template
# path (Services/Sample, Mocks/MockNetworkClient.swift, ...) or change the Swift
# templates, update the rule text too.

# ─── Shared helpers (also used by claude_md.sh) ──────────────────────────────

# Markdown list of app targets: `MyApp`, `MyAppQA` and `MyAppDev`.
# Pass "extra" to list only the QA/Dev targets (empty when both are off).
_claude_app_targets_md() {
    local which="${1:-all}"
    local items=()
    local result=""
    local i

    [[ "$which" == "all" ]] && items+=("\`${PROJECT_NAME}\`")
    [[ "$QA_TARGET" == "yes" ]] && items+=("\`${PROJECT_NAME}QA\`")
    [[ "$DEV_TARGET" == "yes" ]] && items+=("\`${PROJECT_NAME}Dev\`")

    for (( i = 0; i < ${#items[@]}; i++ )); do
        if (( i == 0 )); then
            result="${items[i]}"
        elif (( i == ${#items[@]} - 1 )); then
            result="${result} and ${items[i]}"
        else
            result="${result}, ${items[i]}"
        fi
    done

    printf '%s' "$result"
}

# Replace __TOKENS__ in stdin with generator values.
_claude_render() {
    local all_targets extra_targets
    all_targets="$(_claude_app_targets_md all)"
    extra_targets="$(_claude_app_targets_md extra)"

    sed -e "s/__PROJECT_NAME__/${PROJECT_NAME}/g" \
        -e "s/__DEPLOYMENT_TARGET__/${DEPLOYMENT_TARGET}/g" \
        -e "s/__SWIFT_VERSION__/${SWIFT_VERSION}/g" \
        -e "s/__BUNDLE_ID__/${FULL_BUNDLE_ID}/g" \
        -e "s/__APP_TARGETS__/${all_targets}/g" \
        -e "s/__EXTRA_TARGETS__/${extra_targets}/g"
}

_claude_has_extra_targets() {
    [[ "$QA_TARGET" == "yes" || "$DEV_TARGET" == "yes" ]]
}

# ─── Entry point ─────────────────────────────────────────────────────────────

generate_claude_rules() {
    local base_dir="$1"
    local rules_dir="${base_dir}/.claude/rules"

    mkdir -p "$rules_dir"

    _generate_rule_network "$rules_dir"
    _generate_rule_testing "$rules_dir"
    _generate_rule_xcodegen "$rules_dir"
    _generate_rule_configuration "$rules_dir"
    _generate_rule_swiftui "$rules_dir"

    if [[ "$SWIFT_VERSION" == "6" ]]; then
        _generate_rule_swift_concurrency "$rules_dir"
    fi

    if [[ "$FASTLANE" == "yes" ]]; then
        _generate_rule_fastlane "$rules_dir"
    fi
}

# ─── network.md ──────────────────────────────────────────────────────────────

_generate_rule_network() {
    local rules_dir="$1"

    _claude_render <<'EOF' > "${rules_dir}/network.md"
---
paths:
  - "Sources/Core/Network/**/*"
  - "Sources/Core/Services/**/*"
  - "Sources/Core/Models/**/*"
---

# Network layer and services

## Adding a service
Read `Sources/Core/Services/Sample/` first and copy its shape. Each service gets a folder `Sources/Core/Services/<Name>/` with three files:
- `<Name>API.swift`: an enum with one case per endpoint, conforming to `Endpoint` (`baseURL`, `path`, `method`, `task`, optional `headers`). `Encodable` request body structs live here too.
- `<Name>ServiceProtocol.swift`: the async throwing API the app uses, expressed in domain models.
- `<Name>Service.swift`: a `struct` with `let networkClient: NetworkClientProtocol` and `init(networkClient: NetworkClientProtocol = NetworkClient())`. `Decodable` response DTOs live here and are mapped to `Sources/Core/Models/` types before returning. Views and view models never see DTOs.

## Endpoints
- `baseURL` is always `URL(string: Configuration.baseURL)!`. Never hard-code a host: each app target gets its URL from its xcconfig.
- `path` starts with `/` and holds no query string (`appendingPathComponent` escapes `?`). `path`, `method` and `task` each `switch self`.
- `task`:
  - `.plain` for no body.
  - `.requestJSON(body)` for a JSON body. Prefer a typed `Encodable` struct to `[String: Any]`.
  - `.requestParameters(dict, encoding: .url)` for query strings.
  - `.uploadMultipart([MultipartFormData.image(data, name: "photo")])`, sent with `networkClient.upload(endpoint, progress: nil)`. `upload` returns no response body.
  - `.downloadFile(destination: url)`, sent with `networkClient.download(endpoint, progress: nil)`.

## Rules
- Only `NetworkClient` talks to `URLSession`. Services, view models and views never do.
- Non-2xx responses throw `NetworkError.httpError(statusCode:data:)`; bad JSON throws `.decodingFailed`. Services let errors propagate and the view model decides what the user sees. Never discard a failure with `try?`.
- `NetworkClient` uses a default `JSONDecoder`: no snake_case conversion, default date strategy. Use `CodingKeys` in DTOs, or pass a configured decoder with `NetworkClient(decoder:)` for that service only.
- The `progress` closures of `upload` and `download` are never called yet. Implement them before building UI on them.
- If you change `NetworkClientProtocol`, update `Tests/__PROJECT_NAME__Tests/Mocks/MockNetworkClient.swift` in the same change, or the test target stops compiling.
- No Alamofire, Moya or other HTTP libraries. Extend `NetworkClient` instead.
- Every new service method gets unit tests for success and failure using `MockNetworkClient`.
EOF
}

# ─── testing.md ──────────────────────────────────────────────────────────────

_generate_rule_testing() {
    local rules_dir="$1"
    local file="${rules_dir}/testing.md"

    _claude_render <<'EOF' > "$file"
---
paths:
  - "Tests/**/*"
  - "UITests/**/*"
---

# Tests

## Unit tests (`Tests/__PROJECT_NAME__Tests/`)
EOF

    if [[ "$SWIFT_VERSION" == "6" ]]; then
        _claude_render <<'EOF' >> "$file"
- Use Swift Testing: `import Testing`, `@testable import __PROJECT_NAME__`, `@Test`, `#expect`, `try #require(...)` for preconditions, `Issue.record(...)` for paths that must not be reached. Don't use `XCTestCase` or `XCTAssert*` here.
- One `struct` per suite. Set up in `init()`: every test gets a fresh instance, so there is no `setUp`/`tearDown`.
- Use `@Test(arguments:)` instead of copies of a test that differ only in input.
EOF
    else
        _claude_render <<'EOF' >> "$file"
- Use XCTest: `final class <Name>Tests: XCTestCase`, `@testable import __PROJECT_NAME__`, set up in `setUp()`, release in `tearDown()`, `XCTAssert*`, `try XCTUnwrap(...)` for preconditions, `XCTFail(...)` for paths that must not be reached.
- Test methods start with `test`. Use `async throws` test methods to await services.
EOF
    fi

    _claude_render <<'EOF' >> "$file"
- The scheme runs tests in parallel and in random order: no shared mutable `static` state, no order dependence, no real network.
- Test services with `Mocks/MockNetworkClient.swift`:
  - Set `mockResponse` to the exact type the service decodes: the DTO, not the domain model. For `SampleService` that is `[ItemResponse]`. The mock casts with `as? T` and throws `NetworkError.noData` on a mismatch, which looks like a service bug.
  - Set `mockError` for failure paths, and check `requestCallCount`.
- Cover the error path of every service and view-model method.

## UI tests (`UITests/__PROJECT_NAME__UITests/`)
- XCTest/XCUITest only: Swift Testing can't drive `XCUIApplication`. Single-test filters use no `()`: `-only-testing:__PROJECT_NAME__UITests/<Class>/<testMethod>`.
EOF

    if [[ "$SWIFT_VERSION" == "6" ]]; then
        _claude_render <<'EOF' >> "$file"
- UI test classes are `@MainActor final class ...: XCTestCase`, like the generated one: `XCUIApplication` is main-actor isolated.
EOF
    fi

    _claude_render <<'EOF' >> "$file"
- Find elements by `accessibilityIdentifier`, not by visible text, which changes with copy and localization. Add the identifier in the view when you need one.
- Keep UI tests to launch and critical flows. Logic belongs in unit tests.

## Running
- Run `xcodegen generate` after adding or renaming a test file, before `xcodebuild test`.
- The test commands, and how to tell that a filtered run actually ran tests, are in `CLAUDE.md`.
EOF
}

# ─── xcodegen.md ─────────────────────────────────────────────────────────────

_generate_rule_xcodegen() {
    local rules_dir="$1"
    local file="${rules_dir}/xcodegen.md"

    _claude_render <<'EOF' > "$file"
---
paths:
  - "project.yml"
---

# project.yml (XcodeGen)

- `project.yml` is the source of truth for targets, settings, schemes and packages. `__PROJECT_NAME__.xcodeproj` is regenerated from it and git-ignored. `Sources/Configuration/Info.plist` is generated from the targets' `info:` blocks.
- After editing, run `xcodegen generate`, then build. A YAML or spec error also fails the end-of-turn hook.
EOF

    if _claude_has_extra_targets; then
        _claude_render <<'EOF' >> "$file"
- The app targets __APP_TARGETS__ are written out in full and compile the same `Sources/`. A change to one app target's `settings`, `info.properties`, `dependencies` or `entitlements` must be made in all of them. Only `configFiles` (which xcconfig) and the `PRODUCT_BUNDLE_IDENTIFIER` suffix differ on purpose.
EOF
    else
        _claude_render <<'EOF' >> "$file"
- There is one app target, `__PROJECT_NAME__`, plus the test targets `__PROJECT_NAME__Tests` and `__PROJECT_NAME__UITests`.
EOF
    fi

    _claude_render <<'EOF' >> "$file"
- The deployment target appears in `settings.base` (`IPHONEOS_DEPLOYMENT_TARGET`) and in every target's `deploymentTarget`, test targets included. Change them together.
- Settings shared by every target go in the top-level `settings.base`. Don't copy them into each target.
- New Swift files need no change here. `Sources/` is a folder source (xcconfigs are excluded), and tests come from `Tests/__PROJECT_NAME__Tests/` and `UITests/__PROJECT_NAME__UITests/`.
- Swift packages:
  - Ask before adding one.
  - Declare it under the top-level `packages:` with a version requirement (`from:` or `exactVersion:`).
  - Add `- package: <Name>` to the `dependencies` of every app target, and to `__PROJECT_NAME__Tests` only if tests import it.
- Per-environment values belong in the xcconfigs and are referenced here as `$(VAR)`. Never hard-code a URL or display name in a target.
EOF

    if _claude_has_extra_targets; then
        _claude_render <<'EOF' >> "$file"
- Only the `__PROJECT_NAME__` scheme runs tests (in parallel, random order). Don't add test targets to the other schemes (__EXTRA_TARGETS__).
EOF
    fi
}

# ─── configuration.md ────────────────────────────────────────────────────────

_generate_rule_configuration() {
    local rules_dir="$1"
    local file="${rules_dir}/configuration.md"

    _claude_render <<'EOF' > "$file"
---
paths:
  - "Sources/Configuration/**/*"
  - "Sources/Core/Utils/Configuration.swift"
---

# Build configuration (xcconfig)

EOF

    {
        printf '%s' "- One xcconfig per app target: \`Production.xcconfig\` → \`${PROJECT_NAME}\`"
        [[ "$QA_TARGET" == "yes" ]] && printf '%s' ", \`QA.xcconfig\` → \`${PROJECT_NAME}QA\`"
        [[ "$DEV_TARGET" == "yes" ]] && printf '%s' ", \`Development.xcconfig\` → \`${PROJECT_NAME}Dev\`"
        printf '%s\n' ". Debug and Release of a target share the same file; don't create Debug/Release variants."
    } >> "$file"

    _claude_render <<'EOF' >> "$file"
- To add a value:
  1. Add `KEY = value` to every xcconfig.
  2. Map it in every app target's `info.properties` in `project.yml` (`MyKey: "$(KEY)"`).
  3. Add a typed static property to `Configuration` that reads `Bundle.main.object(forInfoDictionaryKey: "MyKey")`.
  Skipping a step crashes at launch (`Configuration` uses `fatalError`) or leaves the value in one target only.
- `//` starts a comment in xcconfig files. Write URLs as `https:/$()/host`.
- Read configuration only through `Configuration`. Don't read `Bundle.main.infoDictionary` elsewhere, and don't hard-code hosts.
- Secrets: every xcconfig value is copied into Info.plist and ships readable inside the .ipa.
  - Never put API secrets, private keys, signing material, tokens or passwords here or anywhere in the repo.
  - Public identifiers are fine: base URLs, public client IDs, keys documented as publishable.
  - If a feature needs a real secret, stop and ask. It needs a server-side or runtime solution, not a build setting.
  - `.env` and `*.xcconfig.local` are git-ignored, but a value from a git-ignored file is still public once it is built into the app.
EOF
}

# ─── swiftui.md ──────────────────────────────────────────────────────────────

_generate_rule_swiftui() {
    local rules_dir="$1"
    local file="${rules_dir}/swiftui.md"

    _claude_render <<'EOF' > "$file"
---
paths:
  - "Sources/Modules/**/*"
  - "Sources/*.swift"
---

# SwiftUI views and view models

## Structure
- One folder per feature: `Sources/Modules/<Feature>/` with `<Feature>View.swift`, plus `<Feature>ViewModel.swift` when the screen has logic or async work.
EOF

    if [[ "${DEPLOYMENT_TARGET%%.*}" -ge 17 ]]; then
        _claude_render <<'EOF' >> "$file"
- View models are `@MainActor @Observable final class`. The owning view holds one in `@State private var viewModel = <Feature>ViewModel()`; child views get it as a plain property, or as `@Bindable var` when they need bindings. Don't use `ObservableObject`, `@Published` or `@StateObject`.
- A view that must accept a different service (previews, tests) takes it in its `init`, for example `init(service: <Name>ServiceProtocol = <Name>Service())`, and builds its view model there with `_viewModel = State(initialValue: <Feature>ViewModel(service: service))`. Never create a view model in a default argument: it doesn't compile in every language mode.
EOF
    else
        _claude_render <<'EOF' >> "$file"
- View models are `@MainActor final class <Feature>ViewModel: ObservableObject` with `@Published` state. The owning view holds one in `@StateObject private var viewModel = <Feature>ViewModel()`; child views get it as `@ObservedObject var viewModel`. Don't use `@Observable` or `@Bindable`: they need iOS 17, and this app supports iOS __DEPLOYMENT_TARGET__.
- A view that must accept a different service (previews, tests) takes it in its `init`, for example `init(service: <Name>ServiceProtocol = <Name>Service())`, and builds its view model there with `_viewModel = StateObject(wrappedValue: <Feature>ViewModel(service: service))`. Never create a view model in a default argument: it doesn't compile in every language mode.
EOF
    fi

    _claude_render <<'EOF' >> "$file"
- Inject services into view models as protocol types with defaults, for example `init(service: SampleServiceProtocol = SampleService())`, so tests and previews can pass their own implementation.
- Start async work in `.task { }`, which is cancelled when the view disappears, not in `.onAppear { Task { ... } }`.
- Model screen state explicitly (for example `idle`, `loading`, `loaded`, `failed`) and render every case. Show failures with `error.localizedDescription` (`NetworkError` is a `LocalizedError`). Never discard them with `try?`.
- Every view has a `#Preview` that works offline. Previews can't see the test target's mocks: declare a small implementation of the service protocol in the app target inside `#if DEBUG`, and pass it to the view.

## Colors
- Use only `Color.Theme.*`: Material 3 tokens generated from this app's seed color, light- and dark-aware. No `Color(red:green:blue:)`, hex, `.blue`/`.red`, new colorsets or `UIColor` literals. `ThemeColors` is the `UIColor` storage behind `Color.Theme`; don't use it in views.
- Pair content and container tokens: text on `primary` is `onPrimary`, on `surface` is `onSurface`, on `primaryContainer` is `onPrimaryContainer`. Use `error`/`onError` for failures.
- `AccentColor` is empty, so `.tint` is system blue. Use `Color.Theme.primary` explicitly where the brand color is meant.

## Accessibility
- Use text styles (`.font(.body)`, `.headline`) so Dynamic Type works. No fixed font sizes.
- Give icon-only buttons and meaningful images an `accessibilityLabel`. Mark decorative images `.accessibilityHidden(true)`.
- Add `.accessibilityIdentifier("...")` to elements UI tests interact with.

## Text
- A string literal in `Text("Welcome")` is a localization key. Build dynamic text with interpolation, not string concatenation.
EOF
}

# ─── swift-concurrency.md (Swift 6 only) ─────────────────────────────────────
# Assumes project.yml sets SWIFT_APPROACHABLE_CONCURRENCY: YES for Swift 6.

_generate_rule_swift_concurrency() {
    local rules_dir="$1"

    _claude_render <<'EOF' > "${rules_dir}/swift-concurrency.md"
---
paths:
  - "**/*.swift"
---

# Swift 6 concurrency

This project builds in the Swift 6 language mode with Approachable Concurrency (`SWIFT_APPROACHABLE_CONCURRENCY: YES` in `project.yml`). Data races are compile errors.

- `nonisolated` async functions run on the caller's actor. Services and `NetworkClient` therefore run on the main actor when a view model awaits them; their `URLSession` awaits don't block it. Mark a function `@concurrent` only for CPU-heavy work that must leave the caller's actor; its arguments and result must then be `Sendable`.
- View models are `@MainActor`. SwiftUI views are main-actor isolated already.
- Use async/await and `.task { }`. No `DispatchQueue`, completion handlers or `Task.detached` for app logic.
- Never silence a diagnostic with `@unchecked Sendable`, `nonisolated(unsafe)`, `@preconcurrency import` or `MainActor.assumeIsolated`. Fix the isolation (a value type, a `Sendable` type, or the right actor), or ask.
- Models and DTOs that cross actors are `Sendable` structs.
- `XCUIApplication` is main-actor isolated: mark UI test classes `@MainActor`.
- Keep `SWIFT_APPROACHABLE_CONCURRENCY` in `project.yml`. Without it, a `@MainActor` view model awaiting a service fails with `sending 'self.service' risks causing data races`.
EOF
}

# ─── fastlane.md (Fastlane only) ─────────────────────────────────────────────

_generate_rule_fastlane() {
    local rules_dir="$1"
    local file="${rules_dir}/fastlane.md"

    _claude_render <<'EOF' > "$file"
---
paths:
  - "fastlane/**/*"
  - "scripts/**/*"
  - "Gemfile"
---

# Fastlane and release scripts

- `scripts/*.sh` are thin wrappers for people. The logic lives in `fastlane/Fastfile`: change lanes there and keep each script a single `bundle exec fastlane ...` call.
- Run Fastlane through Bundler (`bundle exec fastlane <lane>`) so the `Gemfile` version is used.
- Lanes: `certificates` (match `appstore` and `development`), `build target:<Scheme>` (runs `xcodegen generate`, then builds an App Store IPA into `./build/`) and `beta target:<Scheme>` (`build`, then upload to TestFlight). The default target is `__PROJECT_NAME__`.
EOF

    if _claude_has_extra_targets; then
        {
            printf '%s' "- App targets and bundle IDs: \`${PROJECT_NAME}\` (\`${FULL_BUNDLE_ID}\`)"
            [[ "$QA_TARGET" == "yes" ]] && printf '%s' ", \`${PROJECT_NAME}QA\` (\`${FULL_BUNDLE_ID}.qa\`)"
            [[ "$DEV_TARGET" == "yes" ]] && printf '%s' ", \`${PROJECT_NAME}Dev\` (\`${FULL_BUNDLE_ID}.dev\`)"
            printf '%s\n' "."
        } >> "$file"
    else
        _claude_render <<'EOF' >> "$file"
- There is one app target, `__PROJECT_NAME__` (`__BUNDLE_ID__`).
EOF
    fi

    _claude_render <<'EOF' >> "$file"
- `match` uses git storage (`fastlane/Matchfile`). Every app bundle ID must be listed in its `app_identifier`. When you add an app target, add its bundle ID there and a `<name>_beta` convenience lane in the `Fastfile`.
- `fastlane/Appfile` holds the Apple ID and Team ID, and `Matchfile` the certificates repo URL. They are left empty for the developer to fill in; don't guess them.
- Never commit certificates, provisioning profiles, `.p8`/`.p12` keys, `MATCH_PASSWORD` or App Store Connect API keys. Read them from environment variables.
- Uploading is irreversible. Run `./scripts/testflight.sh` or the `beta` lanes only when the user asks in this conversation. `build` and `certificates` need signing credentials and network access: ask before running them too.
EOF
}
