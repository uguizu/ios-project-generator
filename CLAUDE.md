# CLAUDE.md - ios-start-script Generator

## What This Project Is
A self-contained bash script (`generate.sh`) that interactively generates iOS/SwiftUI projects scaffolded with XcodeGen.

## Project Structure
- `generate.sh` — Entry point. Sources all lib modules and runs `main()`.
- `lib/utils.sh` — Colors, formatting, print helpers
- `lib/validation.sh` — Input validation functions
- `lib/prompts.sh` — Interactive prompts and input collection
- `lib/scaffold.sh` — Directory structure creation
- `lib/git.sh` — Git init and post-generation summary
- `lib/m3_engine.js` — Bundled M3 color algorithm (JavaScriptCore, run via `osascript`)
- `lib/templates/` — Heredoc template generators:
  - `project_yml.sh`, `gitignore.sh`, `swift_sources.sh`, `colors.sh`, `tests.sh`, `claude_md.sh`, `readme.sh`, `fastlane.sh`, `claude_hooks.sh`, `claude_rules.sh`

## How It Works
1. User runs `./generate.sh`
2. Script prompts for: project name, display name, primary color (6 presets + custom hex), org name, bundle ID prefix, deployment target, Swift version, output dir, QA target (Y/n), Dev target (Y/n), Fastlane (Y/n)
3. Validates all inputs (project name format, bundle ID format, deployment target >= 15.0)
4. Generates a complete project directory with: `project.yml`, `.gitignore`, SwiftUI source files, test files, `CLAUDE.md`, `README.md`, Claude Code hooks and rules (`.claude/`), Fastlane automation with wrapper scripts (optional)
5. Optionally initializes a git repo with initial commit

## Modifying Templates
Each template lives in its own file under `lib/templates/`:
- `lib/templates/project_yml.sh` — `generate_project_yml()` — XcodeGen project spec
- `lib/templates/gitignore.sh` — `generate_gitignore()` — git ignore rules
- `lib/templates/swift_sources.sh` — `generate_app_swift()`, `generate_content_view()`, `generate_assets()`, `generate_configuration()`
- `lib/templates/tests.sh` — `generate_unit_tests()`, `generate_ui_tests()`
- `lib/templates/claude_md.sh` — `generate_claude_md()` — lean, always-loaded project memory (~45–55 lines)
- `lib/templates/readme.sh` — `generate_readme()` — project README with setup and script docs
- `lib/templates/fastlane.sh` — `generate_fastlane()` — Fastlane automation (Gemfile, Appfile, Matchfile, Fastfile) and wrapper scripts
- `lib/templates/claude_hooks.sh` — `generate_claude_hooks()` — Claude Code hooks (`.claude/settings.json`, `.claude/hooks/*.sh`)
- `lib/templates/claude_rules.sh` — `generate_claude_rules()` — path-scoped Claude Code rules (`.claude/rules/*.md`); also holds `_claude_render` and `_claude_app_targets_md`, which `claude_md.sh` uses

## Multi-Target Architecture
Generated projects support three app targets (QA and Dev are optional, default: yes):
- **Production** (`${PROJECT_NAME}`) — original display name, production API URL
- **QA** (`${PROJECT_NAME}QA`) — appends " QA" to display name, `.qa` bundle ID suffix
- **Development** (`${PROJECT_NAME}Dev`) — appends " Dev" to display name, `.dev` bundle ID suffix

Config files are tied to **targets** (not build configurations):
- `Sources/Configuration/Production.xcconfig` — always generated
- `Sources/Configuration/QA.xcconfig` — generated when `QA_TARGET=yes`
- `Sources/Configuration/Development.xcconfig` — generated when `DEV_TARGET=yes`

Each xcconfig sets `API_BASE_URL` and `APP_DISPLAY_NAME`. Both Debug and Release builds of the same target use the same xcconfig. Debug/Release only control compiler optimization.

CLI args: `--qa-target <yes/no>`, `--dev-target <yes/no>`. Global vars: `QA_TARGET`, `DEV_TARGET`. Normalization helper: `normalize_yes_no()` in `lib/prompts.sh`.

## Fastlane Automation
Generated projects optionally include Fastlane automation (default: yes):
- `Gemfile` — Ruby dependencies (Fastlane)
- `fastlane/Appfile` — App identifier and team configuration
- `fastlane/Matchfile` — Certificate management (git-synced), includes all enabled target bundle IDs
- `fastlane/Fastfile` — Lanes: `certificates`, `build`, `beta`, plus per-target convenience lanes
- `scripts/setup.sh`, `certificates.sh`, `build.sh`, `testflight.sh` — Developer-friendly wrapper scripts

CLI arg: `--fastlane <yes/no>`. Global var: `FASTLANE`. Follows the same optional-feature pattern as QA/Dev targets.

