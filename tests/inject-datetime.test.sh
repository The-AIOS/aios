#!/usr/bin/env bash
# hooks/context/inject-datetime.sh reads the clock ONCE, so its fields always agree.
#
# It used to call `date` once per field. A second ticking between two calls made the fields
# disagree; at midnight the weekday came from one day and the date from the next. The clock here
# is a stand-in `date` that moves one second on EVERY call, starting at 23:59:59 UTC, so a script
# that reads it more than once is caught every time rather than once a day. The checker is proven
# able to fail first, on a six-call script of the old shape: a check that cannot fail proves nothing.
#
# The PowerShell twin cannot run on every CI runner, so its single read is checked in the source.
# Canonical-only (Tier 0). Run:  bash tests/inject-datetime.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SH="$ROOT/hooks/context/inject-datetime.sh"
PS1="$ROOT/hooks/context/inject-datetime.ps1"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/      /'; FAIL=$((FAIL+1)); }

REAL=$(command -v date)
if "$REAL" -d @0 +%s >/dev/null 2>&1; then at(){ "$REAL" -d "@$1" "${@:2}"; }; else at(){ "$REAL" -r "$1" "${@:2}"; }; fi
BASE=1796687999   # 2026-12-07 23:59:59 UTC, a Monday: the next second is Tuesday 2026-12-08

tmp=$(mktemp -d "${TMPDIR:-/tmp}/idt.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat > "$tmp/bin/date" <<STUB
#!/bin/sh
# A clock that ticks one second per call. Counts calls in \$tmp/calls.
n=\$(cat "$tmp/calls" 2>/dev/null || echo 0); echo \$((n + 1)) > "$tmp/calls"
e=\$(($BASE + n))
if "$REAL" -d @0 +%s >/dev/null 2>&1; then exec "$REAL" -d "@\$e" "\$@"; else exec "$REAL" -r "\$e" "\$@"; fi
STUB
chmod +x "$tmp/bin/date"

run(){ rm -f "$tmp/calls"; TZ=UTC PATH="$tmp/bin:$PATH" bash "$1"; }
field(){ printf '%s\n' "$1" | sed -n "s/^$2: //p"; }
# Every field must describe the instant in `unix`.
agrees(){
  local out="$1" u w d t z
  u=$(field "$out" unix); w=$(field "$out" weekday); d=$(field "$out" date); t=$(field "$out" time); z=$(field "$out" timezone)
  [ -n "$u" ] || return 1
  [ "$w|$d|$t|$z" = "$(TZ=UTC at "$u" '+%A|%Y-%m-%d|%H:%M:%S|%Z (%z)')" ]
}

echo "── the checker can fail: a six-call script of the old shape, on the ticking clock ──"
cat > "$tmp/old.sh" <<'OLD'
cat <<EOF
<system-time>
weekday: $(date '+%A')
date: $(date '+%Y-%m-%d')
time: $(date '+%H:%M:%S')
timezone: $(date '+%Z') ($(date '+%z'))
unix: $(date '+%s')
</system-time>
EOF
OLD
out=$(run "$tmp/old.sh")
[ "$(cat "$tmp/calls")" = 6 ] && ok "control: the old shape calls date 6 times" || no "control: expected 6 calls" "$(cat "$tmp/calls")"
agrees "$out" && no "control: the checker passed fields that cross midnight" "$out" || ok "control: the checker catches fields that disagree ($(field "$out" weekday) beside $(field "$out" date))"

echo "── the hook ──"
out=$(run "$SH"); rc=$?
[ $rc = 0 ] && ok "the hook exits 0" || no "the hook exited $rc"
[ "$(cat "$tmp/calls")" = 1 ] && ok "the hook calls date once" || no "the hook calls date $(cat "$tmp/calls") times"
agrees "$out" && ok "every field describes the same instant, even at 23:59:59" || no "the fields disagree" "$out"
shape='^<system-time>
weekday: [A-Z][a-z]+day
date: [0-9]{4}-[0-9]{2}-[0-9]{2}
time: [0-9]{2}:[0-9]{2}:[0-9]{2}
timezone: [^ ]+ \([+-][0-9]{4}\)
unix: [0-9]+
</system-time>$'
python3 -c 'import re,sys; sys.exit(0 if re.fullmatch(sys.argv[1], sys.argv[2]) else 1)' "$shape" "$out" \
  && ok "the output keeps its seven-line shape" || no "the output shape changed" "$out"
expect=$(TZ=UTC at "$BASE" '+%A|%Y-%m-%d|%H:%M:%S|%s')
[ "$(field "$out" weekday)|$(field "$out" date)|$(field "$out" time)|$(field "$out" unix)" = "$expect" ] \
  && ok "it reads the stand-in clock, not some other one" || no "unexpected instant" "$out"

echo "── the PowerShell twin reads the clock once ──"
code=$(grep -v '^[[:space:]]*#' "$PS1")
reads=$(printf '%s\n' "$code" | grep -o -E 'Get-Date|::(Utc)?Now' | wc -l | tr -d ' ')
[ "$reads" = 1 ] && ok "inject-datetime.ps1 reads the clock once" || no "inject-datetime.ps1 reads the clock $reads times" "$(printf '%s\n' "$code" | grep -n -E 'Get-Date|::(Utc)?Now')"
printf '%s\n' "$code" | grep '\[DateTimeOffset\]\$now).ToUnixTimeSeconds()' >/dev/null \
  && ok "its unix field comes from that one read" || no "its unix field is not derived from \$now"
LC_ALL=C grep -q '[^ -~[:space:]]' "$PS1" && no "inject-datetime.ps1 is no longer ASCII-only (Windows PowerShell 5.1 reads it as CP1252)" || ok "inject-datetime.ps1 stays ASCII-only"

echo ""
echo "── RESULT: $PASS passed, $FAIL failed  (bash $BASH_VERSION) ──"
[ "$FAIL" = 0 ]
