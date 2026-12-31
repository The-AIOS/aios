# tests/live: checks that need a live, signed-in Claude Code

Everything else under `tests/` runs in CI. These scripts don't: each one starts real headless Claude Code sessions, which need a signed-in account and cost a few short model runs. CI has neither, so they're run by hand.

| Script | What it proves | Run it |
|---|---|---|
| `defenses-probe.sh` | That the rules `/aios:defenses` Raised writes actually fire in Claude Code's sandbox, judged by side effects and recorded denials, never by the agent's word (#346). The context floor, as `CLAUDE.md` prescribes it, runs there without a question (#614). Also that a protected session, started from the script's own plan, holds against a planted settings file, hook, connector, skill and `CLAUDE.md`. | `AIOS_LIVE_PROBE=1 bash tests/live/defenses-probe.sh` |
| `named-sources-probe.sh` | That a session follows `CLAUDE.md` § Named sources (#365, #392): asked about something its notes don't say, it names the notes and what they can't show, and doesn't state the gap as a fact; asked for an opinion, it still gives one. The same questions run without the rule, for comparison. Pass an output folder to keep the answers and read them. | `AIOS_LIVE_PROBE=1 bash tests/live/named-sources-probe.sh` |

**When to run them:**
- on every Claude Code minor version bump, because these settings have changed meaning before (`autoAllowBashIfSandboxed` in 2.1.324);
- and on any change to what they check.

**Where the result goes:** in the PR that relies on it, with the pass count, the Claude Code version (`claude --version`) and the OS. A script here never prints a secret, and it cleans up what it creates.