## Claude Code Hooks
Every generated project gets a `.claude/` directory (always generated, no CLI flag):
- `.claude/settings.json` — registers hooks via `"$CLAUDE_PROJECT_DIR"/.claude/hooks/...` so they work from any cwd
- `.claude/hooks/format-swift.sh` — `PostToolUse` (Edit|MultiEdit|Write): `xcrun swift-format --in-place` on edited `.swift` files
- `.claude/hooks/xcodegen.sh` — `Stop`: `cd` to the project root and run `xcodegen generate --use-cache` (cache lives in `~/.xcodegen/cache`, still regenerates on file add/remove/rename); exits 2 on failure (Claude sees the error), exits 1 when `stop_hook_active` is already true (no infinite loop)
- `.swift-format` — matches the Swift templates (4-space indent, 120 columns, 1 space before trailing comments, `private extension` and `@testable import` kept). If you change Swift template style, keep this config in sync so the format hook stays a no-op on untouched code.

The Stop hook only runs after a turn ends, so the generated `CLAUDE.md` must keep telling Claude to run `xcodegen generate` itself before `xcodebuild` in a turn that added/removed/renamed files or changed `project.yml`.

Both hooks must exit 0 silently when their tool (`swift-format`, `xcodegen`, `python3`) is missing, and stay bash 3.2 compatible. The generated `.gitignore` excludes `.claude/settings.local.json` and `CLAUDE.local.md`.

## Claude Code Rules
Every generated project gets a lean `CLAUDE.md` plus path-scoped rules in `.claude/rules/` (always generated, no CLI flag). A rule loads only when Claude reads or edits a file matching its `paths:` globs:

| Rule | `paths` | Emitted when | Varies on |
|---|---|---|---|
| `network.md` | `Sources/Core/{Network,Services,Models}/**/*` | always | — |
| `testing.md` | `Tests/**/*`, `UITests/**/*` | always | Swift 5 (XCTest) vs 6 (Swift Testing, `@MainActor` UI tests) |
| `xcodegen.md` | `project.yml` | always | QA/Dev target list |
| `configuration.md` | `Sources/Configuration/**/*`, `Sources/Core/Utils/Configuration.swift` | always | QA/Dev xcconfig list |
| `swiftui.md` | `Sources/Modules/**/*`, `Sources/*.swift` | always | iOS ≥ 17 (`@Observable`) vs < 17 (`ObservableObject`) |
| `swift-concurrency.md` | `**/*.swift` | `SWIFT_VERSION=6` | — |
| `fastlane.md` | `fastlane/**/*`, `scripts/**/*`, `Gemfile` | `FASTLANE=yes` | QA/Dev target list |

Invariants (CI checks the first three with `.github/scripts/check-claude-rules.sh`):
- Every rule starts with YAML frontmatter containing a non-empty `paths:` list. No unscoped rules: invalid YAML or a missing `paths` silently turns a rule into an always-on one.
- No HTML comments in rule files, and no unrendered `__TOKENS__`.
- Disabled features leave no trace: no QA/Dev names when those targets are off, no Fastlane text when Fastlane is off.
- Rule text is written in quoted heredocs piped through `_claude_render` (replaces `__PROJECT_NAME__` etc.), so backticks, `$()` and globs stay literal.
- Rules quote real generated paths and types (`Services/Sample/`, `Mocks/MockNetworkClient.swift`, `ItemResponse`, `Color.Theme`). When you rename one in a template, update the rule text.
- `swiftui.md`, `testing.md` and `swift-concurrency.md` must match the Swift templates and `project.yml` settings (e.g. `SWIFT_APPROACHABLE_CONCURRENCY`, `@MainActor` UI tests), the same way `.swift-format` must.
- Commands in the generated `CLAUDE.md` must work as written: generic simulator destination for builds, a UDID from `xcrun simctl list devices available` for tests, and `()` on Swift Testing single-test filters.

## Compatibility
- Targets macOS bash 3.2 (ships with macOS) — no bash 4+ features used
- Custom hex colors use `osascript -l JavaScript` (JavaScriptCore, ships with macOS) to run the bundled M3 engine
- Generated projects require `xcodegen` (`brew install xcodegen`) to produce `.xcodeproj`

## Git Conventions
- Use [Conventional Commits](https://www.conventionalcommits.org/) for all commit messages
- Format: `<type>(<scope>): <description>`
- Types: `feat`, `fix`, `docs`, `style`, `refactor`, `test`, `chore`, `build`, `ci`
- Examples: `feat(generator): add SwiftUI template`, `fix(validation): handle empty bundle ID`

## Testing Changes
```bash
OUT=$(mktemp -d)                         # Never generate test projects inside this repo
./generate.sh --defaults --output-dir "$OUT"
.github/scripts/check-claude-rules.sh "$OUT/MyApp" "configuration fastlane network swift-concurrency swiftui testing xcodegen"
cd "$OUT/MyApp"        # Enter generated project
xcodegen generate      # Generate Xcode project from project.yml
open MyApp.xcodeproj   # Open in Xcode and verify it builds
```
