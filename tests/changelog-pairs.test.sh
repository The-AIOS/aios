#!/usr/bin/env bash
# The pairs: line (#438): hooks/pipeline/changelog-pairs.py against the fixture the App tests against
# too (tests/fixtures/changelog-pairs.cases.json), plus `check` against announced surface versions.
# Canonical-only (Tier 0). bash 3.2. Run: bash tests/changelog-pairs.test.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
P="$ROOT/hooks/pipeline/changelog-pairs.py"; FX="$ROOT/tests/fixtures/changelog-pairs.cases.json"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; FAIL=$((FAIL+1)); }
T=$(mktemp -d "${TMPDIR:-/tmp}/pairs.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT

echo "── the shared fixture: every line and every excerpt ──"
out=$(python3 - "$P" "$FX" <<'PY'
import importlib.util, json, sys
s = importlib.util.spec_from_file_location("cp", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
fx = json.load(open(sys.argv[2], encoding="utf-8"))
for c in fx["lines"]:
    p, why = m.parse_line(c["line"])
    good = (p is not None) == c["valid"] and (not c["valid"] or p == c["pairs"])
    print(("OK " if good else "BAD ") + "line %s → %s" % (c["line"], "valid" if p is not None else "invalid (%s)" % why))
for c in fx["excerpts"]:
    got = m.resolve(c["changelog"], c["entry"], log=lambda msg: None)
    print(("OK " if got == c["expected"] else "BAD ") + "excerpt: %s → %s" % (c["about"], json.dumps(got, sort_keys=True)))
PY
)
while IFS= read -r l; do case "$l" in "OK "*) ok "${l#OK }" ;; "BAD "*) no "${l#BAD }" ;; esac; done <<EOF
$out
EOF
[ "$(printf '%s\n' "$out" | grep -c '^OK ')" -ge 20 ] && ok "control: the fixture ran (20+ cases)" || no "the fixture did not run"

echo "── check: the running surfaces against the newest pairing ──"
printf '## 2026-12-04 — B\n\n`hash: b2`\n`pairs: aios-app ≥ 0.18.1 · aios-glass ≥ 0.5.19`\n' > "$T/CHANGELOG.md"
mkdir -p "$T/s"
surf(){ printf '{"surface":"%s","pid":1,"version":"%s"}' "$1" "$2" > "$T/s/$1.json"; }
chk(){ python3 "$P" check --changelog "$T/CHANGELOG.md" --surfaces "$T/s"; }
surf app 0.17.1
case "$(chk)" in *"aios-app 0.17.1 is older than the 0.18.1"*) ok "an App older than the pair: told to update it" ;; *) no "older App: $(chk)" ;; esac
case "$(chk)" in *"aios-glass not running here; this release expects ≥ 0.5.19"*) ok "a surface not running: says which version the release expects" ;; *) no "absent Glass: $(chk)" ;; esac
surf app 0.18.1; case "$(chk)" in *"aios-app 0.18.1 ok"*) ok "the paired version itself: ok" ;; *) no "equal version: $(chk)" ;; esac
surf app 0.18.1-beta.2; case "$(chk)" in *"older than"*) ok "a beta of the paired version sorts below it (semver), so it is told to update" ;; *) no "beta read as satisfying its release: $(chk)" ;; esac
surf app 0.19.0; case "$(chk)" in *"aios-app 0.19.0 ok"*) ok "a newer App: ok" ;; *) no "newer App: $(chk)" ;; esac
printf '## 2026-12-04 — B\n\n`hash: b2`\n' > "$T/CHANGELOG.md"
[ "$(chk)" = "pairs: none" ] && ok "no pairs: line: 'pairs: none', nothing to say" || no "no pairing: $(chk)"
printf '## 2026-12-04 — B\n\n`hash: b2`\n`pairs: aios-app >= 0.18.1`\n' > "$T/CHANGELOG.md"
[ "$(chk 2>/dev/null)" = "pairs: none" ] && chk 2>&1 >/dev/null | grep -F "read as absent" >/dev/null && ok "an invalid line is absent and logged, never a guessed pairing" || no "invalid line: $(chk 2>&1)"

echo "── RESULT: $PASS passed, $FAIL failed  (${BASH_VERSION:+bash $BASH_VERSION}) ──"
[ "$FAIL" = 0 ]
