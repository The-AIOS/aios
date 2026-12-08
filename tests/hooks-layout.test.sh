#!/usr/bin/env bash
# hooks/ is grouped by domain (#309). v0.8.19 left a forwarding file at each old top-level path for one
# release; v0.8.24 removes them (#330). The top level holds only folders, _index.md, requirements.txt
# and .gitattributes; no file outside CHANGELOG history, the installer's migration map and the tests
# that exercise it names an old top-level path, so references cannot drift back; and the installer
# keeps repairing a settings.json that still names one (with the file gone, its [ ! -f ] guard would
# otherwise make that hook a silent no-op).
# Usage: bash tests/hooks-layout.test.sh [repo-root]. Written for bash 3.2.
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT" || exit 1
pass=0; fail=0
ok(){ pass=$((pass+1)); echo "  ok   $1"; }
no(){ fail=$((fail+1)); echo "  FAIL $1"; }
echo "hooks-layout"

# The 45 old top-level names (v0.8.19's forwarding files), fixed here: the files themselves are gone.
OLD="aios-commit aios-health.py aios-note-append aios-snapshot aios-star-check aios-star-check.ps1 buffer-status.py bus-dead-letters.py bus_log.py clip context-floor.py context-load-audit.py context-rungs.py floor-at-start.py freshness-probe.sh guard-venture-mount.py inject-datetime.ps1 inject-datetime.sh install-git-hooks.ps1 install-git-hooks.sh install-settings.py issue-scrub.py list-agents.py markitdown-convert.py model-switch-log.py motion-check.py motion-render.py observed-staleness.py openrouter.py page-fit.py pipeline-executor.py provenance.py recall.py resolve-tier route-insight.py run-trust-check.py session-names.py suggest-agent-hint.py team-plan.py transcribe.py transcript-inventory.py transcript-secret-scan.py unfinished-work.sh video-watch.py whoami"

top=$(git ls-files hooks | awk -F/ 'NF==2' | grep -vE '^hooks/(_index\.md|requirements\.txt|\.gitattributes)$')
[ -z "$top" ] && ok "the top level holds only folders, _index.md, requirements.txt and .gitattributes" || no "files at hooks/ top level:
$top"
fwd=$(git grep -lE 'Moved to hooks/[a-z-]+/' -- hooks | head -5)
[ -z "$fwd" ] && ok "no forwarding file is left anywhere under hooks/" || no "forwarding files left: $fwd"

names=$(for n in $OLD; do printf '%s\n' "$n"; done | sed 's/[.]/\\./g' | paste -sd'|' -)
# A `<ref>:hooks/...` path names a file inside an OLDER commit (a pinned pre-#309 control), so it keeps
# the old layout on purpose: a colon before hooks/ is skipped. A slash is not: `~/aios/hooks/<old>` is
# the commonest way to write one. A backslash counts as a separator too: the Windows lane in
# .github/workflows runs `.\hooks\<file>.ps1`, and that is where an old path last survived.
hits=$(git grep -nE "(^|[^a-zA-Z0-9_.:-])hooks[/\\\\]($names)([^a-zA-Z0-9_-]|$)" -- . \
        ':!CHANGELOG.md' ':!tests/hooks-layout.test.sh' ':!hooks/install/install-settings.py' ':!tests/install-settings.test.sh' \
        ':!tests/self-running.test.sh' | head -10)
[ -z "$hits" ] && ok "nothing outside the migration and its tests names an old top-level hook path" || no "old paths still referenced:
$hits"

grep -q '^MOVED = {' hooks/install/install-settings.py && grep -q '~ move' hooks/install/install-settings.py \
  && ok "install-settings.py still moves a settings.json path off an old top-level hook" || no "the installer's ~ move migration is gone"
grep -q 'self-running.py" callers' plugins/aios/commands/update.md \
  && ok "the update asks what still runs a deleted hooks/ file before deleting it" || no "update.md does not check callers before deleting"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
