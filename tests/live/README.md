# tests/live: checks that need a live, signed-in Claude Code

Everything else under `tests/` runs in CI. These scripts don't: each one starts real headless Claude Code sessions, which need a signed-in account and cost a few short model runs. CI has neither, so they're run by hand.

| Script | What it proves | Run it |
|---|---|---|
| `defenses-probe.sh` | That the rules `/aios:defenses` Raised writes actually fire in Claude Code's sandbox, judged by side effects and recorded denials, never by the agent's word (#346). The context floor, as `CLAUDE.md` prescribes it, runs there without a question (#614). Also that a protected session, started from the script's own plan, holds against a planted settings file, hook, connector, skill and `CLAUDE.md`. | `AIOS_LIVE_PROBE=1 bash tests/live/defenses-probe.sh` |

**When to run them:**
- on every Claude Code minor version bump, because these settings have changed meaning before (`autoAllowBashIfSandboxed` in 2.1.324);
- and on any change to what they check.

**Where the result goes:** in the PR that relies on it, with the pass count, the Claude Code version (`claude --version`) and the OS. A script here never prints a secret, and it cleans up what it creates.
