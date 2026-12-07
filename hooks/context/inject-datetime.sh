#!/usr/bin/env bash
# UserPromptSubmit hook — inject current system date/time into Claude's context.
#
# Hook event: UserPromptSubmit (runs after user submits prompt, before Claude reads it).
# stdout from this hook is appended to Claude's view of the prompt as additional context.
#
# Eliminates the failure mode: Claude infers time-of-day from conversational context
# (e.g. "we started this morning" → assumes still morning hours later) instead of
# checking the system clock. The system clock is always 1 tool-call away — but Claude
# tends to use conversational inference when not forced to verify.
#
# Ref: antifragile.md 2026-05-18 "Check `date` before reasoning about time-of-day".
#
# Output format: structured multi-line tag. Claude parses each field independently.
# weekday + ISO date + 24h time + tz name + UTC offset + unix epoch.
#
# ONE clock read. Each field used to be its own `date` call, so a second ticking between two calls
# made them disagree: `time` a second off `unix`, and at midnight a weekday from one day beside the
# date of the next. One format string, one call; `%n` is a newline in both BSD and GNU date, and
# the output is byte-identical to the six-call version (tests/inject-datetime.test.sh).

set -euo pipefail

date '+<system-time>%nweekday: %A%ndate: %Y-%m-%d%ntime: %H:%M:%S%ntimezone: %Z (%z)%nunix: %s%n</system-time>'
