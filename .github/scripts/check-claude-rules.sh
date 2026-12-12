#!/bin/bash
# Checks the Claude Code files of a generated project.
#
# Usage: check-claude-rules.sh <project-dir> <expected-rules> [<forbidden-regex>]
#   <expected-rules>   space-separated rule basenames, e.g. "network testing"
#   <forbidden-regex>  extended regex that must not appear in CLAUDE.md,
#                      .claude/rules, README.md or scripts/ (e.g. disabled targets)
#
# Why: a rule whose YAML frontmatter doesn't parse is silently loaded as an
# always-on rule, so a templating bug would go unnoticed without this check.
set -euo pipefail

project_dir="$1"
expected_rules="$2"
forbidden="${3:-}"
status=0

fail() {
    echo "::error::$*"
    status=1
}

cd "$project_dir"

# CLAUDE.md stays lean (the docs' target is under 200 lines).
[ -f CLAUDE.md ] || fail "CLAUDE.md is missing"
lines="$(wc -l < CLAUDE.md | tr -d ' ')"
echo "CLAUDE.md: ${lines} lines"
[ "$lines" -lt 200 ] || fail "CLAUDE.md has ${lines} lines (limit 199)"

# Exactly the expected rule files exist.
actual="$(find .claude/rules -name '*.md' -exec basename {} .md \; | sort | tr '\n' ' ' | sed 's/ $//')"
wanted="$(echo "$expected_rules" | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')"
echo "rules: ${actual}"
[ "$actual" = "$wanted" ] || fail "expected rules '${wanted}', found '${actual}'"

# Every rule has parseable frontmatter with a non-empty `paths` list, and no HTML comments.
ruby -ryaml -e '
  failed = false
  ARGV.each do |file|
    lines = File.readlines(file)
    unless lines.first&.chomp == "---"
      puts "::error file=#{file}::line 1 must be ---"; failed = true; next
    end
    close = lines[1..].index { |l| l.chomp == "---" }
    unless close
      puts "::error file=#{file}::frontmatter has no closing ---"; failed = true; next
    end
    begin
      data = YAML.safe_load(lines[1, close].join)
    rescue Psych::Exception => e
      puts "::error file=#{file}::frontmatter is not valid YAML: #{e.message}"; failed = true; next
    end
    paths = data.is_a?(Hash) ? data["paths"] : nil
    unless paths.is_a?(Array) && !paths.empty? && paths.all? { |p| p.is_a?(String) && !p.empty? }
      puts "::error file=#{file}::frontmatter needs a non-empty paths list"; failed = true; next
    end
    if lines.any? { |l| l.include?("<!--") }
      puts "::error file=#{file}::rules must not contain HTML comments"; failed = true; next
    end
    puts "#{file}: paths #{paths.inspect}"
  end
  exit(failed ? 1 : 0)
' .claude/rules/*.md || status=1

# No unrendered template tokens or shell expansions.
if grep -nE '__[A-Z_]+__|\$\{' CLAUDE.md .claude/rules/*.md; then
    fail "unrendered template tokens found"
fi

# Nothing from disabled features leaks into the docs.
if [ -n "$forbidden" ]; then
    targets="CLAUDE.md .claude/rules README.md"
    [ -d scripts ] && targets="${targets} scripts"
    # shellcheck disable=SC2086 # word splitting of the target list is intended
    if grep -rnE "$forbidden" $targets; then
        fail "found text for a disabled feature (pattern: ${forbidden})"
    fi
fi

exit "$status"
