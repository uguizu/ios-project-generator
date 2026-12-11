#!/bin/bash
# ─── Claude Code Hooks ───────────────────────────────────────────────────────
# Generates .claude/settings.json plus two hook scripts:
#   - format-swift.sh: PostToolUse hook that auto-formats .swift files via
#                      `xcrun swift-format` after each Edit/MultiEdit/Write.
#   - xcodegen.sh:     Stop hook that re-runs `xcodegen generate --use-cache`
#                      once at end of turn, surfacing parse errors to Claude.
# It also writes a project-root .swift-format whose settings match the Swift
# templates (4-space indent, 120 columns, ...) so formatting an edited file
# does not reflow code that was already there.
# Both hooks fail silently when their underlying tool is missing, so a
# developer without swift-format or xcodegen installed is never blocked.

generate_claude_hooks() {
    local base_dir="$1"

    mkdir -p "${base_dir}/.claude/hooks"

    _generate_claude_settings "$base_dir"
    _generate_format_hook "$base_dir"
    _generate_xcodegen_hook "$base_dir"
    _generate_swift_format_config "$base_dir"

    chmod +x "${base_dir}/.claude/hooks/"*.sh
}

# ─── settings.json ───────────────────────────────────────────────────────────

_generate_claude_settings() {
    local base_dir="$1"

    cat <<'JSON' > "${base_dir}/.claude/settings.json"
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Edit|MultiEdit|Write",
        "hooks": [
          { "type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/format-swift.sh" }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          { "type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/xcodegen.sh" }
        ]
      }
    ]
  }
}
JSON
}

# ─── format-swift.sh ─────────────────────────────────────────────────────────

_generate_format_hook() {
    local base_dir="$1"

    cat <<'HOOK' > "${base_dir}/.claude/hooks/format-swift.sh"
#!/bin/bash
# Auto-format Swift files after Edit/Write using `xcrun swift-format`.
# Exits 0 silently if the file is not Swift or if the formatter is unavailable.

payload=$(cat)

file_path=$(printf '%s' "$payload" | python3 -c "
import sys, json
try:
    data = json.load(sys.stdin)
    print(data.get('tool_input', {}).get('file_path', ''))
except Exception:
    pass
" 2>/dev/null)

[[ -z "$file_path" ]] && exit 0
[[ "$file_path" != *.swift ]] && exit 0
[[ ! -f "$file_path" ]] && exit 0

# Graceful no-op when the formatter isn't installed.
command -v xcrun >/dev/null 2>&1 || exit 0
xcrun --find swift-format >/dev/null 2>&1 || exit 0

xcrun swift-format --in-place "$file_path" 2>/dev/null || true
exit 0
HOOK
}

# ─── xcodegen.sh ─────────────────────────────────────────────────────────────

_generate_xcodegen_hook() {
    local base_dir="$1"

    cat <<'HOOK' > "${base_dir}/.claude/hooks/xcodegen.sh"
#!/bin/bash
# Stop hook: run `xcodegen generate` once at the end of every Claude turn so
# the .xcodeproj stays in sync after any file additions or project.yml edits.
# Running once per turn (instead of on every Edit/Write) avoids redundant
# regeneration when Claude makes multiple changes in a single response, and
# --use-cache skips it entirely when neither project.yml nor the source file
# list changed (the cache lives in ~/.xcodegen/cache, outside the project).
#
# This hook only fires after the turn ends. Within a turn, run
# `xcodegen generate` manually before any xcodebuild if files were added,
# removed or renamed, or project.yml changed.
#
# Failure modes:
#   - xcodegen not installed → silent exit 0 (does not block Claude).
#   - xcodegen fails on the first Stop of a turn → exit 2 so Claude sees the
#     error and can fix project.yml.
#   - xcodegen fails again after Claude was already prompted to continue
#     (stop_hook_active=true) → exit 1 with stderr to avoid an infinite loop.

payload=$(cat)

# Plain grep (no python3/jq dependency) so the loop guard always works.
stop_hook_active=0
if printf '%s' "$payload" | grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true'; then
    stop_hook_active=1
fi

# Graceful no-op when xcodegen isn't installed.
command -v xcodegen >/dev/null 2>&1 || exit 0

# Always run from the project root, even if Claude's shell cd'd elsewhere.
project_dir="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
cd "$project_dir" 2>/dev/null || exit 0
[[ -f project.yml ]] || exit 0

if ! output=$(xcodegen generate --use-cache 2>&1); then
    printf '%s\n' "$output" >&2
    if [[ "$stop_hook_active" == "1" ]]; then
        exit 1
    fi
    exit 2
fi

exit 0
HOOK
}

# ─── .swift-format ───────────────────────────────────────────────────────────

_generate_swift_format_config() {
    local base_dir="$1"

    # Matches the generated Swift templates so the format hook only touches
    # what Claude changed: 4-space indent, 120 columns, single space before
    # trailing comments, `private extension` and `@testable import` kept as
    # written. swift-format finds this file by searching upward from the
    # edited file.
    cat <<'JSON' > "${base_dir}/.swift-format"
{
  "version": 1,
  "indentation": { "spaces": 4 },
  "lineLength": 120,
  "spacesBeforeEndOfLineComments": 1,
  "rules": {
    "NoAccessLevelOnExtensionDeclaration": false,
    "OrderedImports": false
  }
}
JSON
}
