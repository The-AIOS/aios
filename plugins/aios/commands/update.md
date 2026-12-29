---
tags:
  - aios
  - command
  - sync
  - infra
description: >-
  Pull latest shared infrastructure from The-AIOS/aios and auto-apply
  every change. Operator content is never touched; framework infra is
  always overwritten, scripts are re-run, and a tracker-independent
  completeness reconcile guarantees the vault matches canonical HEAD.
allowed-tools: >-
  mcp__obsidian__*, Bash(git:*), Bash(rm:*), Bash(mkdir:*), Bash(diff:*),
  Bash(cat:*), Bash(cp:*), Bash(mv:*), Bash(bash:*), Bash(pwsh:*),
  Read, Write, Edit, Grep
---

# /aios:update — Framework Infrastructure Sync (auto-apply)

Pulls the latest framework from The-AIOS/aios (or whatever upstream is tracked in `.aios-update`) and **auto-applies every change.** Framework infra is **mandatory** — every Tier 1 file is overwritten byte-identical to upstream. If the operator customized one, their version is backed up to `vault/04 - backups/aios-update-{date}/` first, then overwritten + the operator is told what was backed up. Scripts that were updated are **automatically re-executed** (e.g. wrapper installer) so the update lands complete, not just the files. After the replace + execute pass, a **completeness reconcile** (Step 6.5) diffs the vault against canonical HEAD directly — so a desynced tracker self-heals rather than silently orphaning content — and the tracker advances only on a clean, fully-applied run. Duplicate cleanup is **opt-in** (`--cleanup`, report-first); it's after-migration scaffolding, off the default path.

Read the framework upstream URL from `.aios-update` (`repo=` field). If `.aios-update` doesn't exist OR is missing the `repo=` field, default to `https://github.com/The-AIOS/aios.git` and ask the operator once to confirm. Also read `USER.md` → `### /aios:update` for command personalizations (if any).

> ⚠️ **Operator-personal files are NEVER overwritten.** Hard denylist (Tier 2 — see below): `USER.md`, `INTENT.md`, and any other `{IDENTITY}.md` at repo root (e.g. session-specific identity files), everything under `vault/00 - notes/{context,projects,ideas,reflections,logs}/`, everything under `vault/01 - calendar/`, `vault/02 - assets/`, `vault/03 - export/`, `vault/04 - backups/`, all `{layer}/custom/` folders, all `{layer}/<company>/` folders, `.aios-update`, `.claude/` (operator's per-machine Claude Code config), `vault/.obsidian/workspace.json` (operator's per-machine Obsidian UI state). Framework infra wins on its files; operator content wins on theirs.

## When to use

When the upstream framework has new commits. `/today` and `/close-day` auto-detect BEHIND state and auto-fire this command. You can also run it manually anytime.

## What gets updated

### Tier 1: Mandatory infra (always replaced, never asked)

Every file below is overwritten byte-identical to upstream. If the operator customized one, their version is backed up first (see § Backup-on-divergence below).

- **Root docs:** `README.md`, `START-HERE.md`, `SETUP.md`, `CHEATSHEET.md`, `TOOLS.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, `AGENTS.md`, `EXTENSION-MAP.md`, `LICENSE-AUDIT.md`, `LICENSE`, `NOTICE`, `FORTRESS.md`, `MODEL-ROUTING.md`, `SECURITY.md`, `GLOSSARY.md`, `.gitignore` — **and, generically, every other `*.md` at the repo root.** This enumeration is the fast path; Step 6.5's reconcile diffs **all** root `*.md` against the vault, so a newly-added root doc ships (and self-heals a stale list) even before it's named here. (`validate.yml` also fails the build if a root doc is missing from this list — belt + suspenders.)
- **CLAUDE.md** (vault-level instructions — moved here from Tier 2 on 2026-05-25 per the "infra is infra" principle)
- **Templates:** `templates/aios/` (bundled templates, e.g. `templates/aios/about_me-template.md`) — never `templates/custom/` or `templates/<company>/`. (Moved from the layer root into `templates/aios/` to match the `{layer}/aios/` + `custom/` + `<company>/` convention used by agents, skills, and plugins.)
- **Skills:** every source folder under `skills/` — `skills/aios/` plus the vendored `skills/anthropic/`, `skills/superpowers/`, `skills/cloudflare/` — never `skills/custom/` or `skills/<company>/`. A newly vendored source arrives without being named here: Step 2 derives the layers from the clone.
- **Hooks:** `hooks/*` except `hooks/custom/` (pipeline executor, markitdown converter, claude-identity wrappers)
- **MCPs:** `mcps/*` except `mcps/custom/` (vendored MCP servers — code + README). **`mcps/_index.md` is DUAL-OWNED — MERGE, never byte-replace** (Step 2.7): canonical owns the registry and the guidance, but `CLAUDE.md` § MCP Policy instructs sessions to record bundling candidates in its `## Bundling candidates` section, so that section is the operator's. It is the same shape as `.gitignore` and `marketplace.json`, and the same shape as the `mcps/custom/_index.md` loss below — one directory up, where the AHEAD branch is the only thing that has been protecting it, and only for as long as canonical leaves the file alone. **`mcps/custom/_index.md` included in that exception** — canonical ships it as a seed, but an operator's copy carries their own registry rows, so syncing it overwrites their content. Enforced by the `:(exclude)*/custom/**` pathspec in Step 2, not by remembering.
- **Agents:** `agents/aios/` (bundled 7-bundle structure: `aios/sales/`, `aios/strategy/`, `aios/finance-legal/`, `aios/engineering/`, `aios/communication/`, `aios/personal/`, `aios/commerce/`) and `agents/_index.md`. Never overwrite `agents/custom/` or `agents/<company>/`.
- **Plugins:** `plugins/aios/**` (full plugin folder replace, INCLUDING `plugins/aios/commands/*` — these are framework commands, not operator content) except `plugins/aios/commands/custom/`
- **Other bundled plugins** at top level except `plugins/custom/`, `plugins/aios/`, and `plugins/<company>/`
- **Marketplace manifest:** `.claude-plugin/marketplace.json` — **MERGE, never byte-replace.** This file is dual-owned: the framework owns the bundled plugin entries (e.g. `aios`), but CLAUDE.md instructs operators to register their own `plugins/custom/<name>/` (and `/aios:company` registers `plugins/<company>/`) entries in the SAME file. Merge rule: parse both versions as JSON → take upstream's top-level fields + upstream's entries for bundled plugins → preserve every local entry whose `source` points into `./plugins/custom/` or a company namespace → write the union. A byte-replace here silently deregisters every operator/company plugin on every sync (caught 2026-06-05 registering the first `plugins/custom/` command).
- **`.gitignore`** — **MERGE, never overwrite** (dual-owned, exactly like `marketplace.json`). The framework owns the rules **above** the `# ═══ AIOS-OPERATOR-IGNORES … ═══` marker line; the operator owns **everything below it** (private-data / machine-local patterns). Merge rule: take upstream's `.gitignore` (framework rules + the marker) and **append the operator's lines from below the marker in the LOCAL file**. A plain overwrite silently drops the operator's private-data ignores (e.g. a `vault/03 - export/reports/.private/` rule → financial data becomes committable — the class caught 2026-07-21). Truly-never-share ignores (a secret, an OAuth cache) belong in `.git/info/exclude`, which updates never touch.
- **Obsidian config baseline:** `vault/.obsidian/*.json` except `workspace.json`, plus `vault/.obsidian/snippets/*`

### Tier 2: Operator content (never touched — denylist)

See the callout at the top. Hard denylist — this command refuses to write to any path under it.

### Tier 0: Repo infrastructure (canonical-only — never reaches a vault)

`tests/` and `.github/` exist in the canonical repo but are **never synced to an operator vault**. They serve **CI and contributors**, not operators: `tests/aios-commit.test.sh` is the regression suite for the commit primitives (run by `validate.yml` on ubuntu *and* under bash 3.2 on macOS), and `.github/` is the workflow definitions themselves. An operator's vault has no CI, so shipping them would add noise they can neither run nor maintain.

**Today they are excluded by *omission* from the Tier-1 allowlist — this entry makes that deliberate rather than incidental.** The distinction matters because of a real precedent: the Tier-1 **root-docs** rule started as a hardcoded list, silently missed `AGENTS.md` / `EXTENSION-MAP.md` / `LICENSE-AUDIT.md`, and was correctly generalized to *"every other `*.md` at the repo root."* Applying that same instinct one level up — *"why is the layer list hardcoded? diff all top-level dirs"* — would sweep `tests/` and `.github/` into every vault on the next update. So:

> **If Step 2's path list or Step 6.5's reconcile is ever made generic over directories, `tests/` and `.github/` MUST be denylisted explicitly.** The exclusion is currently invisible to anyone reading the allowlist; this is the note that makes it visible.

> **A FORKED vault is the case this tier's justification does not cover — reported by an operator, 2026-08-13.** Tier 0 is defended with *"an operator's vault has no CI"*, which is true for a clean clone and **false for a fork** — and forking is a normal install path. A fork carries `.github/` and `tests/` from the moment it is created, but because `.github/` is Tier 0 it then **never updates again**: the fork's *frozen* workflow goes on judging the *new* content `/aios:update` legitimately delivers. Canonical had already widened an allowlist that no vault could ever receive, so the operator got red mail for healthy files — and pulling the new workflow by hand only moves the error, since it invokes suites written against canonical's tree. **Fix shipped in `validate.yml`, not here:** the canonical-contract jobs carry `if: github.event.repository.fork != true && github.event.repository.private != true`, so they *skip* rather than fail in a fork **or a private repo** — SETUP's clone-and-push path makes a private vault that is not a fork, and it hit the same red mail (#198), while the two operator-relevant guards (credentials scan, note frontmatter) keep running. A contributor PR is unaffected — `pull_request` events evaluate `github.event.repository` against the **base** repo. Same role-aware shape as `company-template`'s `personal_leak` job.

Adding a new canonical-only folder (benchmarks, fixtures, a docs-site build) → name it here in the same PR, so the category stays complete rather than becoming folklore. Conversely, anything that *should* reach operators belongs in Tier 1 — Tier 0 is not a parking spot for undecided content.

### Tier 3: Advisory only (template evolution flags)

When a template under `templates/aios/*-template.md` gains a new section, advise the operator that their corresponding filled-in file (`vault/00 - notes/context/declared/{file}.md`) is missing that section. No file is touched. Same for `USER.md` template gaining sections vs operator's USER.md.

## Backup-on-divergence (three-way compare — stale is NOT a personalization)

Before overwriting any Tier 1 file, do a **three-way compare** to distinguish operator personalizations from merely-stale files. The naive "local differs from upstream HEAD → backup" rule over-backs-up: an operator whose vault is N days behind has local files that differ from current upstream simply because they haven't synced yet, not because they personalized anything. Backing those up floods `vault/04 - backups/` with non-personalizations and noises the "your edits were preserved" report.

The right comparison: **local vs operator's last-synced BASELINE** (the version they had after their last successful `/aios:update`).

```bash
# For each changed Tier 1 file, get THREE content identities:
#   (a) baseline — what upstream looked like at stored_hash (operator's last sync)
#   (b) local    — what's in operator's vault now
#   (c) upstream — what's at upstream HEAD (target of this update)
#
# Compare by STREAMING HASH — never `diff` on a process substitution. Two reasons,
# and the second silently corrupted this command's own verdicts before it was found:
#
#   1. `diff` needs a seekable regular file, so given a /dev/fd pipe it spools the
#      input to its OWN temp file — which a sandboxed Bash tool denies outright
#      ("Operation not permitted"). `tr` and `shasum` stream, so they never do.
#   2. `diff` exits 0=same, 1=differ, 2=TROUBLE. Read as a boolean, TROUBLE becomes
#      "differ" — so a comparison that never completed is indistinguishable from a
#      real difference, and this command then backs up (or re-invokes itself) on the
#      strength of a measurement it never actually took.
#
# Do NOT "simplify" these back to `diff <(…) <(…)`.

CLONE="$HOME/aios/.aios-run/update-check"

# `LC_ALL=C` on every `tr`: in a UTF-8 locale macOS's tr stops at the first byte that is not valid
# UTF-8 and prints NOTHING, so every such binary (a PNG, a PDF) hashed as the empty stream and any
# two of them compared "identical" — an update to one never landed. C makes tr byte-exact.
# CRLF-normalized content hash of a working-tree file. Non-zero return = NOT MEASURED
# (unreadable, or `shasum` missing). A pipeline's status is its LAST command's — `cut`
# exits 0 whether or not `shasum` ran — so the tool is probed first and an empty hash is
# refused: an empty LOCAL equal to an empty BASE once read as "identical → overwrite,
# no backup" on a machine without `shasum` (a Perl script, absent on minimal images).
# sha256 from whichever tool exists: `shasum` (macOS, most Linux) or `sha256sum` (coreutils —
# Git Bash, minimal Linux images). Without either, nothing is measured and the helpers refuse.
_sha(){ if command -v shasum >/dev/null 2>&1; then shasum -a 256; elif command -v sha256sum >/dev/null 2>&1; then sha256sum; else return 1; fi; }
_have_sha(){ command -v shasum >/dev/null 2>&1 || command -v sha256sum >/dev/null 2>&1; }
h_file(){ [ -f "$1" ] || return 1; _have_sha || return 1
          local h; h=$(LC_ALL=C tr -d '\r' < "$1" | _sha | cut -d' ' -f1) && [ -n "$h" ] || return 1; printf '%s\n' "$h"; }

# CRLF-normalized content hash of a git object (the baseline). Probe existence
# FIRST: a failed `git show` prints nothing, and sha256("") is a real hash
# (e3b0c442…) that would compare EQUAL to a genuinely-empty file.
h_git(){ git -C "$CLONE" cat-file -e "$1" 2>/dev/null || return 1
         _have_sha || return 1
         local h; h=$(git -C "$CLONE" show "$1" 2>/dev/null | LC_ALL=C tr -d '\r' | _sha | cut -d' ' -f1) && [ -n "$h" ] || return 1; printf '%s\n' "$h"; }

BASE=$(h_git "{stored_hash}:{path}") || BASE=""   # "" = baseline unreachable
LOCAL=$(h_file "$HOME/aios/{path}") || LOCAL=""
UP=$(h_file "$CLONE/{path}") || UP=""            # canonical HEAD — needed for the AHEAD test below
# "" in ANY of the three = the compare did not run. Take the "baseline unreachable" row
# below (back up, then apply) — never read an unmeasured pair as a verdict.
```

> **CRLF note (Windows).** On Windows, Git's `core.autocrlf` converts LF→CRLF on checkout, so vault files have `\r\n` line endings while `git show {hash}:{path}` (and the temp clone's working tree) may not — an unnormalized compare then reports "differ" for byte-identical content, flooding `vault/04 - backups/` with false personalizations on every sync. **Every content comparison in this command strips `\r` before hashing** (`LC_ALL=C tr -d '\r'`, as in `h_file`/`h_git` above). This applies to the self-update guard (Step 2.5) and the duplicate-cleanup content-compares (§ Duplicate cleanup) too — normalize line endings, then compare.

**Three outcomes:**

| Local vs baseline | Meaning | Action |
|---|---|---|
| **Identical** | Operator never touched this file — they just had an older synced version | **Overwrite silently. No backup.** The "diff vs upstream HEAD" is just stale, not personalization. |
| **Different, and `UP == BASE`** — canonical did **not** touch this file | The local copy is **AHEAD**, not stale: the operator improved it and canonical has not caught up | **KEEP LOCAL. Do not overwrite.** Report it as *"kept your newer version — canonical has not changed this file since your last sync"*. No backup is needed because nothing is being replaced. |
| **Different, and `UP != BASE`** — both sides moved | Genuine divergence: operator edited AND canonical changed the same file | **Backup-on-divergence:** copy local to `vault/04 - backups/aios-update-{date}/{flattened-path}` BEFORE overwrite. Tell operator what was preserved. |
| **No local copy** — canonical added this file, or the operator deleted it | Nothing of the operator's is being replaced | **Add it. No backup, and never report it as backed up** — there was nothing to back up. |
| **Baseline unreachable, or any of the three hashes empty** (cross-repo case, `stored_hash` is `initial`, the object is missing, or neither `shasum` nor `sha256sum` is installed) | Can't establish a baseline — the compare is **inconclusive**, which is NOT the same as a detected difference | **Conservative fallback, and the file still applies:** back up, then overwrite. Report it as *"baseline unreachable — backed up conservatively"*, never as a personalization. Telling the operator an edit was found when none was measured is the failure this wording exists to prevent. |

**Exempt from backup entirely — `CHANGELOG.md`.** It is append-only **canonical history, mandated byte-identical across every repo** (no operator ever personalizes it — there is nothing in it that is theirs to keep). A local diff on `CHANGELOG.md` is therefore *always* stale-not-personalized, even when the three-way compare reports "Different" (e.g. a WIP entry an operator's earlier session left mid-edit). So `CHANGELOG.md` is **always a clean overwrite, never backed up** — skip the three-way compare for it and never write it to `vault/04 - backups/`. (Backing it up just produces noise files that duplicate canonical history.)

Files with NO upstream change → not even considered (`git diff` didn't list them).

Files where local == baseline (clean overwrites) → never appear in the report's "Backed up" section. Only true personalizations land there.

This makes the "Backed up (your customizations preserved)" report **meaningful** — every entry represents an actual operator edit worth their review.

## Post-replace auto-execution (scripts must RUN, not just copy)

After Tier 1 replace lands, execute any updated script that **produces operator-environment state**, so the update is COMPLETE, not just file-deep — **subject to the execution-disclosure protocol in `CHANGELOG.md`'s header, which is the single home for how a session obtains consent before running downloaded code.** This step decides *what* runs; that protocol decides *whether it runs without asking*. Do not restate its rules here — two surfaces disagreeing about consent is resolved by whichever a session read last. The principle:

| Class | What it is | Action when updated |
|---|---|---|
| **Installer / state-producer** | Idempotent scripts that write to `~/.zshrc`, `~/.claude/`, `~/Library/LaunchAgents/`, etc. — running them is the whole point | **Auto-run** |
| **Plugin sync target** | Markdown command files that need to land in `~/.claude/plugins/{marketplaces,cache}/...` to be active | **Auto-sync** (cp to both locations) |
| **Dep-installer** | Scripts that install system packages or write to shared paths (e.g. `mcps/setup.sh` installs venvs + Node deps) | **Flag as manual step** — operator decides which MCPs need refresh; running blindly is expensive |
| **Runs by itself** | Every script the operator's **live** settings run (each hook and the status line, in `~/.claude/settings.json` and the vault's `.claude/settings*.json`), the vault's git hooks (`core.hooksPath`), the MCP servers registered by a path in the vault, the AIOS's own installed scheduled jobs (the quota watcher's launchd agent, systemd user unit or Windows task), this spec and the classifier itself, plus the files those load, a sibling script started by a path built in code included. Listed at run time by `hooks/install/self-running.py`, never by a hand-kept list: a hook wired next month is covered the day it is wired | **Shown and asked, as one unit, before anything is applied** (Step 2.4, decided by the installed classifier). Its next caller is Claude Code itself, on the next message, so applying it silently would be running code nobody was shown. Nobody present: **held** at its current version |
| **Library code** | Scripts invoked by other commands and NOT in the class above (e.g. `hooks/pipeline/pipeline-executor.py` — called by `/today` and `/close-day`) | **No action needed** — the next caller picks up the new code automatically |

Concrete rules for what's currently in the framework (the operator-environment-state class):

- **Platform guard — auto-run ONLY the installer matching the operator's OS, never the other platform's.** Detect once: `case "$OSTYPE" in msys*|cygwin*|win*) IS_WIN=1 ;; *) IS_WIN=0 ;; esac` (or `uname -s`: `Darwin`/`Linux` = non-Windows). On macOS/Linux run only the `.sh`; on Windows run only the `.ps1`. This prevents a Mac/Linux session from attempting the `.ps1` (a stray `powershell: command not found` in the report, or a pointless write into an unused `pwsh` profile) — and a Windows session from attempting the `.sh`. The file still gets *copied* on every OS (Tier-1); only its *execution* is platform-gated.
- **`hooks/claude-identity/install-wrappers.sh` updated** → **macOS / Linux only** (`IS_WIN=0`; skip on Windows) → `bash $HOME/aios/hooks/claude-identity/install-wrappers.sh`. **Disclose before running it** — this writes to `~/.zshrc`, so it goes through the execution-disclosure protocol in `CHANGELOG.md`'s header (name the file, name the paths, new-vs-modified, show the diff; a modified installer the operator has run before may default to yes unless the change expands its blast radius). Idempotent (timestamped backup → strip prior banner → append fresh). Report: *"Wrappers re-installed. Open a new terminal to pick up changes."*
- **`hooks/claude-identity/install-wrappers.ps1` updated** → **Windows only** (`IS_WIN=1`; skip on macOS / Linux) → run with whichever PowerShell exists. `pwsh` (PowerShell 7) is **not** installed by default on Windows — a stock Win11 ships only Windows PowerShell 5.1 (`powershell`), which runs the `.ps1` fine. Try `pwsh`, fall back to `powershell`:
  ```bash
  if command -v pwsh >/dev/null 2>&1; then
    pwsh -File "$HOME/aios/hooks/claude-identity/install-wrappers.ps1"
  else
    powershell -File "$HOME/aios/hooks/claude-identity/install-wrappers.ps1"
  fi
  ```
  Same idempotency. (Hard-coding `pwsh` fails the install on a stock machine — surfaced by a Windows operator 2026-05-27.)
- **Any `hooks/claude-identity/install-*.sh` / `install-*.ps1` updated** (current + future installers in that path) → auto-run by the same rule, under the same platform guard (`.sh` on non-Windows, `.ps1` on Windows).
- **`hooks/install/install-settings.py` updated** → run it **without** `--apply` first (`python3 ~/aios/hooks/install/install-settings.py`; on Windows the interpreter SETUP §10's probe picks) and read the operator what it prints: `+ add` lines are hooks this release wires, `~ guard` lines wrap an existing AIOS hook so a missing hook file is skipped instead of blocking every prompt, `~ update B` replaces the two-program status line AIOS used to write with the one-program form (a status line the operator wrote is never touched), and `!` lines are left to Step 6.85, which relays them on every run. If it lists any `+` or `~` change, run it again with `--apply` under the execution-disclosure protocol (it writes only the settings file its first line names and a backup beside it, never anything else: `~/.claude/settings.json`, or, when `USER.md` § Settings says AIOS runs in its folder only, the AIOS folder's `.claude/settings.json`, and then it also removes the AIOS hooks from the global file, backed up first); if it says *Nothing to change*, say nothing. This is how installs made before a hook change get migrated without a hand edit.
- **`hooks/install/install-git-hooks.sh` / `.ps1` updated, OR any `hooks/git/*` changed** → run the git-hooks installer, platform-guarded exactly like the wrapper installer (`bash $HOME/aios/hooks/install/install-git-hooks.sh` on macOS/Linux; on Windows `pwsh -File $HOME/aios/hooks/install/install-git-hooks.ps1`, falling back to `powershell -File …`). Idempotent. Report anything it says it normalized.

  **Note the gate includes the hooks themselves, not only the installer** — a hook that is merely *copied* by Step 3 is not installed. It is a state-producer twice over: it sets `core.hooksPath` (per-machine, never version-controlled), and it **normalizes the hook scripts' line endings and exec bits**, which is the only surface that reaches an operator for that. `.gitattributes` carries the `text eol=lf` rule and cannot do the job: it is Tier-0, so it never syncs to a vault, and a fork's copy freezes at fork time. On Windows the difference is not cosmetic — `core.autocrlf=true` rewrites the hooks to CRLF on checkout, the shebang then fails to resolve (`env: bash\r`, exit 127), and git reads that as a refusal, so the operator cannot commit or push at all.

  This rule is also the answer to a question worth asking of every entry in this list: **the installer's own header said `/aios:update` auto-runs it, and this list did not name it.** A session could still get there by reading the class table above — one did, on 2026-09-07 — but "a careful reader can derive it" is how a step becomes optional in practice. If a script claims here that it is auto-run, it belongs in *this* list, not only in its own comments.
- **A bundled skill changed — any `skills/<source>/**/SKILL.md` added/changed in the diff for a source other than `custom/` (or a company folder), OR `skills/setup.sh` itself updated** → run the skills registrar (an Installer/state-producer: it symlinks skills into `~/.claude/skills`, or into the AIOS folder's `.claude/skills` when `USER.md` says AIOS runs in its folder only; a newly-pulled bundled skill is NOT loadable until registered). Platform-guarded like the wrapper installer — `bash $HOME/aios/skills/setup.sh` on macOS/Linux; on Windows try `pwsh -File $HOME/aios/skills/setup.ps1` then fall back to `powershell -File …`. Idempotent (skips names already linked; the scan is venture-aware — `skills/*/*/SKILL.md` minus the `superpowers` source-peer, which a marketplace provides). **Gate:** run ONLY when the diff touched a bundled `SKILL.md` or `skills/setup.sh` — not on every sync. Report: *"Registered {N} new skill(s) into `~/.claude/skills`. They load at session start, so **start a new Claude session** (`/exit` then `claude` again, or *Close the Session* and a new tab in the AIOS App). **Only the session** — the app, the terminal window and the editor can all stay open, and sessions already running keep working (they just won't see the new skills)."* (Mirrors `/aios:company` Step 5.5, which does this for venture skills on sync.)
- **Any `plugins/aios/commands/*.md` updated** → sync to the plugin pipeline. **The marketplace copy applies ONLY to a GitHub-source install** — the **primary AIOS mode is a directory-source marketplace** (the local vault registered as `Directory → ~/aios`, which is what lets it carry ventures + `custom/` that a GitHub-source clone would miss). On a directory-source install the marketplace *reads `~/aios` in place*, the `marketplaces/the-aios/…` path **does not exist**, and the copy must skip silently. The cache is runtime-authoritative either way. **Guard both copies with `[ -d ]`** so directory-source no-ops cleanly:
  ```bash
  # GitHub-source only — directory-source has no marketplace dir (reads ~/aios in place). Guard → no-op on directory-source.
  mp="$HOME/.claude/plugins/marketplaces/the-aios/plugins/aios/commands"; [ -d "$mp" ] && cp "$HOME"/aios/plugins/aios/commands/*.md "$mp/"
  # cache path is VERSION-AGNOSTIC — glob the installed version dir (never hard-pin a version; the plugin bumps but this string outlives the bump). Guard handles the no-match case.
  # find, not a glob: zsh aborts the whole block on an unmatched glob (no cache yet), bash does not.
  find "$HOME/.claude/plugins/cache/the-aios/aios" -mindepth 2 -maxdepth 2 -type d -name commands 2>/dev/null | while IFS= read -r d; do cp "$HOME"/aios/plugins/aios/commands/*.md "$d/"; done
  ```

  **Then check cache/manifest version parity — and understand that the sync above is what CAUSES the drift.** The loop copies `commands/*.md` and nothing else, so `.claude-plugin/plugin.json` inside the cache is **never** updated. The cache **directory is named for the version in that manifest**, so a manifest that never advances means a directory name that never advances: every version bump reproduces the mismatch, and it does not heal on its own. Measured 2026-08-13 on a live install — 25 of 26 cache files identical to their vault source, the 26th being that manifest, cache reading `0.4.0` while the vault read `0.5.0`. This was first reported as a harmless artifact of a missed re-resolve; it is the opposite — a recurring consequence of an incomplete sync.

  ```bash
  # Resolve a python that RUNS — `command -v python3` is not that check on Windows,
  # where a Microsoft Store App Execution Alias sits on PATH at exactly that name,
  # satisfies every existence probe, exits 49 and produces nothing. With the
  # `2>/dev/null` below that failure is completely silent, so MANIFEST comes back
  # EMPTY and the parity test then compares every cached version against "" —
  # reporting a mismatch on every Windows sync that touches a command file.
  # Measured on Git Bash 2026-09-16. Assert the behaviour, never the name (#141).
  PY=""; for _cand in python3 python "py -3"; do
    if $_cand -c 'import json' >/dev/null 2>&1; then PY="$_cand"; break; fi
  done
  MANIFEST=""
  [ -n "$PY" ] && MANIFEST=$($PY -c "import json;print(json.load(open('$HOME/aios/plugins/aios/.claude-plugin/plugin.json'))['version'])" 2>/dev/null | tr -d '\r')
  CACHED=$(find "$HOME/.claude/plugins/cache/the-aios/aios" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | while IFS= read -r d; do basename "$d"; done | tr '\n' ' ')
  # Report + prescribe the re-resolve. Do NOT copy the manifest and do NOT delete a directory.
  ```

  If `$CACHED` does not include `$MANIFEST`, **run the re-resolve yourself** — it is a state-producer like the wrapper installer, idempotent, and it touches only Claude Code's own plugin cache and registry, so the version the operator sees follows the release instead of staying one behind until they act on a prescription:

  ```bash
  if command -v claude >/dev/null 2>&1; then
    claude plugin update aios@the-aios 2>&1 | tail -3
  else
    echo "claude CLI not on PATH — the operator runs: claude plugin update aios@the-aios"
  fi
  ```

  Report its last line in one sentence, then re-list `$CACHED`. Two answers are both success: a GitHub-source install mints the `{manifest}` directory, and a **directory-source** install answers *"read from its folder … nothing to update"* because it reads `~/aios` in place, so its label refreshes at the next session start. Either way the commands were already current (the sync is version-agnostic). Only if the command is missing or fails, fall back to the old prescription: *"plugin cache is at {cached} while the manifest declares {manifest} — `claude plugin update aios@the-aios` realigns it."* (Verified 2026-10-11: the command runs from inside a session, exit 0, on a directory-source install.)

  > **Two things NOT to do here, both tempting and both worse than the drift.**
  > - **Do not copy `plugin.json` into the cache.** It looks like the obvious completion of the sync, but the directory is *named* for the version, so writing a `0.5.0` manifest into a directory called `0.4.0` makes the cache **internally inconsistent** — a state no re-resolve produces and none of the tooling expects. Stale-but-coherent beats fresh-but-contradictory. Only `claude plugin update` can mint a correctly-named directory.
  > - **Do not prune the old directory.** The running client may hold references, and a wrong deletion costs the operator their working commands to save a few kilobytes.
  >
  > If `$CACHED` is empty, say nothing — a directory-source install may legitimately have no cache yet.
  > **If `$MANIFEST` is empty, say nothing either** — that is a measurement that did not complete, not a
  > mismatch, and this command's own rule is that a failed measurement is never read as a substantive
  > result. Reporting *"the manifest declares "* names no version and prescribes a re-resolve that
  > realigns nothing.
  >
  > **And if `$MANIFEST` is already among `$CACHED` while an OLDER directory also sits there, the re-resolve is a no-op — say so plainly and stop.** Measured 2026-08-27: manifest `0.5.0`, cache holding both `0.4.0` and `0.5.0`, all 25 command files identical in *both*, and `claude plugin update aios@the-aios` answering *"already at the latest version (0.5.0)"*. Nothing was realigned because nothing was misaligned; the old directory is simply residue from a prior version, and `grep -rl` across the plugin tree found **no file referencing it** outside its own path. So the correct report is *"your commands are current, and the extra directory is inert"* — **not** a prescription the operator will run and watch do nothing. The pruning ban above still holds and holds hardest here: a directory this provably unreferenced is worth kilobytes, while a wrong deletion costs the operator their working commands. The prescription belongs to the case it was written for — `$CACHED` naming **only** versions other than `$MANIFEST` — and this paragraph exists because following it in the other case makes the command look broken to the person running it.
- **`mcps/setup.sh` or any other dep-installer updated** → surface in the report as a recommended manual step, with the exact command. Don't auto-run.

If a future framework update adds a new state-producing installer under `hooks/`, the principle extends naturally — add it to the rule above and it gets auto-run. Library scripts (`*.py` invoked indirectly) are picked up by their callers; no auto-execution needed.

## Duplicate cleanup (OPT-IN via `--cleanup` — see Step 5)

> **This runs only when the operator passes `--cleanup`, and even then it reports-then-confirms before removing anything (Step 5).** It is NOT part of the default sync. It was after-migration scaffolding; the structure is now stable. Kept available for the rare case, documented below.

Migration history left operators with duplicates: a skill (or agent) lives BOTH in the canonical bundled location AND in `custom/` (or at the layer's root). When `--cleanup` is passed, scan + (on confirm) clean:

For each layer in `agents`, `skills`, `plugins`, `mcps`, `templates`, `hooks`:

1. Build the set of bundled file basenames — every `.md` under `{layer}/aios/`, the vendored source-peers (`{layer}/anthropic/`, `{layer}/superpowers/`, `{layer}/cloudflare/`), and (for plugins/) `{layer}/aios/commands/`. **Exclude `_index.md` from this set** — every folder gets its OWN `_index.md` as navigation metadata, they are NEVER duplicates of each other (`agents/aios/_index.md` is the bundled index; `agents/custom/_index.md` is the operator's index for their custom agents — both intentional, neither is a copy).
2. Scan `{layer}/custom/*` for any file whose basename appears in the bundled set AND is not `_index.md`. **For each match: apply the stale-vs-personalized test, then remove.**
   - **Content-compare** the local file (`{layer}/custom/{name}.md`) against the CURRENT bundled file (`{layer}/{bundled-subfolder}/{name}.md`). **Normalize line endings first** (`LC_ALL=C tr -d '\r'` both sides — see CRLF note in § Backup-on-divergence) so Windows CRLF checkouts don't read as differences.
   - **If byte-identical to current bundled** (after CRLF-normalization — true duplicate, no operator value): remove silently, no backup needed.
   - **If different from current bundled → check if it's a stale-bundled version** (not a personalization): scan recent upstream history for any past version of the bundled file matching this content. Use `git -C "$HOME/aios/.aios-run/update-check" log --all -p -- {bundled-path}` and compare against the past few revisions of the file. If a match is found in upstream history → the file is just a stale bundled copy (migration leftover) → remove silently, no backup.
   - **Else** (different from current AND no match in upstream history): treat as real personalization → backup-on-divergence: copy operator's version to `vault/04 - backups/aios-update-{YYYY-MM-DD}/duplicates/{layer}-custom-{name}.md` FIRST, then remove.
   - Log either way: *"Removed `agents/custom/lawyer.md` — duplicate of bundled `agents/aios/finance-legal/lawyer.md`. [Backed up to vault/04 - backups/aios-update-2026-05-25/duplicates/agents-custom-lawyer.md — your version didn't match current or any past bundled; restore manually if you had intentional edits.]"* (bracketed clause only when backed up).
3. Scan `{layer}/*.md` at the top level (outside any subfolder). Skip `_index.md` (layer-root index is intentional, not an orphan). If a remaining top-level file's basename matches a bundled file → **same stale-vs-personalized test as step 2.** If byte-identical or matches a past bundled version → silent remove. Else → backup to `vault/04 - backups/aios-update-{YYYY-MM-DD}/duplicates/{layer}-root-{name}.md` then remove. Log: *"Removed `templates/project-template.md` — duplicate of bundled `templates/aios/project-template.md`."*
3b. **Folder-based layers (skills/) need directory-level dedup, not just file-level.** A skill is a `{name}/` directory containing `SKILL.md` — so basename-matching on `.md` files (steps 1-3) can't catch a stray skill folder (every skill's file is `SKILL.md`; the identity is the FOLDER name). For `skills/` specifically: build the set of bundled skill-folder names (`basename` of each dir under `skills/aios/`, `skills/anthropic/`, `skills/superpowers/`). Then scan **both** `skills/*/` at root (pre-bundle layout) **and** `skills/custom/*/` for any folder whose name matches a bundled skill-folder name. For each match, **compare the whole folder, never only its `SKILL.md`** — `diff -rq "$stray" "$bundled"` (CRLF-normalized, like every compare in this command): remove silently only when *every* file matches the current bundled folder (or a past bundled revision, per the history check). If any file differs, or the stray folder holds files the bundled one lacks — scripts, references, assets an operator added beside an unchanged `SKILL.md` — **back up the whole folder** first — to `vault/04 - backups/aios-update-{YYYY-MM-DD}/duplicates/skills-root-{name}/` for a stray at `skills/{name}/` and `…/duplicates/skills-custom-{name}/` for one at `skills/custom/{name}/` (the same root/custom split steps 2–3 use, so two strays with one name never share a destination) — then remove. A skill *is* its folder; comparing one file and deleting the folder threw away everything that file did not describe. Never touch `skills/aios/`, `skills/anthropic/`, `skills/superpowers/`, `skills/custom/`-unique folders, or any `_index.md`. (This is the gap that left 60+ pre-bundle skill folders sitting at `skills/` root after migration — they were folders, so the file-basename passes skipped them.)
4. Skip files/folders genuinely unique to `custom/` — those are operator extensions and stay. **All `_index.md` files at any level are also preserved** — navigation metadata is per-folder, never a duplicate.
5. **Remove now-empty folders.** After steps 2-3b delete duplicate files/folders, a parent dir may be left empty (e.g. a `skills/{name}/` folder whose only content was a removed `SKILL.md`, or a `custom/` subfolder emptied of dups). Walk each touched layer and `rmdir` any directory that is now empty OR contains only an `_index.md` that references nothing. Do NOT remove `{layer}/custom/` itself even when empty — it's the operator's namespace and must persist for future extensions. Log: *"Removed empty folder `skills/old-skill/` (left after duplicate cleanup)."* (This is the gap where prior cleanups removed the `.md` files but left hollow folders behind.)

Skip layers without a `custom/` subfolder (no opportunity for duplicates there). **Bundled content for every layer lives under `{layer}/aios/` (+ source-peer bundles `anthropic/`, `superpowers/`, `cloudflare/` for skills); the layer root and `custom/` should contain only `_index.md` + genuine operator extensions after cleanup.**

Aggregate the cleanup report: *"Cleaned N duplicates across {layer1, layer2, ...}: M removed silently (matched current OR past bundled version — stale migration leftovers), K backed up to `vault/04 - backups/aios-update-{date}/duplicates/` (didn't match any bundled version past or present — likely real personalizations, review)."*

## Tracker file

```
repo={framework upstream URL}
hash={last APPLIED commit hash}
synced={date this vault was last VERIFIED against canonical}
ref={optional: a branch other than the default this vault is testing}
follow={optional: main (the default until the first signed release) or signed; see Step 1, "Which commit this run applies"}
```

**`ref=` is written only by someone testing a branch** (a maintainer dogfooding a release, a contributor trying one); a normal install never has it. While its branch exists on the remote, the freshness checks say `TESTING <branch>` instead of offering an update over the test. **Every run of this command deletes any `ref=` line** (Step 1's already-current path and Step 7 alike), because syncing the default branch is leaving the test.

**The two fields answer different questions and advance on different conditions.** `hash=` is *what you have* — it moves only on a run that fully applied, because an over-advanced hash orphans content (§ Step 7). `synced=` is *when we last checked* — it moves on **any** run that verified the vault against canonical and found it clean, including a run that applied nothing.

**Stamping `synced=` on a clean no-op is the whole point, not bookkeeping.** A successful check is real information: it says *this vault matched canonical today*. Advancing the date only when canonical happens to ship makes `synced=` a **last-applied** date while every reader — the operator, a surface, any status UI — reads it as **last-checked**. On every day upstream ships nothing, the date goes one day staler with no action available to clear it, and nothing about that is visible as a defect. *(Measured 2026-09-15: a clean run reported "current", exited before the tracker write, and left the date reading the previous day.)*

If the file doesn't exist, create it with `repo=https://github.com/The-AIOS/aios.git` and ask the operator once to confirm. Set `hash=initial` (forces full comparison on first run).

### The machine record: what THIS computer has run (#587)

`.aios-update` travels with the vault, but part of what an update does belongs to one computer: Claude Code's settings (`install-settings.py`), the shell wrappers (`install-wrappers.sh` / `.ps1`), the git hooks, the registered skills and the plugin cache. When two computers share a vault, the one that runs the update commits `hash=`. The other pulls it and reads *current*. Its own settings, wrappers, connectors and plugin cache stay on the previous release, and nothing says so. So each computer keeps its own record:

```
~/aios/.aios-run/update-machine
hash={the commit whose machine steps last ran on this computer}
at={date}
```

`.aios-run/` is gitignored, so the record never leaves the computer, and a sandboxed session can write it. **Only this command writes it** (Step 7), and SETUP writes it once at install. Step 2.1 reads it: the machine steps that are due are those whose files changed between the record and HEAD. **No record, or a hash the clone cannot resolve, means this computer has no baseline: every machine step runs once.** That is the case of a second computer on the first update that carries this record, and of any computer whose record was deleted. `freshness-probe.sh` reports `BEHIND (… machine=…)` when the record lags the vault's `hash=`, so `/today` on that computer starts the update even though the vault reads current.

## Steps

### 0.5. When the defenses are Raised (#346): lowered for the update, back after, never unattended

Raised protects exactly the folders an update replaces (`hooks/`, `mcps/`, `plugins/`, `.claude/`), and keeps a sandboxed command off GitHub. So under Raised an update runs only with someone present, lowered to Standard for its own steps, and back to Raised however it ends.

```bash
python3 ~/aios/hooks/install/defenses.py --check --json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["level"])' 2>/dev/null || echo standard
```

- **`standard` or `custom`:** go on to Step 1 as usual.
- **`lowered`:** an update lowered the level. Run `python3 ~/aios/hooks/install/defenses.py --recover`.
  - **It prints "still running", and someone is present:** the update is continuing in this new session (see below). Run `python3 ~/aios/hooks/install/defenses.py --update-adopt` and go on to Step 1 without asking again.
  - **It prints "Back to Raised":** the update's session is gone, so it didn't finish. Say so, and treat the run as `raised`.
- **`raised`, nobody present** (the same test as Step 6.9): **hold the whole update.** Apply nothing, change nothing, and leave `hash=` where it is. Report: *"An update is waiting, and your defenses are Raised, so it waits for you: security fixes too. Run `/aios:update` with you here."* Then stop.
- **`raised`, someone present:** show what lowering loosens. This command only prints:

  ```bash
  python3 ~/aios/hooks/install/defenses.py --update-lower
  ```

  **Lowering is the operator's own action, never this session's.** Under Raised the sandbox refuses a command that writes `~/.claude/settings.json`. Never try it, with a command or any other tool. Say:

  *"Your defenses are Raised, and they protect the files this update replaces. To update, lower them for this update yourself. These protections come off until it ends: {what comes off, in plain words, grouped, never the raw rules}. Type this in the prompt, with the `!` in front, or run it in your terminal:*

  `! python3 ~/aios/hooks/install/defenses.py --update-lower --yes`

  *Then start a new session and run `/aios:update` there. It continues without asking again, and Raised comes back when it ends. To leave things as they are, do nothing."*

  Then stop: nothing applied, `hash=` unchanged. **While lowered, run only this update's own steps.** No other task rides the window.

- **Back to Raised on every way out:** at the end of Step 7, and also when any step fails, is refused, or the person stops the update:

  ```bash
  python3 ~/aios/hooks/install/defenses.py --update-restore
  ```

  The new session started at Standard, so it runs outside the sandbox and can write the settings back.

  Say it in the report: *"Defenses back to Raised."* If the session dies before this line runs, the next session's `/today` re-raises from the ledger and says so (`--recover`).

### 0.7. Is the vault level with its own remote? (#677)

A vault used on two computers may already have this update, done and pushed on the other one. Ask its own remote before anything reads the tracker:

```bash
bash ~/aios/hooks/pipeline/vault-catch-up.sh
```

| It prints | Do |
|---|---|
| `current` or `none (…)` | Go on, and say nothing |
| `updated (N commits)` | Say *"Your vault was {N} saves behind your other computer, so I brought it up to date first."* Then open `~/aios/plugins/aios/commands/update.md` again and follow that copy from Step 1: the one you are reading may be the older one. The tracker often reads current now, and this computer only runs its own steps (Step 2.1) |
| `diverged (…)` | **Stop: apply nothing.** *"This computer and your other one both have new work, so I haven't updated anything. Say 'save my work' and I'll save it the usual way, which joins the two when they don't touch the same lines. Then we run the update."* |
| `local-changes (…)` | **Stop: apply nothing.** Name the files: *"These have changes here that aren't saved yet, and your other computer changed them too: {files}. Say 'save my work' and I'll do that first."* |
| `busy (…)` | Wait a minute and run it once more. The same answer → **stop:** *"Another session is still saving your vault, so I haven't updated anything. Say 'update' again in a few minutes."* |
| `git-lock (…)` | **Stop: apply nothing.** Waiting won't clear it. *"A save was cut off and left a lock behind, so I haven't updated anything. If nothing else is using your vault right now, say 'remove the lock' and then 'update'."* On their word, check that no `git` is running, then remove that one file |
| `access-denied (…)`, `blocked (…)`, `unreachable (…)`, or no such file | Go on, and put it in the report: *"I couldn't check whether your other computer already ran this update."* |

*"Save my work"* is `aios-commit` with the files that changed, never a rebase, a reset, a stash or a forced push. With nobody present, a stop is a stop: report it and end the run, with the defenses put back as Step 0.5 says.

### 1. Clone and check for changes

```bash
# On Windows Git Bash, ssh-agent typically isn't running, so a git@ URL hangs
# ~5-10s before failing on EVERY sync. Detect MSYS/Cygwin and rewrite git@ → HTTPS
# up front to skip the timeout (surfaced by a Windows operator 2026-05-27).
clone_url="{team_repo_url}"
case "$OSTYPE" in
  msys*|cygwin*) clone_url=$(echo "$clone_url" | sed -E 's#git@github\.com:#https://github.com/#') ;;
esac
# FULL single-branch clone (no --depth). The three-way backup baseline
# (`git show {stored_hash}:path`) and the changelog ancestor-scan
# (`merge-base --is-ancestor {entry_hash} {stored_hash}`) both require the
# operator's stored_hash + every entry_hash to be REACHABLE in the clone.
# Canonical runs ~10 commits/day, so a shallow --depth=50 ≈ 5 days — any
# operator syncing less than weekly would have an unreachable stored_hash,
# triggering a backup-flood (conservative fallback fires on every Tier-1
# file) + degraded changelog detection. A full clone is text-only, lands in
# /tmp, and is deleted at the end — the depth optimization traded correctness
# for a clone-time saving that doesn't matter for an occasional command.
# THE CLONE LIVES UNDER THE OPERATOR'S OWN ~/aios/.aios-run/ (gitignored), a folder only they can
# write, and every later step reads it from there. The path is fixed, so a session finds it again in
# any later tool call, sandboxed or not.
# ONE UPDATE AT A TIME. The clone path is fixed, so a second /aios:update — two
# `/today` runs, an operator beside a routine — would `rm -rf` the tree the first one is still
# comparing, and the first would then report "0 drift" over a directory that no longer exists.
# The lock is a directory: `mkdir` is atomic and its own mtime IS the start time, so there is
# no second step (writing a timestamp) during which a peer could read "no timestamp" as "stale".
# Not a pid: this command runs as many separate shell calls, so no pid survives between steps.
# A lock older than 30 minutes is almost certainly a crash's leftover (no sync takes that long).
# It is RECLAIMED, not left for a human: /today and /close-day fire this command unattended, and
# a crash that left the lock behind would otherwise fail every later update until someone
# noticed. The reclaim is an atomic `mv` to a name unique to this run, so when two runs both
# judge the lock stale exactly one rename succeeds and the other refuses — one owner, never two.
# The claim is mkdir PLUS a noclobber `owner` file: uutils mkdir 0.10 (Ubuntu 26.04) can report
# success to several racers at once, while `set -C` makes bash itself create the file O_EXCL.
CLONE="$HOME/aios/.aios-run/update-check"; LOCK="$CLONE.lock"
mkdir -p "$HOME/aios/.aios-run" || { echo "FATAL: cannot create $HOME/aios/.aios-run" >&2; exit 1; }
if ! { mkdir "$LOCK" 2>/dev/null && ( set -C; : > "$LOCK/owner" ) 2>/dev/null; }; then
  if [ -n "$(find "$LOCK" -maxdepth 0 -mmin +30 2>/dev/null)" ] \
     && mv "$LOCK" "$LOCK.stale.$$" 2>/dev/null; then
    rm -rf "${CLONE:?}" "${LOCK:?}.stale.$$"
    { mkdir "$LOCK" 2>/dev/null && ( set -C; : > "$LOCK/owner" ) 2>/dev/null; } || { echo "FATAL: reclaimed a stale $LOCK but another run took it first — rerun when it finishes; do NOT run Step 7's cleanup." >&2; exit 1; }
    echo "note: reclaimed a stale $LOCK (older than 30 min — a previous /aios:update most likely crashed)." >&2
  else
    echo "FATAL: another /aios:update holds $LOCK — its clone is not this run's to touch. Rerun when it finishes; do NOT run Step 7's cleanup, the clone and the lock are the other run's." >&2
    exit 1
  fi
fi
# Every step of the clone must succeed, and the clone must be canonical's, before anything reads it:
# a step that failed and went on would leave whatever was at $CLONE to be read as canonical.
( set -e
  rm -rf "${CLONE:?}"
  git clone --single-branch "$clone_url" "$CLONE" 2>&1
  # The URL as stored, not `remote get-url`: that expands url.*.insteadOf, so an operator who forces
  # SSH for https://github.com/ would read back git@github.com:… and fail this check on every run.
  origin=$(git -C "$CLONE" config --get remote.origin.url)
  [ "$origin" = "$clone_url" ] || { echo "FATAL: the clone's origin is $origin, not $clone_url" >&2; exit 1; }
) || { echo "FATAL: the clone into $CLONE did not complete; nothing was read from it. Fix the cause, then rerun. Run Step 7's cleanup (this run holds the lock)." >&2; exit 1; }
# A list left by an earlier run must never stand in for this run's (Step 2 writes a fresh one).
rm -f "$HOME/aios/.aios-run/update-files"
rm -f "$HOME/aios/.aios-run/update-machine-files"   # Step 2.1 writes a fresh one
```

**Which commit this run applies (#348).** `.aios-update` may carry `follow=main` or `follow=signed`. With `follow=main`, or no `follow=` line (the default until the first signed release ships), the run applies the default branch's HEAD, as before, and the report says *"following main (unsigned)"*. A `ref=` test branch is followed the same way. With `follow=signed`, run the **installed** verifier, never the clone's copy, because the clone is what is being checked:

```bash
CLONE="$HOME/aios/.aios-run/update-check"; S="{stored_hash}"
VR="$HOME/aios/hooks/install/verify-release.py"
if [ ! -f "$VR" ]; then
  echo "refused	the release verifier is not installed yet; update once with follow=main first"; RC=2
else
  R=$(python3 "$HOME/aios/hooks/install/verify-release.py" "$CLONE" "$S"); RC=$?
  R=$(printf '%s' "$R" | tr -d '\r'); printf '%s\n' "$R"   # on Windows an older verifier ends its line with CRLF
fi
case "$RC" in
  0) COMMIT=$(printf '%s' "$R" | cut -f3) ;;    # verified: exactly this release
  3) COMMIT="$S" ;;                             # current or none: nothing newer to apply
  *) COMMIT=""                                  # refused, or the verifier itself failed: apply nothing
     printf '%s' "$R" | grep -q '^refused' || echo "refused	the release verifier failed (exit $RC); nothing was applied" ;;
esac
if [ -n "$COMMIT" ]; then
  git -C "$CLONE" checkout -q --detach "$COMMIT" && [ "$(git -C "$CLONE" rev-parse HEAD)" = "$COMMIT" ] \
    || { echo "FATAL: the clone could not stand at $COMMIT; nothing was applied" >&2; exit 1; }
fi
```

- **`verified <tag> <commit>`:** the clone now stands at exactly that release, detached. Every later step reads HEAD, so this run applies that release and nothing else. The report names the tag.
- **`current` or `none`:** the clone stands at the stored hash, so the run takes the already-current path below and applies nothing newer. Report the line's reason in plain words, for example *"no release key at the version this vault has"*.
- **`refused`, or anything that isn't `verified`, `current` or `none`** (the verifier crashing counts): **stop. Apply nothing, and leave `hash=` and `synced=` as they are.** Report the line in plain words, plus *"nothing was applied"*. Never fall back to following main.
- A vault whose `hash=` is `initial` can't follow signed releases (there is no version to take a key from), so its first run follows main.

If the SSH clone fails on a non-Windows machine, retry with the HTTPS form (`git@github.com:org/repo` → `https://github.com/org/repo`). Get current HEAD: `git -C "$HOME/aios/.aios-run/update-check" rev-parse HEAD`. If HEAD matches stored hash, **first run Step 2.1's block** (this computer's machine record). If it reports machine steps due (no record, or any file listed), this run is a **machine pass**: the vault already has every file, but this computer has not run that release's steps. Do these, then continue below:

1. Step 1.5, with the scan's `{stored_hash}` replaced by the record's hash: present only each new entry's **Action required**, as check-then-act. With no record, skip this and say so in one line; every machine step runs anyway.
2. Step 4 for the files Step 2.1 listed, each under the execution-disclosure protocol. With no record, ask once for the whole set: *"This computer has no record of running AIOS's setup steps for the release your vault is on, so its settings, shell wrappers and plugin cache may be on an older one. Run them now?"* **Recommended: yes.** Then Steps 6.85, 6.86 and 6.88, which this path used to skip.
3. Step 7's machine-record write, on its conditions.

Then run the **completeness reconcile** (§ Step 6.5 — catches drift even when the tracker says "current") → if also clean, **stamp `synced={today}` (leave `hash=` alone — it is already correct), delete any `ref=` line, and commit just the tracker**, then report "Your vault infrastructure is current (synced {date})." → clean up → done. **Write the tracker only if the date is not already today or a `ref=` line is present**, so repeated runs in one day produce one commit, not one per run, while a stale test marker is still cleared. If the reconcile finds drift, this path does not apply: recover it per § Step 6.5 and advance nothing until it is clean.

### 1.5. Show changelog context

**First, a run that switched to this spec at Step 2.5 from an older one.** A spec older than this one cloned into a folder under `/tmp` and took its lock there; this spec reads only `~/aios/.aios-run/update-check`. Run this block on every run; it does nothing unless that is the case:

```bash
# SWITCHED FROM AN OLDER SPEC (#527). The older steps' clone and lock are this run's own; Step 7 removes them.
CLONE="$HOME/aios/.aios-run/update-check"; OLD_CLONE="/tmp/aios-update-check"
P="$HOME/aios/.aios-run/update-switched-from"
if [ ! -d "$CLONE/.git" ] && [ -d "$OLD_CLONE/.git" ]; then
  mkdir -p "$HOME/aios/.aios-run" && git -C "$OLD_CLONE" rev-parse --verify -q 'HEAD^{commit}' > "$P" \
    || { echo "FATAL: cannot read the commit this run began from; run Step 7's cleanup, then /aios:update again" >&2; exit 1; }
  echo "SWITCHED: run Step 1's block as written, then the pin block below, then this step"
elif [ ! -d "$CLONE/.git" ] && [ ! -e "$CLONE.lock" ]; then
  # A spec older than v0.6.0 removed its own clone at Step 2.5 and took no lock: nothing is left to read.
  echo "NO CLONE: run Step 1's block as written, then this step"
elif [ ! -d "$CLONE/.git" ] && [ -n "$(find "$CLONE.lock" -maxdepth 0 -mmin +30 2>/dev/null)" ]; then
  echo "FATAL: no clone at $CLONE, and its lock is older than 30 minutes (a crashed run); run Step 7's cleanup, then /aios:update again" >&2; exit 1
elif [ ! -d "$CLONE/.git" ]; then
  echo "FATAL: another /aios:update holds $CLONE.lock and has not cloned yet. Rerun when it finishes; do NOT run Step 7's cleanup, the clone and the lock are the other run's." >&2; exit 1
else
  echo "clone in place"
fi
```

On `NO CLONE`, run Step 1's block as written (its lock, then its clone), then go on with this step at the new clone's `HEAD`. A spec older than v0.6.0 deletes its own clone when it switches at Step 2.5, so no older clone is left to say which commit it read; it also had no Step 2.4, so nothing was asked that a held clone would have to match. Step 2.4, run under this spec, asks about what this clone changes.

On `SWITCHED`, run Step 1's block as written (its lock, then its clone), then hold the clone at the commit the older steps decided on, so Step 2 lists what Step 2.4 asked about. That commit must be in the origin-checked clone and must not be older than what this vault already has (when the stored hash is a commit there, it is an ancestor):

```bash
CLONE="$HOME/aios/.aios-run/update-check"; P="$HOME/aios/.aios-run/update-switched-from"; S="{stored_hash}"
want=$(cat "$P") && [ -n "$want" ] && git -C "$CLONE" cat-file -e "$want^{commit}" 2>/dev/null \
  && { ! git -C "$CLONE" cat-file -e "$S^{commit}" 2>/dev/null || git -C "$CLONE" merge-base --is-ancestor "$S" "$want"; } \
  && git -C "$CLONE" checkout -q --detach "$want" && echo "clone held at $want" \
  || { echo "FATAL: the new clone does not hold the commit this run began from (${want:-none}), or it is older than this vault's; run Step 7's cleanup, then /aios:update again" >&2; exit 1; }
```

Then go on with this step.

**Do NOT `Read` the whole `CHANGELOG.md` — stream it and stop.** The file is large and grows monotonically (measured 2026-09-08: **74,627 words / 2,977 lines / 68 entries**), while a sync typically needs **one** entry. Entries are newest-first, so reading the head and stopping at the first fully-synced entry costs a fraction and loses nothing — the tail is, by construction, already synced.

```bash
# Newest-first slice: everything ABOVE the first fully-synced entry.
# Print entry-by-entry and stop; never load the tail. Evaluate the hash line with the
# ANY-hash rule below -- this is a cheaper READ of the same decision, never a different one.
CLONE="$HOME/aios/.aios-run/update-check"   # each tool call is a fresh shell: set it here, as Steps 2-3.4 do
# STOP_HEADER: the "## YYYY-MM-DD" header of the first entry whose hashes are ALL ancestors of
# the stored hash. An entry with no resolvable hash never stops the scan. Empty -> nothing is
# fully synced, and § "A tracker with no usable baseline" applies. Pipes, never `for x in $LIST`:
# zsh does not word-split an unquoted expansion.
STOP_HEADER=$(awk '/^## [0-9]{4}-[0-9]{2}-[0-9]{2}/{h=$0; next} h!="" && /^`hash: /{print h; print $0; h=""}' "$CLONE/CHANGELOG.md" |
  while IFS= read -r head && IFS= read -r hl; do
    hashes=$(printf '%s\n' "$hl" | sed -E 's/^`hash: //; s/`.*//' | tr -s ' \302\267' '\n' | grep -E '^[0-9a-f]{7,40}$')
    [ -n "$hashes" ] || continue
    unsynced=$(printf '%s\n' "$hashes" | while IFS= read -r c; do
      git -C "$CLONE" merge-base --is-ancestor "$c" "{stored_hash}" 2>/dev/null || echo x; done | grep -c x)
    if [ "$unsynced" = 0 ]; then printf '%s\n' "$head"; break; fi
  done)
awk '/^## [0-9]{4}-[0-9]{2}-[0-9]{2}/{n++} n>0' "$CLONE/CHANGELOG.md" | awk -v stop="$STOP_HEADER" 'stop!="" && $0==stop{exit} {print}'
```

> ⚠️ **Two ways to get this wrong, and both are worse than reading the whole file.**
>
> **Never stop on the first SYNCED HASH — stop on the first fully-synced ENTRY.** An entry's `hash:` field carries many ` · `-separated hashes and is NEW if **any** of them is unsynced (see the rule below). On 2026-08-13 an entry cited five hashes of which the first four were already ancestors; stopping at the first synced hash hides that afternoon's subsections and any `Action required` inside them. The streamer changes *how much you read*, never *what counts as new*.
>
> **An unreachable hash is NOT synced, so it never satisfies the stop condition** — which means a `hash=initial` or cross-repo tracker never stops, and the streamer degrades to the whole file. That is correct-but-useless, so it is guarded explicitly: see § *A tracker with no usable baseline*.
>
> If in doubt, read **one entry more**. Under-reporting is the one failure a changelog cannot afford; over-reading merely costs tokens.

### A tracker with no usable baseline shows the newest few, never all 68

`hash=initial` (a tracker created by Step 7 because none existed) and a cross-repo hash both make **every** `merge-base --is-ancestor` return 128 → *inconclusive, not synced* → every entry reads as NEW. Without a cap that dumps the entire file at one operator in a single message.

A **fresh install is not affected and must not be "fixed" here** — `SETUP.md` records the real HEAD at setup precisely so a newcomer starts synced (*"a placeholder reads as 'you are behind' forever"*). This is the **recovery** path: someone who lost or never had `.aios-update`.

So when no hash in the newest entry is resolvable, present the **newest 3 entries** plus one line — *"your tracker has no usable baseline, so this shows only the most recent changes; the full history is in `CHANGELOG.md`"* — and continue the sync normally. Never silently truncate without saying so.

Read the streamed slice. If `CHANGELOG.md` is absent, skip silently. Otherwise:

1. Parse `## ` entries. Each is `## YYYY-MM-DD — title` followed by `` `hash: {short_hash}` `` — **and that field carries one OR MANY hashes**, ` · `-separated (`` `hash: 200bec5 · 7b5a2d9 · 7055d09` ``), because a day's entry accumulates a `###` subsection per merge and each cites its own PR head. Parse the field into a **list**, always; a single hash is just a list of one.
2. **For each entry newest first, an entry is NEW if ANY of its hashes is not yet synced. Stop scanning only when ALL of an entry's hashes are ancestors of `{stored_hash}`.**

   ```bash
   # Per hash: exit 0 = ancestor (synced) · exit 1 = new · 128 = unreachable in the clone.
   git -C "$HOME/aios/.aios-run/update-check" merge-base --is-ancestor {hash} {stored_hash}
   ```

   - **any hash → exit 1** → the entry is **NEW**: collect it and keep scanning older entries.
   - **every hash → exit 0** → fully synced: stop scanning.
   - **any hash → exit 128** (unreachable) → treat that hash as **inconclusive, not synced**, and fall back to content-comparison against the local `CHANGELOG.md` by date header + title. Never let an unreachable hash *satisfy* the synced test.

   > **Why "any", and why this is not a hypothetical.** The rule used to read *"check `{entry_hash}`… exit 0 = synced, stop scanning"*, written when an entry cited exactly one hash. Same-day accumulation broke that silently: on 2026-08-13 the entry cited **five** hashes, of which the first four were already ancestors of an operator's stored hash and the fifth was not. Taking the first hash returns exit 0, the scan stops, and **the entry reads as fully synced** — so the afternoon's subsections are never shown, and any `Action required` inside them is never executed. The operator sees a silent, plausible "nothing new" and has no way to notice. **The failure mode is under-reporting, which is exactly what a changelog cannot afford**, so bias the test the other way: one unsynced hash makes the whole entry new, and showing an already-seen subsection twice is a trivially cheaper error than hiding one.
3. **Present every entry in the OPERATOR'S language — the entries are English source text, not the delivery.** The rule and where to take the language from live in `CHANGELOG.md`'s own header (§ *How to read this TO the operator*); read it there rather than restating it. An operator who clicks *Update* on a Spanish surface and gets an English wall cannot act on any of it, and the sync becomes unverifiable to them.
4. If new entries exist, show them before applying changes — **lead with each entry's "What you can now do" section** (the plain-language capability read — this is the part that actually tells the operator what the new version unlocks; read it back to them, don't make them open the file), then **Action required** (skip Why/FYI for brevity; full details in CHANGELOG.md). Aggregate + deduplicate Action required across all new entries. If an entry predates the convention and has no "What you can now do" section, fall back to its "What changed" / "What you're getting".
5. Execute the action items inline as part of this run — don't list them and wait for the operator to ask. This command IS the implementation arm of CHANGELOG action items.
   - **After applying, close with a one-line-per-capability recap** — *"This update lets you: {do X}, {do Y}, {do Z}."* — so the operator leaves the sync knowing what they gained, not just that files changed. (This is the comprehension-debt guard for the framework's own release channel: an update the operator can't translate into a capability is debt, not a gift.)
6. **Treat every action item as CHECK-THEN-ACT (idempotent).** Each operator's session verifies its OWN current state against the item's precondition, then acts ONLY if the condition holds — and reports "already satisfied, no action" when it doesn't. Many fixes self-resolve or were fixed another way (a teammate who synced independently, a fresh install, a prior run, a manual fix). **Never run a destructive or state-changing action blindly** — a well-written action item carries its own check (e.g. *"run `claude plugin marketplace list`; re-point only if the source is a frozen copy"*). This is what makes the CHANGELOG safe to execute on every operator's machine, regardless of how they got to their current state.

### 2. Find what changed

**The layer list is DERIVED from the clone, minus an explicit Tier-0 denylist — never hardcoded.** A hardcoded list can only ever describe the layers that existed when someone last edited it, so a newly-added infra layer is missed silently and forever. That is not hypothetical: the root-docs list shipped `AGENTS.md`, `EXTENSION-MAP.md` and `LICENSE-AUDIT.md` to canonical while no vault received them, because the enumeration and its own backstop shared one blind spot. This is the same fix, one level up — and the denylist below is what keeps the Tier-0 footgun closed while doing it.

```bash
CLONE="$HOME/aios/.aios-run/update-check"

# ── Tier-0 denylist — canonical-only, MUST stay explicit ─────────────────────
# tests/ and .github/ are CI + contributor infrastructure; an operator vault has
# no CI and can neither run nor maintain them. They used to be excluded by mere
# OMISSION from a hardcoded list, which is invisible to anyone reading it — so the
# moment that list is derived (as it now is), the omission has to become a
# deliberate, named exclusion or the generalisation ships CI into every vault.
# vault/ is the operator's own content (Tier 2) except the .obsidian baseline,
# which is added back by hand below.  See § Tier 0.
TIER0_DENY="tests .github vault .git .gitattributes"

# Every top-level directory canonical actually has, minus the denylist.
#
# ⚠️ NEVER DERIVE A NAME FROM `ls`. Git for Windows ships `ls` aliased to
# `ls -F --color=auto --show-control-chars` in /etc/profile.d/aliases.sh, and
# `-F` appends a type suffix — so `$d` arrived as `vault/`, never `vault`, and
# EVERY denylist entry missed. Step 6.5 then compared the operator's own vault/
# against canonical's empty seed files and reported their entire declared +
# observed context as framework drift to pull, which its own apply instruction
# says to treat like a Tier-1 file. Exit 0, nothing on stderr, and the lines
# have the exact shape of real drift (#141, reported from Git Bash). `ls` is a
# presentation tool: it honours the caller's aliases, colours and classify
# flags. `find` reads no alias and classifies nothing.
#
# NOT `find -printf '%f\n'`. That is GNU-only — a stock macOS answers
# `find: -printf: unknown primary or operator`, which would trade a Windows bug
# for a macOS one. Full paths out, basename taken in the shell.
LAYERS=()
EXCLUDED=""
# ⚠️ `pth`, NEVER `path`. The session's shell is zsh, where `path` is an ARRAY TIED
# to $PATH: every `read -r path` replaces the command search path with a filename.
# The loop body is all builtins, so it still works — then `git` / `diff` / `find`
# are simply not found, their empty output reads as "nothing changed" / "0 drift",
# and the run reports success having compared nothing. Bash has no such tie, which
# is why every bash-run test passed. The same goes for zsh's other special names:
# fpath, cdpath, manpath, module_path, status, argv. `tests/update-zsh-path.test.sh`
# runs these blocks under zsh and lints the names.
while IFS= read -r pth; do
  [ -n "$pth" ] || continue
  d="${pth##*/}"
  case " $TIER0_DENY " in *" $d "*) EXCLUDED="$EXCLUDED $d"; continue ;; esac
  LAYERS+=("$d/")          # ARRAY, not a space-joined string — see the note below
done <<EOF
$(find "$CLONE" -maxdepth 1 -mindepth 1 -type d)
EOF

# ── EFFECT ASSERTION: assert the OUTCOME, never the code ─────────────────────
# A denylist can be syntactically perfect and match nothing, which is precisely
# what #141 was — so no linter can catch it: the `case` is valid and the bug is
# a contract with the environment. What catches it is checking that the
# exclusion HAPPENED. Canonical always ships tests/, .github/ and vault/, so a
# run where one of them was never excluded has a broken derivation — and this
# cannot go vacuous, because a clone missing those directories is not a clone
# of canonical.
for guard in tests .github vault; do
  case " $EXCLUDED " in
    *" $guard "*) : ;;
    *) echo "FATAL: the Tier-0 denylist never excluded '$guard'." >&2
       echo "  excluded:$EXCLUDED" >&2
       echo "  Acting on this list would overwrite operator content with canonical seeds." >&2
       echo "  The cause is almost always a name derived from \`ls\` — see #141." >&2
       exit 1 ;;
  esac
done
if [ "${#LAYERS[@]}" -lt 3 ]; then
  echo "FATAL: only ${#LAYERS[@]} layer(s) derived from $CLONE — too few to be canonical." >&2
  echo "  An empty layer list makes this sync a silent no-op that reports success." >&2
  exit 1
fi

# ── The tools this step runs must still RESOLVE ─────────────────────────────────
# An empty result from a command that was never found is indistinguishable from a
# clean one — and the reconcile below discards diff's stderr. So a lost PATH (above)
# or a missing tool REFUSES here instead of reporting success.
for tool in git; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "FATAL: '$tool' is not on PATH (PATH='$PATH') — nothing was compared." >&2
    echo "  An empty result here would look like 'no changes'. Do NOT advance the tracker." >&2
    exit 1; }
done

# Root docs stay ENUMERATED here on purpose — do not "finish the job" by deriving them
# too. `.github/workflows/validate.yml` asserts every root *.md appears literally quoted
# in this list, which is what fails the build the moment a new root doc is added without
# being wired in. Deriving the list would satisfy the sync and silently disarm that guard,
# trading a build-time error for a runtime one. Step 6.5 already scans root docs
# generically, so the belt (enumerated + guarded) and the braces (generic reconcile) are
# deliberately different mechanisms. The DIRECTORY list below is the one that had no
# equivalent guard, and is therefore the one that is derived.
# ⚠️ `"${LAYERS[@]}"` — QUOTED ARRAY EXPANSION, never a bare `$LAYERS`. This line
# carried the exact word-splitting bug that Step 3 warns about in prose, and it
# went unnoticed for weeks because the *symptom is silence*: the session's shell
# is zsh, which performs NO word splitting on unquoted parameter expansion, so a
# space-joined "agents/ hooks/ plugins/ …" arrived at git as ONE pathspec that
# matches nothing. Measured on a live vault the day it was found:
#     unquoted $LAYERS  → 0 paths
#     quoted array      → 1 path (plugins/aios/commands/update.md)
# Every LAYER change was therefore invisible to this step; only the individually
# quoted root docs above survived. Nothing failed — Step 6.5's reconcile applied
# the files anyway — so the sync still landed while THIS step's report was wrong,
# which is the worst combination: correct outcome, false account of it.
# Bash 3.2 (macOS system bash) and zsh both handle `"${arr[@]}"` correctly.
# --no-renames: git reports a renamed file by its NEW path only, so the old path would never reach
# Step 3.4's deletion pass and the stale copy would stay in the vault forever (measured in a
# release dry run: five files a vendored upstream moved into references/ were left behind).
mkdir -p "$HOME/aios/.aios-run"   # a vault that never ran the floor has no .aios-run/ yet
git -C "$CLONE" diff --no-renames {stored_hash}..HEAD --name-only -- \
  "README.md" "START-HERE.md" "SETUP.md" "TOOLS.md" "CHEATSHEET.md" \
  "CONTRIBUTING.md" "CHANGELOG.md" "CLAUDE.md" "AGENTS.md" "EXTENSION-MAP.md" "LICENSE-AUDIT.md" \
  "LICENSE" "NOTICE" "FORTRESS.md" "MODEL-ROUTING.md" "SECURITY.md" "GLOSSARY.md" ".gitignore" \
  "${LAYERS[@]}" "vault/.obsidian/" \
  ':(exclude)*/custom/**' ':(exclude)*/custom' | tee "$HOME/aios/.aios-run/update-files"
# The list is SAVED, not only printed: every tool call is a fresh shell, so a variable set here
# is gone by Step 3. Steps 3 and 3.4 read this file. It lives in the vault's .aios-run/ (gitignored,
# never committed), beside the clone and never in it: Step 1 replaces the clone whole. A sandboxed
# Bash tool may write the vault and $TMPDIR only, so a write into /tmp stopped every run (#316).
# Step 1 deletes it, Step 7 removes it.
```

> ⚠️ **The `custom/` exclusion is not tidiness — without it this step hands you Tier-2 paths to overwrite.** Every `{layer}/custom/` is on the hard denylist at the top of this file, and Step 6.5's reconcile already filters `/custom(/|: )`. This diff was the one place that did **not**, so it listed operator-owned files as "changed Tier-1" and the apply loop dutifully overwrote them. **Measured on a live vault, 2026-08-27:** canonical edited its seed `mcps/custom/_index.md`; the operator's copy of that file carried the registry row and notes for a **real custom MCP they had built**; the three-way compare correctly classified it *"both sides moved"*, backed it up, and overwrote — and the operator's row was gone from the live file. The backup did its job and nothing was destroyed, but backups are **not auto-restored**, so the default outcome was silent loss of their own content.
>
> Two properties made it worse than an ordinary overwrite. `custom/_index.md` is **dual-owned by nature** — canonical seeds the guidance, the operator owns the registry — which is exactly the shape that already forced `MERGE, never overwrite` for `.gitignore` and `marketplace.json`. And it is the **only** dual-owned file whose operator half is a *list that grows*, so the loss scales with how much the operator has built. If a future change genuinely needs to reach an existing operator's `custom/_index.md`, it belongs on the dual-owned merge list in Step 2.7 with an explicit merge rule — never on this diff.
>
> The exclusions are git pathspec magic (`:(exclude)`), so they apply to every derived layer at once and cannot fall out of step with `LAYERS`. The second form catches a bare `custom` directory entry alongside its contents.

> ⚠️ **If you touch `TIER0_DENY`, you are changing what ships to every operator vault.** `.github/workflows/validate.yml` fails the build if `tests` or `.github` leave that list — deliberately, because this is the one edit whose blast radius is every vault at once.

If no Tier 1 files changed in the tracker-diff → **still run the completeness reconcile (§ Step 6.5)** before declaring "current." The tracker-diff (`stored..HEAD`) is an *optimization*, NOT the source of truth — if the stored hash over-claims (e.g. a prior manual edit, or a previous run that advanced the tracker without fully applying), genuinely-missing files are *ancestors* of stored and invisible to this diff. The reconcile is the tracker-independent backstop. Only advance the tracker after the reconcile is clean.

### 2.1. What this computer has not run yet: read from its machine record (#587)

Step 2's list is what the **vault** lacks (`stored..HEAD`). Step 4 runs the machine steps, and those are due for whatever **this computer** has not run, which can be more: another computer may have advanced the vault's `hash=`. So Step 4 is gated on this list, never on Step 2's. Run it on every path, the already-current one included (Step 1).

```bash
CLONE="$HOME/aios/.aios-run/update-check"; MR="$HOME/aios/.aios-run/update-machine"; MF="$HOME/aios/.aios-run/update-machine-files"
mkdir -p "$HOME/aios/.aios-run"
M=$(grep '^hash=' "$MR" 2>/dev/null | head -1 | cut -d= -f2 | tr -d '\r ')
# The files whose change makes a machine step due (§ Post-replace auto-execution): the installers,
# the git hooks, the bundled skills and the plugin's commands and manifest. custom/ is the operator's.
if [ -n "$M" ] && git -C "$CLONE" cat-file -e "$M^{commit}" 2>/dev/null; then
  git -C "$CLONE" diff --no-renames --name-only "$M" HEAD -- hooks/claude-identity hooks/install hooks/git skills plugins/aios \
    ':(exclude)*/custom/**' > "$MF" || { echo "FATAL: could not list this computer's machine steps" >&2; exit 1; }
  echo "machine record: $(printf '%.7s' "$M"); machine steps due for $(grep -c . "$MF") file(s)"
else
  # No record, or one the clone cannot resolve: no baseline, so every machine step is due once.
  git -C "$CLONE" ls-files -- hooks/claude-identity hooks/install hooks/git skills plugins/aios \
    ':(exclude)*/custom/**' > "$MF" || { echo "FATAL: could not list this computer's machine steps" >&2; exit 1; }
  echo "machine record: none; every machine step runs once ($(grep -c . "$MF") file(s))"
fi
```

The record equal to HEAD lists nothing, and the already-current path then stays as it was. The list lives beside Step 2's in `.aios-run/`, never committed; Step 7 removes it.

### 2.4. What runs by itself: decided by the INSTALLED classifier, before anything is applied (#347, #452)

This step comes **before** Step 2.5 on purpose. Step 2.5 switches this run to an incoming `update.md`, so a hold decided any later could be rewritten by the very update it should hold, and the same run would obey the rewrite. The trust root is what is already installed: the running `/aios:update` is the pre-update copy, so the classifier that decides is the vault's copy, never the clone's.

```bash
L="$HOME/aios/.aios-run/update-files"; SR="$HOME/aios/.aios-run/update-self-running"; WHY=""
INSTALLED="$HOME/aios/hooks/install/self-running.py"
# The fallback class, a FIXED list that does not come from the update: every changed file a session,
# git or Claude Code could run by itself (hooks/, MCP server code, this spec). Used when the installed
# classifier is missing (the bootstrap) or cannot answer (fail closed).
fallback(){ grep -E '^(hooks/.*\.(py|sh|ps1)|hooks/[^.]*|mcps/[^/]+/.*\.(py|js|mjs|cjs|ts|sh)|plugins/aios/commands/update\.md)$' "$L" | grep -vE '(^|/)custom/|(^|/)(\.venv|node_modules)/' ; }
if [ ! -f "$INSTALLED" ]; then
  WHY="this is the first update that ships the classifier, so no installed copy can be trusted yet"
  fallback > "$SR"
elif ! python3 "$INSTALLED" classify --changed "$L" --root "$HOME/aios" --root "$HOME/aios/.aios-run/update-check" > "$SR" 2> "$SR.err"; then
  WHY="the classifier could not answer: $(tail -1 "$SR.err")"
  fallback > "$SR"
fi
# On Windows an older classifier ends its lines with CRLF, and every comparison below and in Step 3
# is of whole lines, so none would match (#644).
LC_ALL=C tr -d '\r' < "$SR" > "$SR.lf" && mv "$SR.lf" "$SR"
# A spec this run already switched to is not held (#483): when the previous spec, which had no
# Step 2.4, ran Step 2.5 first, the vault's update.md is already the clone's, so nothing is left to
# hold and a hold record naming it would say this machine still runs the old one. Compared with
# line endings stripped; a copy that cannot be read stays held.
SPEC_F="plugins/aios/commands/update.md"; P="$HOME/aios/.aios-run"
if grep -xF "$SPEC_F" "$SR" >/dev/null && [ -f "$HOME/aios/$SPEC_F" ] && [ -f "$HOME/aios/.aios-run/update-check/$SPEC_F" ]; then
  LC_ALL=C tr -d '\r' < "$HOME/aios/$SPEC_F" > "$P/.u-vault" && LC_ALL=C tr -d '\r' < "$HOME/aios/.aios-run/update-check/$SPEC_F" > "$P/.u-clone" \
    && cmp -s "$P/.u-vault" "$P/.u-clone" && { grep -vxF "$SPEC_F" "$SR" > "$SR.tmp"; mv "$SR.tmp" "$SR"; echo "update.md: already this update's (Step 2.5 applied it), so not held"; }
  rm -f "${P:?}/.u-vault" "${P:?}/.u-clone"
fi
[ -n "$WHY" ] && echo "held by the fixed list: $WHY"
cat "$SR"
```

(On Windows, the interpreter SETUP §10's probe picks, as everywhere in this command.)

- **`$SR` is empty**: nothing that runs by itself changed. The update applies exactly as before, attended or not. If an earlier hold is recorded, **release it** (§ *Releasing a hold* below): what it held no longer differs.
- **Someone is present**: **one question for the whole set**, per the protocol in `CHANGELOG.md`'s header. If `plugins/aios/commands/update.md` is in it, show **its** diff first and say that a yes switches this run to the new spec (Step 2.5). Then name each other file and when it runs (every message, session start, the status line, every commit, every session for an MCP server) with its diff (`diff -u "$HOME/aios/$f" "$HOME/aios/.aios-run/update-check/$f"`), and recommend on what declining costs. **Yes**: go on to Step 2.5 and apply everything; once Step 3 and Step 6.5 have applied it, **release any earlier hold** (§ *Releasing a hold*), before Step 7 checks for one. Without that release, a whole hold recorded by an unattended run outlives the Yes that decided it: Step 7 keeps `hash=` where it was, so the next run asks about the same files again and `/today` shows the 🔒 line for good. **No**: hold the set (below) and apply the rest under the spec already installed.
- **Nobody present** (auto-fired by `/today` or `/close-day`, a routine, cron or a bridge; the same test as Step 6.9): silence is not consent. **Hold the whole update**: apply nothing, leave `hash=` where it is, record it with `WHOLE=1` (§ *Recording a hold*), skip to the report, and say: *"An update is waiting: it changes scripts that run by themselves, so it waits for you. Run `/aios:update` with you here."* The next `/today` shows the same line until it is decided.
  **The bootstrap, said plainly:** on the one run with no installed classifier (`WHY` names it), the governing spec is the one installed before this feature, which already switched to this one in Step 2.5. Then hold only the fallback set, as for a **No**, and apply the rest, so the `/today` and `/close-day` that show a hold arrive. From the next update on, the installed classifier decides, and an unattended run holds the whole update.
- **Holding a set** (a **No**, or the bootstrap): skip each path in `$SR` in Step 3 and in Step 6.5, record them (§ *Recording a hold*, `WHOLE=0`), and report *"Held N scripts that run by themselves; `/today` will ask you about them."* The set is held whole: a held hook keeps the files it loads at the version it was written against.
- **If `update.md` is held, Step 2.5 is Case A**: this run continues under the spec already installed.

**Recording a hold.** The record is `~/aios/.aios-run/update-held.json`, the file `self-running.py held` reads. This spec writes it, never the script: on the bootstrap run the script is one of the held files, so no installed copy exists to write or read it (#452). It holds the paths in `$SR`; `WHOLE=1` marks an unattended run that applied nothing.

```bash
WHOLE="${WHOLE:-0}" UP="$(git -C "$HOME/aios/.aios-run/update-check" rev-parse HEAD 2>/dev/null)" python3 - "$HOME/aios/.aios-run/update-self-running" "$HOME/aios/.aios-run/update-held.json" <<'PY'
import json, os, sys, time
src, rec = sys.argv[1], sys.argv[2]
with open(src, encoding="utf-8") as fh:
    held = sorted({l.strip() for l in fh if l.strip()})
os.makedirs(os.path.dirname(rec), exist_ok=True)
with open(rec + ".tmp", "w", encoding="utf-8") as fh:
    json.dump({"held": held, "upstream": os.environ.get("UP", ""), "at": time.strftime("%Y-%m-%d %H:%M"),
               "whole": os.environ.get("WHOLE") == "1"}, fh, indent=1)
os.replace(rec + ".tmp", rec)
print("update-held: recorded %d file(s)" % len(held))
PY
```

**Releasing a hold.** Removing the record is the whole release, so it needs no installed script either:

```bash
rm -f "$HOME/aios/.aios-run/update-held.json"
```

### 2.5. Self-update guard (bootstrap-safe, auto-re-invokes)

**If Step 2.4 held `update.md`, this is Case A and nothing below runs.** Otherwise, **before processing anything else, content-compare local `plugins/aios/commands/update.md` against the cloned upstream version.** This is the bootstrap-safety check: when `update.md` itself changes, the current run is executing OLD spec — we need the NEW spec to land + re-process everything, without operator action.

```bash
# Streaming-hash compare — same primitives + same reasoning as § Backup-on-divergence.
# NEVER `diff <(…) <(…)` here: a compare that merely FAILED would read as "different"
# and spuriously re-invoke the whole command.
CLONE="$HOME/aios/.aios-run/update-check"
LOCAL_MD="$HOME/aios/plugins/aios/commands/update.md"
# Same helper as § Backup-on-divergence — probe the tool, refuse an empty hash.
_sha(){ if command -v shasum >/dev/null 2>&1; then shasum -a 256; elif command -v sha256sum >/dev/null 2>&1; then sha256sum; else return 1; fi; }
_have_sha(){ command -v shasum >/dev/null 2>&1 || command -v sha256sum >/dev/null 2>&1; }
h_file(){ [ -f "$1" ] || return 1; _have_sha || return 1
          local h; h=$(LC_ALL=C tr -d '\r' < "$1" | _sha | cut -d' ' -f1) && [ -n "$h" ] || return 1; printf '%s\n' "$h"; }

SAME=0
a=$(h_file "$LOCAL_MD") && b=$(h_file "$CLONE/plugins/aios/commands/update.md") \
  && [ -n "$a" ] && [ "$a" = "$b" ] && SAME=1
```

**Case 0 — one-shot guard (check FIRST).** If `AIOS_UPDATE_REINVOKED=1` is already set in the environment, **this run is the inner run**: behave as Case A (proceed to Step 3) regardless of what the compare said, and never re-invoke again. This makes at-most-once structural rather than a property of the measurement.

**Case A — Identical (`SAME=1`, no self-update needed):** local already matches upstream. Skip the rest of this step, proceed to Step 3 with current logic. This is the normal path AND the path taken by an auto-re-invocation (because the first run already applied update.md).

**Case B — Different OR indeterminate (`SAME=0`):** either upstream genuinely changed `update.md`, or the compare could not be completed. **Both take the same branch** — apply and re-invoke once — because the cost of re-invoking unnecessarily is one wasted run, while the cost of *not* applying a real new spec is the whole update running on stale logic. The Case 0 guard makes this safe to bias this way.

1. Apply the replace for `update.md` immediately:
   - **Run the three-way compare first — do NOT back up unconditionally.** This step used to say *"backup local … (operator divergence preserved per the standard rule)"*, which reads like deference to § Backup-on-divergence and is the opposite of it: that rule's entire first row is **identical to baseline → overwrite silently, no backup**, because a stale file is not a personalization. An unconditional copy here therefore manufactures exactly the noise the three-way compare exists to prevent — and it fires on *every* sync where `update.md` changed, i.e. often, in a directory the operator is supposed to be able to scan for real losses. Measured 2026-09-13 on a live vault: the backed-up file hashed **identical to the baseline**, so the sync's only backup that day carried nothing the operator had written. **Apply the same three outcomes as Step 3.2** — identical-to-baseline overwrites silently, local-AHEAD is kept, both-moved backs up. There is nothing special about this file except that it is applied earlier.
   - Overwrite local `plugins/aios/commands/update.md` from upstream.
2. Sync to the plugin pipeline (cache always; marketplace only if it's a GitHub-source install — directory-source reads `~/aios` in place, so its `marketplaces/…` path doesn't exist; both copies are `[ -d ]`-guarded):
   ```bash
   mp="$HOME/.claude/plugins/marketplaces/the-aios/plugins/aios/commands"; [ -d "$mp" ] && cp "$HOME"/aios/plugins/aios/commands/update.md "$mp/update.md"
   # cache path VERSION-AGNOSTIC — glob the installed version dir (was hard-pinned 0.1.0)
   find "$HOME/.claude/plugins/cache/the-aios/aios" -mindepth 2 -maxdepth 2 -type d -name commands 2>/dev/null | while IFS= read -r d; do cp "$HOME"/aios/plugins/aios/commands/update.md "$d/"; done
   ```
3. **KEEP the temp clone. Do NOT delete it here.** This step used to end with `rm -rf` of the clone, justified as *"the re-invoke will re-clone fresh"* — and that justification died when items 4–5 replaced re-invocation with read-the-file-and-continue. There is no inner run to re-clone: **this** run continues, and Step 6.5's precondition asserts the clone exists and **exits FATAL without advancing the tracker** when it doesn't. So obeying the old line aborts the sync at the reconcile, on the one run where `update.md` itself changed — which is precisely the run that can least afford to stop half-applied. The clone is deleted once, at the end of Step 7, as on every other run.
4. **Load the new spec by READING IT, not by re-invoking the skill.** `Read` the just-applied `$HOME/aios/plugins/aios/commands/update.md` and follow *that* for the rest of this run, treating `AIOS_UPDATE_REINVOKED=1` as set.

   > **Why not `Skill(aios:update)`:** a skill already loaded in the current session is **not re-read from disk** — the harness answers *"already loaded above; instructions unchanged"* and the run silently continues on the OLD spec, which is the precise failure this step exists to prevent. Verified 2026-07-27. `Skill()` re-invocation only picks up a new spec in a *fresh* session, so it cannot be the mechanism. Reading the file is unconditional and works in-session.
5. **Continue this run under the new spec** (do not exit expecting an inner run to do the work), **starting again at Step 1.5 under it, then Step 2's block run again** (Step 1.5's first block finds the clone this spec reads): an older spec's changelog step may have shown only part of the new entries (one could not run as written), so they are read again with the fixed one; and it may not have saved the file list Steps 3 and 3.4 read, which they refuse to run without. If for any reason the new spec cannot be read, finish the sync under the current spec and tell the operator to re-run `/aios:update` in a **fresh session** — **start a new Claude session** (`/exit` then `claude` again, or *Close the Session* and a new tab in the AIOS App). **Only the session** — the app, the terminal window and the editor can all stay open, and sessions already running keep working — to pick up the new logic — the update still lands either way.

Report to operator at the end: *"`/aios:update` self-updated and continued under the new spec — {summary of what this run then processed}."* No operator action required. **Do not describe an "inner run" or a hand-off** — there is neither; one run applied the new spec and kept going. Wording that implies a second run makes a stalled sync look like a completed one, since the reader assumes something else finished the job.

**Why a one-shot guard and not the content-compare alone.** The content IS the state, and on a clean re-invocation local matches upstream so Case A fires — that self-termination is real, **but it holds only while the compare is reliable.** An indeterminate compare that keeps answering "not identical" is the one input that could loop this command, and a compare *can* fail (an unreadable file, a missing hashing tool, a sandbox denial). `AIOS_UPDATE_REINVOKED` moves at-most-once out of the measurement and into the control flow: an inconclusive compare then biases toward **landing the new spec** rather than aborting, and still cannot recurse.

### 2.6. Edits to files canonical moved: measured before Step 3 changes anything (#362)

When canonical moves a file you edited, from `old` to `new`, Step 3 alone would put canonical's version at `new` and leave your change somewhere nothing runs it: at a path canonical deleted, or in a backup when `old` became a forwarding stub. The three-way compare never sees that change again, so it silently stops applying. This step finds those pairs and tries your change on top of canonical's `new`, **in a scratch folder only**. Step 3.8 decides what happens to them, after Step 3 has applied everything else.

It is not the merge § Rules declines. A file canonical edited in place is still never merged. Carrying a change across a move only puts it back where the three-way compare reads it, so from the next run on, `new` is an ordinary local edit (kept as AHEAD, or backed up when canonical changes it again).

- A pair counts when both paths are in Step 2's list, canonical deleted `old` (git reports `R`), **or** `old` at HEAD is the forwarding stub naming `new` (git reports `C`, and `old` holds the line `Moved to <new>`). Your `old` must differ from both its version at the stored hash (you edited it) and its version at HEAD (it is not already canonical's stub).
- A move rewritten past git's 50% similarity isn't found, and the run behaves as before.
- Pairs an earlier run held (`~/aios/.aios-run/update-moved.json`, Step 3.8) come first, with your saved copy as your side. A recorded pair wins over the same `old` found again.
- **Output:**
  - one `carry` line per pair whose change merges cleanly;
  - one `conflict` line per pair whose change doesn't merge;
  - `gone` when a recorded `new` no longer exists at HEAD;
  - `moved-record unreadable` or `moved-record refused` when the record, or an entry in it, fails the checks in Step 3.8. It's reported and dropped, never applied.
  Nothing in the vault changes here.

```bash
CLONE="$HOME/aios/.aios-run/update-check" S="{stored_hash}" python3 - <<'PY'
import json, os, shutil, subprocess, sys
H = os.path.expanduser("~"); V = os.path.join(H, "aios"); R = os.path.join(V, ".aios-run")
CLONE, S = os.environ["CLONE"], os.environ["S"]
L, MR, M = os.path.join(R, "update-files"), os.path.join(R, "update-moved.json"), os.path.join(R, "update-moves")
if not os.path.isfile(L):
    sys.exit("FATAL: Step 2's saved list is missing. Run Step 2's block (it saves the list), then this step again.")
listed = {l.rstrip("\n") for l in open(L, encoding="utf-8") if l.strip()}
def show(rev_path):   # bytes of a blob in the clone, or None if it does not exist
    p = subprocess.run(["git", "-C", CLONE, "show", rev_path], capture_output=True)
    return p.stdout if p.returncode == 0 else None
def norm(b):          # the CRLF-blind compare every check in this command uses
    return None if b is None else b.replace(b"\r", b"")
shutil.rmtree(M, ignore_errors=True); os.makedirs(M)
def moves(base):      # {old: new} for every move git shows from base to HEAD, by the one rule
    d = subprocess.run(["git", "-C", CLONE, "-c", "core.quotePath=false", "diff", "-M", "-C",
                        "--diff-filter=RC", "--name-status", base, "HEAD"], capture_output=True, text=True)
    out = {}
    for line in d.stdout.splitlines():
        st, old, new = (line.split("\t") + ["", ""])[:3]
        if not new or old not in listed or new not in listed:
            continue                               # both paths in Step 2's list: Tier 1, custom/ excluded
        at_head = show("HEAD:" + old)
        if st.startswith("C") and (at_head is None or ("Moved to " + new).encode() not in at_head):
            continue                               # a copy counts only when old is the stub naming new
        out[old] = new
    return out
def tier1(p):         # a relative framework path: no absolute path, no '..', nothing under custom/
    parts = p.replace("\\", "/").split("/")
    return bool(p) and not os.path.isabs(p) and ".." not in parts and "custom" not in parts and p in listed
BK = os.path.realpath(os.path.join(V, "vault", "04 - backups"))
def in_backups(p):    # inside a dated aios-update-* folder of the vault's backups, by realpath
    r = os.path.realpath(p)
    rel = os.path.relpath(r, BK) if r.startswith(BK + os.sep) else ""
    return rel.count(os.sep) == 1 and rel.split(os.sep)[0].startswith("aios-update-") and os.path.isfile(r)
MAIN = subprocess.run(["git", "-C", CLONE, "rev-parse", "--verify", "-q", "refs/remotes/origin/HEAD"],
                      capture_output=True, text=True).stdout.strip() or "HEAD"
pairs = []            # (old, new, base, ours-bytes, source, saved)
# The record lives where a session can write, and it says what a later run writes where: it is a
# hint. Every field is checked again here; anything that fails is reported and dropped, never
# applied, and never left to hold hash= (a planted record must not freeze updates).
if os.path.exists(MR):
    try:
        entries = json.load(open(MR, encoding="utf-8"))["moved"]
        assert isinstance(entries, list)
    except Exception:
        entries = None
        print("moved-record\tunreadable\t%s (removed; nothing in it was applied)" % MR)
    for e in entries or []:
        try:
            old, new, base, saved = e["old"], e["new"], e["base"], e["saved"]
            ok = (isinstance(base, str) and len(base) == 40 and all(c in "0123456789abcdef" for c in base)
                  and subprocess.run(["git", "-C", CLONE, "merge-base", "--is-ancestor", base, MAIN]).returncode == 0)
            why = None if ok else "base %s is not a commit of the default branch" % str(base)[:12]
            why = why or (None if tier1(old) and tier1(new) else "%s -> %s is not a framework path pair" % (old, new))
            why = why or (None if moves(base).get(old) == new else "git shows no move %s -> %s since %s" % (old, new, base[:7]))
            why = why or (None if in_backups(saved) else "the saved copy %s is not in the update backups" % saved)
        except Exception:
            why = "an entry is malformed"
        if why:
            print("moved-record\trefused\t%s (dropped; nothing applied)" % why); continue
        pairs.append((old, new, base, open(saved, "rb").read(), "recorded", saved))
    os.remove(MR)                                  # rebuilt by Step 3.8 from what passed, if still held
seen = {p[0] for p in pairs}
for old, new in moves(S).items():
    if old in seen:
        continue
    at_head = show("HEAD:" + old)
    local = os.path.join(V, old)
    if not os.path.isfile(local):
        continue
    ours = open(local, "rb").read()
    if norm(ours) == norm(show(S + ":" + old)) or (at_head is not None and norm(ours) == norm(at_head)):
        continue                                   # never edited, or already canonical's stub
    pairs.append((old, new, S, ours, "found", "")); seen.add(old)
olds = []
for i, (old, new, base, ours, source, saved) in enumerate(pairs, 1):
    k = os.path.join(M, str(i)); os.makedirs(k)
    theirs, b = show("HEAD:" + new), show(base + ":" + old)
    meta = {"old": old, "new": new, "base": base, "source": source, "saved": saved}
    open(os.path.join(k, "ours"), "wb").write(ours)
    if theirs is None or b is None:
        meta["state"] = "gone"
    else:
        open(os.path.join(k, "theirs"), "wb").write(theirs); open(os.path.join(k, "base"), "wb").write(b)
        r = subprocess.run(["git", "merge-file", "-p", os.path.join(k, "theirs"), os.path.join(k, "base"),
                            os.path.join(k, "ours")], capture_output=True)
        meta["state"] = "carry" if r.returncode == 0 else "conflict"
        if r.returncode == 0:
            open(os.path.join(k, "carry"), "wb").write(r.stdout)
    json.dump(meta, open(os.path.join(k, "meta.json"), "w", encoding="utf-8"))
    olds.append(old); print("%s\t%s\t%s" % (meta["state"], old, new))
open(os.path.join(M, "olds"), "w", encoding="utf-8").write("".join(o + "\n" for o in olds))
PY
```

### 3. Apply ALL Tier 1 changes (auto-apply)

> **Iterate the file list SAFELY — the session's shell may be zsh, and `for f in $LIST` does not word-split there.** The changed-file list comes from `git diff --name-only` (Step 2), i.e. **newline-separated paths**. On macOS the session's shell is **zsh**, which — unlike bash — performs **no word splitting on unquoted parameter expansion**. So the intuitive `for f in $FILES` hands the *entire list* to the body as ONE string, and the `mkdir -p "$(dirname "$f")"` below then creates a single directory whose name contains literal newlines:
>
> ```
> 'CHANGELOG.md\nCLAUDE.md\nhooks'      # ← one directory, in the vault root
> ```
>
> The failure is **silent and cumulative**: the stray directories are empty, break nothing, sit in the vault root, and are invisible to Step 6.5 — the reconcile drops every vault-side `Only in` line by design, so its own backstop cannot see them. Two such directories were found in a real vault, their names spelling out the changed-file lists of *earlier* syncs.
>
> **Use this loop (portable across bash and zsh):**
>
> ```bash
> L="$HOME/aios/.aios-run/update-files"
> [ -f "$L" ] || { echo "FATAL: Step 2's saved list is missing. Run Step 2's block (it saves the list), then this step again." >&2; exit 1; }
> cat "$L" | while IFS= read -r f; do
>   [ -z "$f" ] && continue
>   # … per-file logic below …
> done
> ```
>
> Never `for f in $(git diff --name-only …)` and never `for f in $UNQUOTED_LIST`. The same rule applies anywhere this command turns a path list into a loop.

**Skip every path Step 2.4 held** (listed in `$HOME/aios/.aios-run/update-self-running` when it held them): they keep their current version.

For each changed Tier 1 file (skipping held ones):

1. **Diff local vs upstream HEAD.** If byte-identical, skip (no work needed — operator already has this version somehow).
2. **Three-way compare to decide on backup** (see § Backup-on-divergence above):
   - **`CHANGELOG.md` → skip this compare entirely: overwrite silently, never back up** (append-only canonical history — never a personalization).
   - Get baseline via `git -C "$HOME/aios/.aios-run/update-check" show {stored_hash}:{path}`.
   - If `local == baseline` → operator never touched it → overwrite silently, **no backup**.
   - If `local != baseline` → the operator changed it, and **now ask the second question, because "changed" is two different situations:**
     - **`upstream == baseline`** (canonical never touched this file) → the local copy is **AHEAD**. **KEEP IT. Skip the overwrite entirely.** Report *"kept your newer version"*. This branch can only ever PREVENT a write, so it cannot introduce a new failure mode — and without it the command silently downgrades the file, reports success, and the operator must re-apply the same improvement on every sync forever.
     - **`upstream != baseline`** (both sides moved) → genuine divergence → **backup-on-divergence:** copy local to `vault/04 - backups/aios-update-{YYYY-MM-DD}/{flattened-path}.md` BEFORE overwrite.

       **SAY SO — a replaced file must never be reported as a plain success.** The backup is not a remedy: this command already argues, about `mcps/custom/_index.md`, that *"backups are never auto-restored, so the default outcome was silent loss of their own content."* That reasoning applies here verbatim, and hardest to the files an operator reads without opening — a rule removed from `CLAUDE.md` does not surface as a missing file or a broken command. It surfaces as **agents quietly behaving differently, weeks later, with no event to trace back to.**

       So the report for this branch names three things, always:

       1. **the file**, by path — not a count, not "some files"
       2. **the backup path** it was written to
       3. **where that kind of rule belongs instead**, when the file is `CLAUDE.md`: `USER.md` → `## Command personalizations` · `INTENT.md` (autonomy and boundaries) · `vault/00 - notes/context/declared/working_style.md`, which is read **in full at every Session Start** and is the home operators most often miss.

       For `CLAUDE.md` specifically, add one sentence of *why*, because without it the operator reasonably assumes a bug: **it is Tier-1 infrastructure and its value is being the same file for every operator** — one behavioural contract, improved once, inherited everywhere. A per-vault merge would institutionalise divergence, so the overwrite is the mechanism that keeps the contract shared rather than a lossy shortcut. If the rule they wrote is good for everyone, the route is a PR to canonical, not a local edit — say that too.

       _(Reported by an operator, 2026-09-09, from a live sync where three of their own hunks left `CLAUDE.md` and the run reported success. They proposed a conflict-free three-way merge; that was declined for the architectural reason above, and this is the half of the report that survived the decision.)_
   - If baseline unreachable (cross-repo hash or `stored_hash=initial`) → conservative fallback: backup.
2.7. **Dual-owned files MERGE, never overwrite** — `.gitignore` and `.claude-plugin/marketplace.json` (see their Tier-1 entries). **Skip the three-way backup for these** (the merge itself preserves operator content). For **`.gitignore`**: keep upstream's file (framework rules + the `AIOS-OPERATOR-IGNORES` marker) and append the operator's below-marker lines —
   ```bash
   SENT='AIOS-OPERATOR-IGNORES'
   CLONE="$HOME/aios/.aios-run/update-check"; T="$HOME/aios/.aios-run"; mkdir -p "$T"   # never /tmp: the sandbox blocks it (#316)
   # A group's status is its LAST command's, so `{ cat canonical; awk operator; }` succeeds
   # when `cat` fails — and `mv` then installs a .gitignore holding ONLY the operator's lines.
   # Refuse up front, and chain `cat` with `&&` so a late failure cannot reach the `mv` either.
   [ -r "$CLONE/.gitignore" ] || { echo "FATAL: canonical .gitignore unreadable at $CLONE/.gitignore (clone missing or partial) — the vault's .gitignore is untouched" >&2; exit 1; }
   if grep -qF "$SENT" "$HOME/aios/.gitignore"; then
     { cat "$CLONE/.gitignore" && awk -v s="$SENT" 'f{print} $0 ~ s {f=1}' "$HOME/aios/.gitignore"; } \
       > "$HOME/aios/.gitignore.new" && mv "$HOME/aios/.gitignore.new" "$HOME/aios/.gitignore"
   else
     # LEGACY local WITHOUT the marker (first update to the merge-aware version) → migrate SAFELY.
     # A plain overwrite here would DROP the operator's personal ignores (e.g. a private-reports rule
     # → financial data becomes committable) — the exact class this fix exists to prevent. So:
     #   1. BACK UP the old .gitignore (guarantee: nothing is lost even if the carry below misclassifies)
     #   2. CARRY the operator's personal lines below the new marker.
     bk="$HOME/aios/vault/04 - backups/aios-update-$(date +%F)"; mkdir -p "$bk"; cp "$HOME/aios/.gitignore" "$bk/.gitignore"
     # Real files, no process substitution (see § Backup-on-divergence for why).
     # The LOCAL side keeps the operator's ORDER: .gitignore is read last-match-wins, so a
     # `!exception` line must stay BELOW the pattern it excepts. A sorted set (`sort -u` +
     # `comm`) put `!private/public.txt` above `private/*` and the exception stopped working.
     LC_ALL=C tr -d '\r' < "$HOME/aios/.gitignore" > "$T/aios-gi-local"
     : > "$T/aios-gi-base"
     git -C "$CLONE" cat-file -e "{stored_hash}:.gitignore" 2>/dev/null \
       && git -C "$CLONE" show "{stored_hash}:.gitignore" 2>/dev/null | LC_ALL=C tr -d '\r' | sort -u > "$T/aios-gi-base"
     if [ -s "$T/aios-gi-base" ]; then
       # Baseline known → carry only what the operator ADDED since it.
       ops=$(grep -vxF -f "$T/aios-gi-base" "$T/aios-gi-local" | grep -vE '^[[:space:]]*(#|$)')
       note='# (auto-migrated from your previous .gitignore on the first merge-aware update — review/reorganize)'
     else
       # Baseline UNREACHABLE (cross-repo hash, stored_hash=initial, or the object is gone).
       # FAIL TOWARD NOISE: carry EVERY prior rule, never none. An over-carried .gitignore is
       # noisy and reviewable; a DROPPED private-data ignore silently makes secrets committable.
       # This is the branch where an empty `ops` used to be indistinguishable from "the operator
       # had no personal rules" — the same measurement/failure conflation the hash compares fix.
       ops=$(grep -vE '^[[:space:]]*(#|$)' "$HOME/aios/.gitignore")
       note='# (baseline unreachable — carried ALL prior rules verbatim; de-duplicate by hand)'
     fi
     { cat "$CLONE/.gitignore"
       [ -n "$ops" ] && printf '\n%s\n%s\n' "$note" "$ops"
     } > "$HOME/aios/.gitignore.new" && mv "$HOME/aios/.gitignore.new" "$HOME/aios/.gitignore"
     rm -f "${T:?}/aios-gi-base" "${T:?}/aios-gi-local"
     # Report: old .gitignore backed up to vault/04 - backups/…, and say WHICH carry path ran.
   fi
   ```
   For `marketplace.json`: apply the JSON union (its Tier-1 entry).
   For **`mcps/_index.md`** the rule is **KEEP LOCAL AND REPORT, never merge and never overwrite** — once the operator has written in it. A copy still equal to canonical's at the stored hash holds nothing of theirs, so it takes canonical's copy like any Tier-1 file (#485). A section-scoped splice was built and tested first and is deliberately *not* shipped: operators write wherever the point belongs — measured on a live vault, one addition sat in `## Bundling candidates` (which a splice carries) and another under `## Adding a new MCP` (which it silently dropped). Arbitrary prose in arbitrary sections has no mechanical merge, so the honest move is to protect the data and hand the human the delta:

   ```bash
   CLONE="$HOME/aios/.aios-run/update-check"; V="$HOME/aios"; F="mcps/_index.md"
   # CRLF-normalize, or a Windows checkout reports "diverged" on a file the
   # operator never touched — and the branch below then tells them to fold in a
   # diff that is entirely line endings. Probe the flag, never the platform (#143).
   # Probe files go in the vault's .aios-run/, beside the clone, never in it (#316).
   P="$HOME/aios/.aios-run"; mkdir -p "$P"
   SCR=(); printf 'x\r\n' > "$P/.scr-a"; printf 'x\n' > "$P/.scr-b"
   diff -q --strip-trailing-cr "$P/.scr-a" "$P/.scr-b" >/dev/null 2>&1 && SCR=(--strip-trailing-cr)
   rm -f "${P:?}/.scr-a" "${P:?}/.scr-b"
   if [ ! -f "$V/$F" ]; then cp "$CLONE/$F" "$V/$F"                      # first sync — just take it
   elif diff -q "${SCR[@]}" "$V/$F" "$CLONE/$F" >/dev/null 2>&1; then :  # identical — nothing to do
   else
     # Untouched since the last sync: the local copy equals canonical's at {stored_hash} (line
     # endings aside), so nothing of the operator's is in it and canonical's copy replaces it, as
     # any Tier-1 file's would (#485). An unreachable baseline, or a compare that did not finish
     # (diff exit 2), is not "untouched": it falls through to keep-and-report.
     : > "$P/.idx-base"
     git -C "$CLONE" cat-file -e "{stored_hash}:$F" 2>/dev/null \
       && git -C "$CLONE" show "{stored_hash}:$F" 2>/dev/null > "$P/.idx-base"
     if [ -s "$P/.idx-base" ] && diff -q "${SCR[@]}" "$V/$F" "$P/.idx-base" >/dev/null 2>&1; then
       cp "$CLONE/$F" "$V/$F"
       echo "mcps/_index.md: untouched since your last sync — took canonical's copy"
     else
       # DIVERGED. Never overwrite: this file is where CLAUDE.md § MCP Policy tells sessions to
       # record bundling candidates, so the local copy holds operator content by design.
       echo "mcps/_index.md diverged — KEPT YOUR VERSION. Canonical's changes, for you to fold in by hand:"
       diff "${SCR[@]}" "$V/$F" "$CLONE/$F" | sed 's/^/    /'
     fi
     rm -f "${P:?}/.idx-base"
   fi
   ```

   This trades an automatic canonical update for a guarantee that nothing of the operator's is lost, which is the right side of that trade for a registry file: a missed canonical row is visible in the diff above and costs a manual paste, while a silent overwrite of their rows is unrecoverable without going to `vault/04 - backups/` — and backups are never auto-restored. If canonical's guidance in this file ever needs to reach every operator regardless, that is a CHANGELOG action item, not a silent replace.

   These three never take the plain overwrite below.
3. **Overwrite** (every OTHER changed file) using the right tool:
   - `.md` files **inside** `vault/` → `mcp__obsidian__write_note` (keeps Obsidian graph consistent)
   - `.md` files **outside** `vault/` (root + `hooks/`, `mcps/`, `plugins/`, `skills/`, `agents/`, `templates/`) → `Bash cp` or `Write`
   - All other extensions (`.json`, `.css`, `.py`, `.sh`, `.plist`, `.yml`) → `Bash cp` (preserves file mode — load-bearing for executable scripts under `hooks/`)
   - New subdirectories that don't exist locally → `mkdir -p` first, then `cp`
   - New files in `agents/aios/{bundle}/` or other bundled subfolders → `cp` to the matching local path
4. **Files deleted upstream — remove what the operator never touched; ask, once, only about what they edited.** A path in Step 2's list that no longer exists in the clone was deleted by canonical. The old rule asked about each one with a default of *keep*, and keeping an untouched framework file is not neutral: when upstream **reorganises** a folder (a single `go/claude-api.md` split into a `go/claude-api/` directory, say), the kept file is the *stale* version sitting beside its replacement, where a session reading "look in `go/`" can pick up either — and Step 6.5 deliberately ignores vault-only files, so nothing ever cleans it up. Measured 2026-09-23: one refresh deleted five such files, so every operator was asked five questions whose default answer left outdated guidance in their skill. So the same three-way test as everywhere else decides:

   **First, a deleted `hooks/` file that something still runs (#330).** v0.8.24 removes the forwarding files v0.8.19 left at the old top-level `hooks/` paths. A scheduled job or a script of the operator's that still calls one would stop working with nothing to report it, so before the block below, name each caller and repoint or ask:

   ```bash
   CLONE="$HOME/aios/.aios-run/update-check"; V="$HOME/aios"; L="$HOME/aios/.aios-run/update-files"
   G="$HOME/aios/.aios-run/update-gone-hooks"; K="$HOME/aios/.aios-run/update-keep"; : > "$K"
   grep -E '^hooks/[^/]+$' "$L" | while IFS= read -r f; do [ -e "$CLONE/$f" ] || { [ -e "$V/$f" ] && printf '%s\n' "$f"; }; done > "$G"
   if [ -s "$G" ]; then
     python3 "$V/hooks/install/self-running.py" callers --vault "$V" --changed "$G" > "$G.callers" 2> "$G.err" \
       || { cp "$G" "$K"; echo "could not read every job and settings file ($(tail -1 "$G.err")): keeping them all"; }
     cat "$G.callers"
   fi
   ```

   Item 3 has already applied this update's `self-running.py`, which has `callers`; an older copy without it exits 2, and every file is kept.
   - **`called` lines** (`called<TAB>old path<TAB>new path<TAB>where`; `where` is a settings file, a launchd plist, a systemd unit, `crontab`, a Windows task, or a script followed by what runs it) → with the operator present, ask **once**, listing each: *"This update removes old hook paths that these still run: {where → old path}. Point each at its new path ({new path})? [yes/keep]"* **Recommended: yes**: a job left on the old path stops working when the file goes, and nothing reports it. On yes, change only each path, with the Edit tool (the crontab: `crontab -l > f` and stop if that fails, so an empty `f` is never installed; edit `f`; `crontab f`), then reload only a job file you changed: a launchd plist with `launchctl bootout gui/$(id -u) <plist>` and `launchctl bootstrap gui/$(id -u) <plist>`, a systemd unit with `systemctl --user daemon-reload`, a Windows task with `schtasks /Change /TN <task> /TR "<command>"`. A script a job runs is read again on its next run, so editing one needs no reload. Run the `callers` line again; a path still listed, or any **keep**, goes in `$K` (`printf '%s\n' <path> >> "$K"`).
   - **Nobody present**: repoint nothing. Every path with a `called` line goes in `$K`, and the report says *"Kept {N} old hook paths that {where} still runs; they keep working through their forwarding file. Run `/aios:update` with you here to point them at the new folders."*
   - A path in `$K` is skipped by the block below (`kept` lines), so its forwarding file stays.

   ```bash
   # Portable across bash and zsh. Paths come from Step 2's list (Tier-1 only, custom/ excluded).
   CLONE="$HOME/aios/.aios-run/update-check"; V="$HOME/aios"; S="{stored_hash}"
   _sha(){ if command -v shasum >/dev/null 2>&1; then shasum -a 256; elif command -v sha256sum >/dev/null 2>&1; then sha256sum; else return 1; fi; }
   _have_sha(){ command -v shasum >/dev/null 2>&1 || command -v sha256sum >/dev/null 2>&1; }
   h_file(){ [ -f "$1" ] || return 1; _have_sha || return 1
             local h; h=$(LC_ALL=C tr -d '\r' < "$1" | _sha | cut -d' ' -f1) && [ -n "$h" ] || return 1; printf '%s\n' "$h"; }
   h_git(){ git -C "$CLONE" cat-file -e "$1" 2>/dev/null || return 1; _have_sha || return 1
            local h; h=$(git -C "$CLONE" show "$1" 2>/dev/null | LC_ALL=C tr -d '\r' | _sha | cut -d' ' -f1) && [ -n "$h" ] || return 1; printf '%s\n' "$h"; }
   L="$HOME/aios/.aios-run/update-files"
   [ -f "$L" ] || { echo "FATAL: Step 2's saved list is missing. Run Step 2's block (it saves the list), then this step again." >&2; exit 1; }
   cat "$L" | while IFS= read -r f; do
     [ -n "$f" ] || continue
     [ -e "$CLONE/$f" ] && continue            # still in canonical — not a deletion
     grep -qxF "$f" "$HOME/aios/.aios-run/update-moves/olds" 2>/dev/null && continue   # a moved file you edited: Step 3.8 decides
     [ -e "$V/$f" ] || continue                # already gone locally
     grep -qxF "$f" "$HOME/aios/.aios-run/update-keep" 2>/dev/null && { echo "kept	$f"; continue; }   # still run by a job (above)
     LOCAL=$(h_file "$V/$f") || LOCAL=""; BASE=$(h_git "$S:$f") || BASE=""
     if [ -n "$BASE" ] && [ "$LOCAL" = "$BASE" ]; then
       rm -f "${V:?}/${f:?}" && echo "removed	$f"      # canonical's own file, never edited — take the deletion
     else
       echo "yours	$f"                        # edited, or no baseline to prove otherwise — keep, ask once
     fi
   done
   ```

   - **`removed`** lines → report them in one line (*"Removed {N} files canonical deleted — you had never edited them"*), and add each to the commit's path list in Step 7 (`aios-commit` records a deletion when given the path).
   - **`kept`** lines → already reported above; nothing to do.
   - **`yours`** lines → keep every one, and ask **once**, listing them: *"Canonical removed these, but your copy differs from the last version you synced (or there is no baseline to compare): {list}. Delete them too? [yes/keep]"* Default keep — this is the case the old rule was right about.
   - Do not remove directories, only files; an emptied directory is harmless and `git` does not track it.

### 3.8. Carry your edit across a move: asked once, never written unasked (#362)

This uses Step 2.6's lines. With none, skip it. Step 3 has already put canonical's version at each `new`. Step 3.4 left each pair's `old` alone. When `old` is a forwarding stub, the three-way compare backed your copy up before writing the stub.

- **Someone present, `carry` pairs:** **one question for the whole set**, per the protocol in `CHANGELOG.md`'s header. Name each pair, `old` → `new`, and show what your change does to canonical's `new`: `diff -u "$HOME/aios/.aios-run/update-moves/{n}/theirs" "$HOME/aios/.aios-run/update-moves/{n}/carry"`. Ask: *"Canonical moved these files, and you had changed them. Carry your changes to the new paths? [yes/no]"*
  - **Yes:** run the block with `ANSWER=yes`. It writes each carried `new` and removes an `old` canonical deleted. Report *"Carried your change from {old} to {new}"*, and add each written and removed path to Step 7's commit list.
  - **No:** `ANSWER=no`. Nothing is written. Report, for each pair: *"Your change to {old} no longer applies: canonical moved the file to {new}. Your copy and a patch of your change are in {backup}."*
- **Someone present, `conflict` or `gone` pairs:** nothing is merged into a live file, and no conflict markers are written into the vault. Run the block with `ANSWER=no`. It saves your copy and a patch. Report, for each pair: *"Your change to {old} doesn't apply cleanly to {new}, canonical's new version; it needs a hand. Your copy and the patch are in {backup}."* Then ask once whether to delete `old` when canonical deleted it (default keep), as Step 3.4 asks.
- **Nobody present** (the same test as Step 6.9): `ANSWER=hold`. Nothing is carried. Your copy and its patch are saved, and each pair goes into `~/aios/.aios-run/update-moved.json`. While that record exists, Step 7 keeps `hash=` where it is, and `/today` and `/close-day` show it in one line. The next run with someone present starts from the record, and the question above removes each pair's entry whatever the answer.

Only this command writes and removes the record. This block writes it from the pairs Step 2.6 checked in this run. `ANSWER=yes` and `ANSWER=no` answer every pair, so the file goes. The record sits where a session can write, so Step 2.6 treats it as a hint. On every read it checks each field again:
- `base` is a commit of the default branch;
- git still shows the move from `base` by the same rule;
- `old` and `new` are relative framework paths in Step 2's list;
- `saved` resolves, by real path, inside a dated `04 - backups/aios-update-*` folder.

An entry that fails is reported (`moved-record refused`) and dropped, never applied. An unreadable record is reported and removed. Neither is left holding `hash=`, so a planted file can't freeze updates.

```bash
ANSWER="{yes|no|hold}" python3 - <<'PY'
import difflib, json, os, sys, time
H = os.path.expanduser("~"); V = os.path.join(H, "aios"); R = os.path.join(V, ".aios-run")
M, MR, A = os.path.join(R, "update-moves"), os.path.join(R, "update-moved.json"), os.environ["ANSWER"]
if A not in ("yes", "no", "hold"):
    sys.exit("FATAL: ANSWER must be yes, no or hold")
B = os.path.join(V, "vault", "04 - backups", "aios-update-" + time.strftime("%Y-%m-%d"))
# The record is rebuilt from the pairs Step 2.6 checked in this run, never read back here.
moved = {}
def rel_ok(p):        # a relative path inside the vault, no '..', nothing under custom/
    parts = p.replace("\\", "/").split("/")
    return bool(p) and not os.path.isabs(p) and ".." not in parts and "custom" not in parts
def save(meta, k):      # your copy and a patch of your change, beside the other backups
    os.makedirs(B, exist_ok=True)
    flat = "moved__" + meta["old"].replace("/", "__")
    copy, patch = os.path.join(B, flat), os.path.join(B, flat + ".patch")
    ours = open(os.path.join(k, "ours"), "rb").read()
    open(copy, "wb").write(ours)
    base = open(os.path.join(k, "base"), "rb").read() if os.path.exists(os.path.join(k, "base")) else b""
    d = difflib.unified_diff(base.decode("utf-8", "replace").splitlines(True), ours.decode("utf-8", "replace").splitlines(True),
                             "a/" + meta["old"], "b/" + meta["old"])
    open(patch, "w", encoding="utf-8").write("".join(d))
    return copy, patch
for n in sorted(os.listdir(M) if os.path.isdir(M) else [], key=lambda x: (len(x), x)):
    k = os.path.join(M, n)
    if not os.path.isfile(os.path.join(k, "meta.json")):
        continue
    meta = json.load(open(os.path.join(k, "meta.json"), encoding="utf-8"))
    old, new, state = meta["old"], meta["new"], meta["state"]
    if not (rel_ok(old) and rel_ok(new)):
        print("refused\t%s\t%s\tnot a framework path pair" % (old, new)); continue
    if A == "hold":
        copy, patch = (meta["saved"], meta["saved"] + ".patch") if meta["saved"] else save(meta, k)
        moved[old] = {"old": old, "new": new, "base": meta["base"], "saved": copy}
        print("held\t%s\t%s\t%s" % (old, new, copy)); continue
    if A == "yes" and state == "carry":
        dst = os.path.join(V, new); os.makedirs(os.path.dirname(dst), exist_ok=True)
        open(dst, "wb").write(open(os.path.join(k, "carry"), "rb").read())
        print("carried\t%s\t%s" % (old, new))
        if not os.path.exists(os.path.join(R, "update-check", old)) and os.path.isfile(os.path.join(V, old)):
            os.remove(os.path.join(V, old)); print("removed\t%s" % old)
    else:
        copy, patch = save(meta, k)
        print("%s\t%s\t%s\t%s\t%s" % ("declined" if state == "carry" else state, old, new, copy, patch))
if moved:
    rec = {"moved": sorted(moved.values(), key=lambda e: e["old"]), "at": time.strftime("%Y-%m-%d %H:%M")}
    with open(MR + ".tmp", "w", encoding="utf-8") as fh:
        json.dump(rec, fh, indent=1)
    os.replace(MR + ".tmp", MR)
elif os.path.exists(MR):
    os.remove(MR)
PY
```

### 3.9. Sweep for split-residue directories — the prose rule needs a check behind it

> **This runs ONCE PER RUN, and it runs even when nothing changed.** It is deliberately *not* part of Step 3's per-file loop. The residue is damage left by a **past** run, so an operator whose vault is already current — zero changed Tier-1 files, the loop never entered — is exactly the operator most likely to be sitting on it and least likely to be cleaned. Scope it to the vault once, not to each file.

Step 3's word-splitting warning has shipped since 2026-07-27 and was still violated on 2026-08-12, leaving a 14-deep chain of empty directories in a vault root. That is the predictable outcome of a rule with nothing behind it: an instruction must be read and obeyed on *every* run, while a check runs whether anyone remembered. Worse, this residue is invisible to every other check — `git status` does not report empty directories **at all**, and Step 6.5's reconcile deliberately drops every vault-side `Only in` line. So it accumulates silently, exactly as the warning predicted, and the operator finds it months later wondering who created it.

```bash
# A residue dir is named like a JOINED FILE LIST and holds ZERO files, because only
# `mkdir` ever ran. Both conditions are required. The list is joined by a SPACE when a
# bash word-split it, and by a NEWLINE when zsh — the session shell — did not split at
# all (the shape the iteration note at the top of Step 3 documents). `find -print | read`
# would split a newline-named directory into fragments that match neither shape, so each
# directory is handed to a child shell whole, and a newline inside the name is printed as
# a literal `^J` so the report stays one line per directory. The removal happens HERE, on the
# name the shell holds, because a `^J`-printed name cannot be typed back into `rmdir`. No `{}`
# may appear inside this inner script: BSD find substitutes it even mid-argument.
# -H: ~/aios is often a symlink (setup makes one when the vault was cloned elsewhere), and without
# it find lists only the link itself, so this sweep silently checked nothing (#319).
find -H "$HOME/aios" -maxdepth 1 -type d ! -name '.*' -exec sh -c '
  d=$1; n=${d##*/}; NL=$(printf "\nx"); NL=${NL%x}
  case "$n" in
    *.[A-Za-z0-9]*" "*|*.[A-Za-z0-9]*"$NL"*)
      [ "$(find "$d" -type f | wc -l)" -eq 0 ] \
        && find "$d" -depth -type d -print0 | xargs -0 rmdir 2>/dev/null \
        && printf "%s\n" "$d" | awk -v j="^J" "NR>1{printf j} {printf \"%s\", \$0} END{print \"\"}" ;;
  esac' _ {} \;
```

**Both conditions are load-bearing, and the second is what makes this safe to automate.** A vault legitimately contains directories with spaces — `01 - calendar`, `00 - notes`, `02 - assets`, `03 - export`, `04 - backups` — so *"has a space"* alone would flag the entire vault. The extension-followed-by-space shape excludes all five (none contains a `.ext ` sequence), and the zero-files test means a directory holding anything real is never a candidate. Verified against a live vault plus a fixture reproducing the exact residue: **1 true positive, 0 false positives across 9 cases**, including a legitimately-empty space-named folder and an `ext+space` name that does hold files.

The block removes what it finds (each is empty by construction, so there is nothing to preserve) and prints one line per removed directory. Report them: *"Removed {N} stray empty directories from a previous run's unquoted path list."* If the sweep finds nothing, say nothing. **Never widen this to non-empty directories or to a bare space match** — at that point you are deleting an operator's folders on a name heuristic, which is far worse than the residue.

### 4. Auto-execute post-replace scripts

See § Post-replace auto-execution above. A step is due when its file is in **Step 2.1's list** (`~/aios/.aios-run/update-machine-files`), not only when Step 3 applied it: this computer may not have run what another computer applied. Read each rule's *"X updated"* as *"X in that list"*. Skip a file Step 2.4 held. Run each due step now, wait for it to finish, capture its output and report success or failure. Nobody present: run only what the execution-disclosure protocol lets run unattended, and record the rest as owed, so Step 7 leaves the machine record where it was.

### 5. Duplicate cleanup — OPT-IN only (`--cleanup`), report-first

**Does NOT run by default.** This was after-migration scaffolding (the 2026-05-23 restructure left duplicates between bundled folders and `custom/` + layer roots). Post-migration the structure is stable and duplicates don't recur, so running a *destructive* (backup-then-remove) scan on every sync is a standing risk (mis-removing an operator file) for a problem that no longer occurs.

- **Default (no flag):** skip entirely.
- **`/aios:update --cleanup`:** run the § Duplicate cleanup scan, but **report-first** — list every suspected duplicate (with the stale-vs-personalized verdict) and **ask the operator to confirm** before removing anything. Never auto-remove on the opt-in path either; the migration is over, so there's no longer a "just clean it" mandate that outweighs a confirm.

(Structural drift — files that *should* be present but aren't, or bundled files that diverged — is now caught by the Step 6.5 completeness reconcile, which is non-destructive. Cleanup is only for the narrow "duplicate of a bundled file sitting in the wrong place" case, which is a migration artifact.)

### 6. Tier 3 advisory flags

For each template that changed in step 3, compare its `## ` heading set to the operator's corresponding filled-in file. List missing sections without taking action. Same for the USER.md template.

### 6.5. Completeness reconcile (tracker-independent backstop) — ALWAYS runs

The tracker-diff (`stored..HEAD`, Step 2) is an optimization that assumes the stored hash honestly reflects what's in the vault. When it doesn't — a hand-edited tracker, or a prior run that advanced the tracker without fully applying — content that shipped *before* the over-claimed stored hash becomes an **ancestor** of stored and is permanently invisible to `diff stored..HEAD`. This step is the safety net: it compares the vault against the cloned canonical HEAD directly, so completeness never depends on the tracker being honest.

```bash
# Compare vault vs the fresh clone (which IS canonical HEAD) across Tier-1
# paths. The clone is already on disk.
#
# `diff -rq` emits TWO line shapes, and they need DIFFERENT handling:
#   "Files A and B differ"      → a framework file diverged           → DRIFT (pull)
#   "Only in <clone>/...: name" → framework file MISSING from vault   → DRIFT (pull)
#   "Only in <vault>/...: name" → operator/company/runtime EXTRA      → IGNORE (not in canonical; nothing to pull)
#
# So: DROP every vault-side "Only in" line wholesale (operator extras —
# custom/, company namespaces, .venv, __pycache__, auth, logs, .session —
# are never framework-drift-to-pull; an upstream DELETION is handled by
# Step 3.4, not here). Then drop runtime noise from what remains.
#
# NOTE the gotcha that bit the first version: `diff` writes "Only in DIR: name"
# with a COLON after the dir, so a `custom/` (slash) exclusion does NOT match
# "…/custom: name". Anchoring the drop on "^Only in $HOME/aios" sidesteps the
# whole slash-vs-colon problem — it filters by SIDE, not by token.
#
# ⚠️ The CLONE's prefix decides first. The clone lives at
# ~/aios/.aios-run/update-check, INSIDE the vault, so a clone-side line
# ("Only in $HOME/aios/.aios-run/update-check/…") starts with the vault's path
# too. A drop keyed on the vault prefix alone also drops every line saying a
# framework file is MISSING from the vault, and the reconcile reports clean over
# exactly the gap it exists to catch (#568). So each line is classified once: a
# clone-side line is kept, a vault-side line is dropped, anything else passes on.
# `awk` reads both paths from the environment (ENVIRON), never from `-v`, which
# would expand backslashes in them; `index(…)==1` is a fixed-string prefix test,
# for the same reason the earlier `grep -F` was.
#
# ⚠️ AND IT TAKES TWO PATTERNS, not one. GNU diffutils quotes a path containing a
# space — `Only in '/…/vault/00 - notes': name` — and every vault path contains
# one by design (`00 - notes`, `01 - calendar`). BSD diff on macOS does not quote,
# so a single unquoted pattern works on the authoring machine and drops nothing on
# Git for Windows, which ships GNU diffutils. The side test checks both forms for
# each side; fixed-string, because `$VAULT` is an interpolated path and a regex
# would read any `.` in a username as a wildcard. Reported with #141.
VAULT="$HOME/aios"; CLONE="$HOME/aios/.aios-run/update-check"

# ── CRLF: probe the flag, never assume the platform ──────────────────────────
# `diff -rq` returns a CONTENT verdict, and § Backup-on-divergence already
# states the invariant that every content comparison in this command strips
# `\r` first. The hash helpers honour it; these diff sites never did. On Git
# for Windows `core.autocrlf` checks the vault out as CRLF while the clone is
# LF, so EVERY framework file reads as drift. Measured on a live Windows vault
# 2026-09-16: 267 `Files … differ` lines of which 266 were false; normalized,
# 1 — and that one was real (a genuinely AHEAD file). The apply instruction
# below says to treat each such line like a Tier-1 file, so the false ones
# become 266 pointless overwrites plus a report telling the operator their
# tracker was over-claiming. The reconcile is also what Step 7 gates the
# tracker on, so on Windows it could never come back clean.
#
# `--strip-trailing-cr` is not universal and this repo has already traded a
# Windows bug for a macOS one by assuming a GNU-only flag (#143, `find
# -printf`). So PROBE it — build a known CRLF/LF pair and require the flag to
# actually equate them — rather than test the platform. An ARRAY, because an
# unquoted `$SCR` is the word-splitting shape Step 3 warns about.
SCR=()
# Probe files go in the vault's .aios-run/, beside the clone, never in it (#316).
P="$HOME/aios/.aios-run"; mkdir -p "$P"
printf 'x\r\n' > "$P/.scr-crlf"; printf 'x\n' > "$P/.scr-lf"
diff -q --strip-trailing-cr "$P/.scr-crlf" "$P/.scr-lf" >/dev/null 2>&1 \
  && SCR=(--strip-trailing-cr)
rm -f "${P:?}/.scr-crlf" "${P:?}/.scr-lf"
# A diff without the flag predates CRLF checkouts being a concern, so on such a
# platform the unnormalized compare IS the correct one and the run proceeds.
# The one combination that cannot be true is Windows AND no flag — say so
# rather than emitting a drift list nobody should act on.
case "$OSTYPE" in msys*|cygwin*|win*)
  [ ${#SCR[@]} -gt 0 ] || echo "WARNING: diff has no --strip-trailing-cr on Windows — every line below may be a CRLF artifact. Do NOT mass-apply; re-verify by content hash first." >&2 ;;
esac

# ── PRECONDITION, NOT OPTIONAL: a missing clone must never read as "clean" ──
# `diff -rq` on a nonexistent directory writes to stderr, which the `2>/dev/null`
# below swallows — so every comparison silently produces NOTHING, the filter chain
# emits zero lines, and this reconcile reports "0 drift" having examined nothing.
# It would then advance the tracker on the strength of a check that never ran.
#
# Not hypothetical — it happened. A failed clone, a partial clone, or a cleanup that
# ran too early all present identically to a clean vault. Assert, then compare.
#
# ⚠️ Do NOT "modernize" the literal clone path into `${TMPDIR:-/tmp}`. That looks more
# portable and is strictly worse here: `$TMPDIR` is **not stable across tool calls** in a
# sandboxed harness (a sandboxed call resolves a different $TMPDIR than an un-sandboxed one),
# so the clone written in Step 1 becomes invisible in this step while the path expression
# still reads fine — which is exactly how this reconcile once reported "0 drift" having
# compared nothing. `~/aios/.aios-run/update-check` is the same path in every call, sandboxed
# or not, and only the operator can write there.
if [ ! -d "$CLONE/plugins" ] || [ ! -d "$CLONE/agents" ]; then
  echo "FATAL: clone not found at $CLONE — the reconcile cannot run." >&2
  echo "Re-clone (Step 1), then re-run the reconcile." >&2
  echo "Do NOT advance the tracker: an empty drift list here proves nothing." >&2
  exit 1
fi

# ── Layer dirs: DERIVE and ASSERT at top level, BEFORE anything is printed ──────
# ⚠️ This block used to live INSIDE the `{ … } | grep …` group below, and there it could
# refuse but not stop. A pipeline stage is a SUBSHELL, so the assertion's `exit 1`
# ended only that subshell; it also ran AFTER the diff loop, so the lines it existed
# to suppress had already gone down the pipe; and the pipeline's status is the last
# `grep`'s. Measured 2026-09-22 by simulating the #141 condition (every derived name
# with a trailing `/`): exit 0, 63 drift lines, 25 of them the operator's own
# declared/observed context — plus `.git/config` — with the FATAL on stderr only, so
# with stderr discarded it read as ordinary drift to apply. Step 2 never had this
# flaw because its assertion runs at top level, before its `git diff`. Same shape here.
#
# Derived from the clone, minus the same Tier-0 denylist Step 2 uses. Hardcoding this
# list is what let a whole bundled folder go missing with nothing to notice: a
# directory canonical has and the vault does not is invisible to `git diff` (nothing
# DIFFERS — it is simply absent), so this reconcile is the ONLY thing that can catch
# it, and only if it enumerates reality. `find`, never `ls` — see Step 2 and #141.
TIER0_DENY="tests .github vault .git .gitattributes"
EXCLUDED=""
RDIRS=()
# ⚠️ `pth`, NEVER `path`. The session's shell is zsh, where `path` is an ARRAY TIED
# to $PATH: every `read -r path` replaces the command search path with a filename.
# The loop body is all builtins, so it still works — then `git` / `diff` / `find`
# are simply not found, their empty output reads as "nothing changed" / "0 drift",
# and the run reports success having compared nothing. Bash has no such tie, which
# is why every bash-run test passed. The same goes for zsh's other special names:
# fpath, cdpath, manpath, module_path, status, argv. `tests/update-zsh-path.test.sh`
# runs these blocks under zsh and lints the names.
while IFS= read -r pth; do
  [ -n "$pth" ] || continue
  p="${pth##*/}"
  case " $TIER0_DENY " in *" $p "*) EXCLUDED="$EXCLUDED $p"; continue ;; esac
  RDIRS+=("$p")
done <<EOF
$(find "$CLONE" -maxdepth 1 -mindepth 1 -type d)
EOF
for guard in tests .github vault; do
  case " $EXCLUDED " in
    *" $guard "*) : ;;
    *) echo "FATAL: the reconcile's Tier-0 denylist never excluded '$guard' —" >&2
       echo "  its output would describe operator content as framework drift. Nothing was" >&2
       echo "  compared, nothing is to be applied, and the tracker must NOT advance. See #141." >&2
       exit 1 ;;
  esac
done
if [ "${#RDIRS[@]}" -lt 3 ]; then
  echo "FATAL: reconciled only ${#RDIRS[@]} layer dir(s) — an empty reconcile proves nothing." >&2
  exit 1
fi

# ── The tools this step runs must still RESOLVE ─────────────────────────────────
# An empty result from a command that was never found is indistinguishable from a
# clean one — and the reconcile below discards diff's stderr. So a lost PATH (above)
# or a missing tool REFUSES here instead of reporting success.
for tool in diff find grep basename; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "FATAL: '$tool' is not on PATH (PATH='$PATH') — nothing was compared." >&2
    echo "  An empty result here would look like 'no changes'. Do NOT advance the tracker." >&2
    exit 1; }
done

# EXIT STATUS, which now means something: 1 = the reconcile REFUSED (FATAL on stderr,
# nothing on stdout); 0 = it RAN, and stdout is the drift list — empty when clean. The
# `|| true` below exists because the final `grep -v` exits 1 whenever it has nothing to
# print, which used to make a clean reconcile and a refused one exit identically.
{
  # Root docs — GENERIC: every *.md at the canonical root (+ the non-md root infra files), so a
  # newly-added root doc can NEVER be silently missed by a stale hardcoded list. (This is the fix
  # for the class where AGENTS.md / EXTENSION-MAP.md / LICENSE-AUDIT.md shipped to canonical but
  # never reached vaults — they weren't in the enumerated list, and the reconcile used the SAME
  # list, so the backstop shared the primary's blind spot.) A bare `diff -rq file file` on a file
  # MISSING from the vault only errors to stderr — it does NOT flag the gap — so test existence
  # explicitly and emit an "Only in $CLONE" line when the root doc is absent.
  # EXCLUDE Tier-2 operator files (USER.md, INTENT.md — the denylist): canonical ships them as
  # EXAMPLE-ONLY templates, the operator's vault copies are their filled-in personal files, so they
  # ALWAYS "differ" — flagging them here would drive the apply to overwrite operator data with the
  # template. Never reconcile them. (HISTORY-PRE-*.md are archival, also skipped.)
  # NOTE: .gitignore is DUAL-OWNED (merged in Step 2.7, not reconciled here) — else the operator's
  # below-marker lines would flag as perpetual "drift" every run. marketplace.json (dual-owned too)
  # is filtered out below. Both are handled by the merge rule, never a reconcile overwrite.
  # `find`, not `ls` — same reason as Step 2. A root *.md gets no classify suffix
  # from `ls -F`, so this particular loop survived Windows; deriving names from a
  # presentation tool is still the habit that produced #141, and one surviving
  # instance is how the habit comes back.
  for p in $(find "$CLONE" -maxdepth 1 -type f -name '*.md' -exec basename {} \; 2>/dev/null \
             | grep -vE '^(HISTORY-PRE-.*|USER\.md|INTENT\.md)$') LICENSE NOTICE; do
    if [ ! -e "$VAULT/$p" ]; then echo "Only in $CLONE: $p"
    else diff -q "${SCR[@]}" "$VAULT/$p" "$CLONE/$p" 2>/dev/null; fi
  done
  # Layer dirs — derived and asserted ABOVE this group (see the note there); here they are
  # only compared. diff -rq surfaces both "Files … differ" and dir-side "Only in …" lines.
  # A layer dir MISSING from the vault makes `diff -rq` write to stderr only (exit 2) — swallowed
  # by the redirect and by the trailing `|| true` — so the one case this reconcile exists to catch
  # produced an empty list. Emit it in the shape the root-file loop already uses.
  for p in "${RDIRS[@]}"; do
    if [ ! -d "$VAULT/$p" ]; then echo "Only in $CLONE: $p"; else diff -rq "${SCR[@]}" "$VAULT/$p" "$CLONE/$p" 2>/dev/null; fi
  done
  # vault/.obsidian is the one Tier-1 path under the otherwise Tier-2 vault/ tree.
  if [ -d "$CLONE/vault/.obsidian" ]; then
    if [ ! -d "$VAULT/vault/.obsidian" ]; then echo "Only in $CLONE/vault: .obsidian"
    else diff -rq "${SCR[@]}" "$VAULT/vault/.obsidian" "$CLONE/vault/.obsidian" 2>/dev/null; fi
  fi
} \
  | C="$CLONE" V="$VAULT" awk 'BEGIN{c="Only in " ENVIRON["C"]; cq="Only in \047" ENVIRON["C"]; v="Only in " ENVIRON["V"]; vq="Only in \047" ENVIRON["V"]} index($0,c)==1 || index($0,cq)==1 {print; next} index($0,v)==1 || index($0,vq)==1 {next} {print}' \
  | grep -vE "/custom(/|: )" \
  | grep -vE "(/|: )(\.venv|__pycache__|node_modules|auth|\.DS_Store)(/|$)" \
  | grep -vE "\.(log|pyc)$|(/|: )[^/ ']*oauth[^/ ']*\.json( |'|$)|\.egg-info(/|: | |'|$)|\.session( |'|$)" \
  | grep -vE "(/|: )\.gitignore( |'|$)|(/|: )marketplace\.json( |'|$)|mcps/_index\.md( |'|$)" || true   # dual-owned — merged in Step 2.7, never plain-reconciled
# ⚠️ ANCHORED, never bare substrings. A bare `oauth` also matched `skills/anthropic/doc-coauthoring/`
# (co-OAUTH-oring) and `mcps/…/oauth.json.template` — two framework files whose drift the reconcile
# then never reported, and it advanced the tracker over them. The runtime files these filters exist
# for are `*oauth*.json` (the .gitignore pattern), `*.egg-info`, `*.session`, and the three
# dual-owned names — each matched as a whole path element, not as letters inside another name.
# A name ends at a space, a closing quote (GNU diff quotes paths that contain a space) or the
# end of the line. Framework file names carry no spaces, so a space is a safe terminator here.
# `/custom(/|: )` drops the operator namespace in BOTH line shapes — a
# `Files …/custom/_index.md … differ` (framework ships a custom/_index.md SEED;
# the operator's customized copy is Tier-2 denylist, never overwritten) AND any
# `Only in …/custom: name`. The vault-side `Only in $VAULT` drop already covers
# company namespaces (<company>/ folders aren't in canonical, so they only ever
# appear as vault-side extras, never as Files-differ).
# Whatever remains = genuine framework drift: differing framework files +
# framework files/dirs present in the clone but missing from the vault.
#
# COROLLARY (why Step 3 has a shell-safety note): dropping every vault-side
# "Only in" line is CORRECT — operator extras are never framework-drift-to-pull
# — but it also means this reconcile can NEVER see junk the sync itself created
# in the vault (e.g. a stray newline-named directory from a non-word-splitting
# `for f in $LIST`). Malformed output of this command is structurally invisible
# to its own backstop, so that class must be PREVENTED at the write site, not
# detected here. See the iteration note at the top of Step 3.
```

**A file held in Step 3 is not drift to recover.** Skip every path in the hold record (`~/aios/.aios-run/update-held.json`, its `held` list; Step 2.4) and report it as held, never as recovered: recovering it here would apply, unasked, exactly what Step 3 held back.

For each genuine framework drift surfaced (a Tier-1 file that **differs**, or a bundled file/dir present in the clone but **missing** from the vault — i.e. a `Files … differ` line or a clone-side `Only in …/.aios-run/update-check/…` line):
- Apply it exactly like a Step-3 Tier-1 file (three-way backup decision, then overwrite/add; CRLF-normalize the compare).
- Sync any recovered command file to the plugin pipeline (marketplace + cache).
- **Report it loudly** — this drift means the tracker was lying; name the files recovered so the operator knows a gap self-healed.

CRLF-normalize when comparing file *contents* (`LC_ALL=C tr -d '\r'`) per the § Backup-on-divergence CRLF note. **Vault-side `Only in` lines are dropped wholesale** — operator extensions (`custom/`), company namespaces (`<company>/`), and runtime (`.venv/`, `__pycache__/`, `*.log`, OAuth/auth caches, `.session`) live only in the vault, are never in canonical, and are never framework-drift-to-pull. (An upstream *deletion* — a file the vault has that canonical removed — is handled by Step 3.4 — removed when you never edited it, asked about once when you did — not here.) Filtering by **side**, not by token, is what makes this robust — `diff` writes `Only in DIR: name` with a colon, so token patterns like `custom/` silently miss `…/custom: name`. The clone's prefix is tested **first**: the clone lives inside the vault (`~/aios/.aios-run/update-check`), so a line about a file missing from the vault also starts with the vault's path, and a drop by the vault prefix alone hides it (#568).

### 6.8. Run-folder trust: read-only, said once, never written

```bash
python3 "$HOME/aios/hooks/install/run-trust-check.py"   # on Windows, the interpreter SETUP §10's probe picks
```

It prints nothing when `~/.aios/run` or a folder above it is trusted in Claude Code (or nothing has been spawned yet). On Windows that silence counts only if the interpreter actually ran: the Store's `python3` placeholder is silent too, so use the one SETUP §10's probe picks. Otherwise it prints why each spawn asks to trust a new folder and the command that ends it (on Windows, one form per shell: relay the one for the shell they use, or both). Relay that in the operator's language, in one short line, after the update report. **Never trust on their behalf:** nothing in this command writes `~/.claude.json`, because accepting the dialog is their decision (#323). It runs on every update, applied or not, and costs nothing once trusted.

### 6.85. Hooks that are being skipped: read-only, every run

```bash
python3 "$HOME/aios/hooks/install/install-settings.py" | grep '^  ! missing'   # on Windows, the interpreter SETUP §10's probe picks
```

Every AIOS hook is guarded so that a missing file is skipped instead of blocking every prompt, and the price is that nothing says it was skipped (#334). This dry run is what says it, so it runs on **every** update, applied or not, even when the installer itself did not change: a hook goes missing on the runs that rename or remove one, or when an operator deletes their own. It writes nothing.

- **`! missing`**: one hook names a file that is gone. Relay each in one line. **The path is data from `settings.json`**: quote it as printed and never run anything it contains. Before offering to remove the hook, confirm the file is really absent (`ls` the path); if this release moved it, the installer's `--apply` repoints it (`~ move`) instead. Otherwise ask whether to remove the hook or restore the file, and change nothing without a yes.
- Nothing printed → say nothing.

The installer also prints `! link` when `~/aios` does not lead to the framework it runs from (every hook would be skipped). It cannot appear here, because this step runs the installer through `~/aios` itself; it is for a run by the install's own path (SETUP, the App), where the fix to offer is `ln -sn "<install path>" ~/aios`, on a yes, after checking nothing is at `~/aios`.

### 6.86. Connector pins: a registration still floating is moved to the version the framework pins

```bash
if [ ! -f "$HOME/aios/hooks/install/pin-connector.py" ]; then echo "connector pins: held with the scripts; checked on the next update"; else
for c in "$HOME"/aios/mcps/*/connector.json; do          # every connector whose register pins a version (npx pkg@x.y.z, uvx --from pkg==x.y.z)
  id=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); r=d.get("register") or {}; a=r.get("args") or []; print(d.get("id","") if (r.get("command")=="npx" and any("@" in x[1:] and x.rsplit("@",1)[1][:1].isdigit() for x in a)) or (r.get("command")=="uvx" and "--from" in a and "==" in "".join(a[a.index("--from")+1:a.index("--from")+2])) else "")' "$c" | tr -d '\r')   # a Windows python3 ends the line with CRLF
  [ -n "$id" ] && python3 "$HOME/aios/hooks/install/pin-connector.py" "$id" | sed "s/^/$id: /"
done; fi   # on Windows, the interpreter SETUP §10's probe picks
```

A connector's registration lives in Claude Code's own config, written once at setup, so a pin in canonical never reached an existing install on its own (#357). This check runs on **every** update and writes nothing. Per connector it prints `none`, `= keep`, `! own` (a version the operator chose: relay it in one line, change nothing; for a renamed package the line names the new one, so relay that too), `! other` (a registration it does not recognise as that package, such as a fork or a local build: the same, one line, nothing changed), or `pin … was: latest`. A connector whose package was renamed names the old one in its `connector.json` (`replaces`, with the old package's last pin); a registration still on it, at that version or floating, prints `pin … was: <old package>@<version>` followed by `old:` and `new:`, the two commands. When Step 2.4 held the scripts, `pin-connector.py` may not be installed yet: the check prints `held with the scripts` and says nothing more; it runs on the next update.

- **`pin` lines, someone present**: the move re-registers the connector through `claude mcp` (`~/.claude.json`, or the vault's `.mcp.json`), keeping its scope, every other argument and its environment. Disclose it under the execution-disclosure protocol in `CHANGELOG.md`'s header (name the connector, the version it moves to and from, the file it writes; for a renamed package, show the `old:` and `new:` commands as printed) and recommend yes on what declining costs: the connector keeps running whatever its registry publishes next, or, for a renamed package, stays on a package that gets no further releases. On a yes, run `pin-connector.py <id> --apply` and relay its one result line. A session that is already connected keeps the old server until it restarts; say so last.
- **`pin` lines, nobody present**: change nothing. The next run with the operator present offers it again, because this check runs every time.
- A pin **bump** (canonical moving from one pinned version to the next) is its release's CHANGELOG action: `pin-connector.py <id> --from <previous pin> --apply`, so the old pin is moved and any other version stays the operator's. A renamed package needs no such action: `replaces` is read on every update.
### 6.87. The vault's backup remote is declared before this run pushes (#371)

The vault's pre-push hook sends vault history only to the URL in `git config aios.vaultRemote`, and refuses every other push that carries it, `origin` included: on a fresh clone `origin` is the public framework, and on a vault installed from a fork it is the operator's own public fork. A vault set up before the hook existed has nothing declared, so Step 7's push would be refused. This step runs first:

```bash
V="$HOME/aios"; g(){ git -C "$V" "$@"; }
if [ -z "$(g config --get aios.vaultRemote)" ] && [ -n "$(g remote)" ]; then
  b=$(g symbolic-ref --short -q HEAD)
  # The remote a bare `git push` uses (aios-commit's), in git's own order: pushRemote, pushDefault, the branch's remote.
  r=$(g config "branch.$b.pushRemote" || g config remote.pushDefault || g config "branch.$b.remote" || { [ "$(g remote | wc -l | tr -d ' ')" -eq 1 ] && g remote; } || echo origin)
  u=$(g remote get-url --push "$r" 2>/dev/null)
  shown=$(printf '%s' "$u" | sed -E 's#^([a-z+]+://)[^@/]+@#\1<redacted>@#')   # never print a token-bearing URL
  # owner/repo from any https://, ssh:// or scp-style URL; an SSH host ALIAS (git@github-work:me/vault,
  # the usual multi-account setup) is resolved with `ssh -G`, which reads ~/.ssh/config and connects to nothing.
  host=$(printf '%s' "$u" | sed -nE 's#^https://([^/]+)/.*#\1#p; s#^ssh://([^@/]+@)?([^:/]+)[:/].*#\2#p; s#^[^@/:]+@([^:/]+):.*#\1#p')
  rp=$(printf '%s' "$u" | sed -E 's#^(https://[^/]+/|ssh://[^/]+/|[^@/:]+@[^:/]+:)##; s#/+$##; s#\.git$##')   # never `path`: zsh ties it to $PATH
  real="$host"; case "$u" in https://*) ;; *) command -v ssh >/dev/null 2>&1 && real=$(ssh -G "$host" 2>/dev/null | awk '/^hostname /{print $2; exit}'); [ -n "$real" ] || real="$host" ;; esac
  slug=""; case "$real" in github.com|ssh.github.com) case "$rp" in */*/*|*" "*) ;; */*) slug="$rp" ;; esac ;; esac
  priv=""; [ -n "$slug" ] && command -v gh >/dev/null 2>&1 && priv=$(gh api "repos/$slug" -q .private 2>/dev/null)
  case "$priv" in true|false) ;; *) priv="" ;; esac   # gh that cannot answer prints its error on stdout: that is unknown, never an answer
  echo "vault-remote: undeclared ($r = $shown; private: ${priv:-unknown})"
fi
```

- **Nothing printed** → already declared, or no remote at all (nothing is pushed). Say nothing.
- **The URL is a The-AIOS framework repository** → never declare it. Say once: *"Your vault's push remote is the public AIOS framework repo, so nothing is pushed until it has a private one: say **set up my vault backup**."*
- **`private: true`** → it is the operator's private repository on GitHub: declare it **by the remote's name**, so the URL (which may carry a token) never passes through the conversation: `git -C "$HOME/aios" config aios.vaultRemote "$(git -C "$HOME/aios" remote get-url --push <the remote named>)"`, and say one line: *"Your vault's backup remote is now declared (`<url>`); vault history goes there and nowhere else."*
- **`private: false`** → never declare a public repository. Say once: *"Your vault's backup `<url>` is a public repository; pushes now wait until you make it private (its Settings → Change visibility) or say **set up my vault backup**."*
- **`private: unknown`** (not GitHub, or `gh` cannot answer, e.g. the repository belongs to a GitHub account other than the one `gh` is signed in as): **someone present** → ask once, plainly: *"Is `<url>` a private repository of yours? Your vault's history will be pushed there and nowhere else."* Declare it on a yes, by the remote's name as above. **Nobody present** → change nothing; Step 7's push is refused by the hook and the commit waits on this machine, and the next run with the operator present asks.
### 6.88. Paired surfaces: does this release need a newer App or Glass? (#438)

```bash
if [ -f "$HOME/aios/hooks/pipeline/changelog-pairs.py" ]; then python3 "$HOME/aios/hooks/pipeline/changelog-pairs.py" check   # on Windows, the interpreter SETUP §10's probe picks
else echo "pairs: held with the scripts; checked on the next update"; fi
```

A release's CHANGELOG entry can carry one `pairs:` line under its `hash:` line, naming the App and Glass versions it was released with (`` `pairs: aios-app ≥ 0.18.1 · aios-glass ≥ 0.5.19` ``). This reads the newest one that applies to what this run synced, and compares it with each surface's own announcement (`~/.aios/surfaces/<surface>.json`). It writes nothing.

- **`pairs: none`**, `held with the scripts`, or every line `ok` → say nothing.
- **`… is older than the … this release pairs with: update it`** → one line in the summary, and the same in the Action required you relay: *"This release pairs with {surface} {version}; yours is {have}. Take its update when it is offered."* Never update a surface from here: the App and Glass update themselves.
- **`… not running here; this release expects ≥ …`** → only if the operator uses that surface (they have said so, or its folder exists): one line naming the version. Otherwise say nothing.
- An invalid `pairs:` line is read as absent, never guessed; the script logs it.

### 6.9. The star ask — applied runs only, asked once, never again either way

**Runs ONLY when this sync actually applied something.** If zero Tier-1 files changed and the reconcile was clean, skip this step entirely and say nothing. *"Already up to date — by the way, star us"* is asking to be paid for nothing, and it is the difference between a request and a nag.

**Runs ONLY once the operator has actually used AIOS.** The check itself withholds the verdict until the vault is at least 7 days old (`AIOS_STAR_MIN_DAYS`, dated from the tracker's first commit). Nothing to do here — it is enforced inside `hooks/pipeline/aios-star-check` so every caller agrees — but it is why a fresh install never sees this step. Asking on day one asks someone to vouch publicly for software they have not used, which is the same objection as asking on a no-op sync.

**Runs ONLY when a human is in the loop.** `/aios:update` auto-fires from `/today` and `/close-day`, and those run in scheduled routines with nobody present. A prompt nobody sees cannot be answered, and **silence must never read as yes.** If this run was auto-fired, or you are executing in a routine / cron / bridge context, skip the step and set `AIOS_STAR_ASK=never` so the check itself agrees with you.

```bash
# Verdict only — this never prompts and never writes. See hooks/pipeline/aios-star-check.
eval "$(bash "$HOME/aios/hooks/pipeline/aios-star-check" --surface cli)"   # sets verdict= repos= reason= (and urls= for link)
```

Act on `$verdict`, and on **nothing else**:

- **`starred`** · **`declined`** · **`unknown`** → **say nothing at all.** Not a note, not a "we checked" line. `unknown` means the check could not complete (no network, rate-limited, tracker unreadable, or no `gh` when a link was already shown or the vault is too young) and it is deliberately indistinguishable from `starred` in behaviour: nagging someone who already starred tells them the software does not notice what they did.
- **`unstarred`** → show the ask **once**, naming every repo in `$repos`:

```
⭐ One ask — and whatever you answer, never again.

AIOS is free and open source. If it has been useful, a star helps other
people find it. Costs you nothing, takes effect right here.

Star the AIOS repos you're using?
  {one line per repo in $repos, each with what it is to this operator}

  [y] yes   [n] no thanks — and don't ask again
```

- **`link`** → `gh` is not installed or not signed in, so the star state cannot be read. Show the links **once**, in the same words without the `[y]/[n]`: *"AIOS is free and open source. If it has been useful, a star helps other people find it:"* then one line per repo with its URL from `$urls`, its own repo first. Then run `bash "$HOME/aios/hooks/pipeline/aios-star-check" --shown`, so they are never shown again. Star nothing yourself.

**Name every repo.** *"the AIOS repositories"* is real consent but underspecified — stars land on a public profile, and the operator is entitled to know which ones before they appear there. It costs one line and makes the ask unimpeachable.

On the answer:

- **yes** → `bash "$HOME/aios/hooks/pipeline/aios-star-check" --star $repos`. It prints `starred=<repo>` / `failed=<repo>:<code>` per repo and exits non-zero if any failed. **Report exactly what it reports.** If two of three succeeded, say which one didn't — never print a blanket "starred!" over a failure. A receipt for something that did not happen is the one output this framework cannot ship. No state is recorded on success: the API is authoritative and re-checkable, so the next run reads `starred` on its own.
- **no** → `bash "$HOME/aios/hooks/pipeline/aios-star-check" --decline`. Terminal, forever, on every machine this operator owns.
- **no answer** → do nothing and record nothing. Silence is not a decline; it just is not a yes. It may surface again on a later applied update, which is the deliberately conservative choice — recording a refusal the operator never gave is worse than one extra ask months later.

**Never star anything without an explicit yes.** GitHub's Acceptable Use Policies §4 name *"automated starring"* verbatim as rank abuse, enforced at org level. Beyond the policy: a star is a public act on the operator's profile, and an agent taking an unmandated public action in a user's name is precisely the failure this whole framework argues against. There is nothing to gain by removing the keystroke — the keystroke is the only thing that makes the star worth having.

### 7. Advance tracker (only on a clean, fully-applied run) and clean up

**If Step 0.5 lowered the defenses for this update, the last thing this step does, whatever the outcome above, is `python3 ~/aios/hooks/install/defenses.py --update-restore`, and the report says *"Defenses back to Raised."*** A failed or stopped run does the same before it reports.

**Delete any `ref=` line on this run regardless of the outcome below** — the run synced the default branch, so the vault is no longer testing another one (§ Tracker file). **Only write `hash=` to the new HEAD if ALL are true**: (a) every Step-3 apply + Step-4 auto-exec succeeded, (b) the Step-6.5 reconcile came back clean (no remaining framework drift), and (c) **nothing is held**: `~/aios/.aios-run/update-held.json` does not exist (Step 2.4 removes it on a Yes once everything is applied, and when nothing that runs by itself changed). The file is the test, not `self-running.py held`, because on the bootstrap run that script is itself held and not installed: a held script is content this vault does not have yet, exactly like a failed apply, so the next run must still see it as new; and (d) **no moved-file edit is waiting**: `~/aios/.aios-run/update-moved.json` does not exist (Step 3.8 removes it once every pair in it is answered; Step 2.6 drops a record or an entry that fails its checks, so a planted record never holds). If either failed, leave `hash=` at its current value and report what's incomplete — a stale hash is recoverable (next run re-pulls); an over-advanced one orphans content (the failure we're guarding against). **`synced={today}` is stamped on any run whose reconcile came back clean, applied or not** (§ Tracker file) — it records that the vault was verified, which is true whether or not upstream had moved. So a failed apply advances neither; a clean no-op advances only `synced=`; a clean applied run advances both.

**The machine record (§ The machine record) advances on its own condition, not `hash=`'s.** Write it to HEAD when every step Step 4 found due on this computer ran, was already satisfied, or was declined by the operator, and nothing is held (`update-held.json` absent). A decline counts: the protocol asks again when that script next changes, never sooner. Do not write it when a due step failed, or was left owed because nobody was present. The next run then lists it again, and `freshness-probe.sh` keeps reporting this computer as behind until someone is present. On a run whose Step 3 apply failed, the record does not move either: the steps it gates read files that did not land.

```bash
printf 'hash=%s\nat=%s\n' "$(git -C "$HOME/aios/.aios-run/update-check" rev-parse HEAD)" "$(date +%F)" > "$HOME/aios/.aios-run/update-machine.tmp" \
  && mv "$HOME/aios/.aios-run/update-machine.tmp" "$HOME/aios/.aios-run/update-machine"
```

**Then commit the framework-sync to the vault repo — the atomic apply→advance→commit that leaves the vault clean and pushable.** Without this, the vault sits *applied-but-uncommitted* after every update: un-pushable, and drifting from canonical for anyone who pulls the vault (e.g. a teammate on plain `git pull`). Commit **exactly the Tier-1 paths this run applied** (from Steps 3 + 6.5, plus `plugins/aios/commands/update.md` when Step 2.5 applied it, held or not: it is on disk either way, and left out it stays modified and uncommitted until a later release changes it again) plus `.aios-update`, via `aios-commit` — scoped, so the operator's in-flight vault *content* is untouched, and `aios-commit`'s plumbing bypasses the pre-commit guard by design:
```bash
# Carry canonical's exec bit. With core.fileMode=false (the Git for Windows default) git cannot
# see it, so every NEW script lands as 100644 and a Linux/macOS clone of this vault gets hooks
# that do not run. Name each canonical-755 path the vault does not already store as 755.
EXEC=()
if [ "$(git -C ~/aios config --bool core.fileMode)" = false ]; then
  while IFS= read -r p; do
    case "$p" in tests/*|.github/*|vault/*|*/custom/*) continue ;; esac  # Tier 0 / operator-owned
    [ -f "$HOME/aios/$p" ] || continue                                 # not synced
    case "$(git -C ~/aios ls-tree HEAD -- "$p")" in 100755*) continue ;; esac
    # --exec stages the file's whole content, so only a file whose content already matches
    # canonical (line endings aside) may ride along. One the operator kept AHEAD stays out: its
    # mode is fixed the day it is synced, never by committing their edits under a framework label.
    [ "$(LC_ALL=C tr -d '\r' < "$HOME/aios/$p" | shasum -a 256)" = \
      "$(LC_ALL=C tr -d '\r' < "$HOME/aios/.aios-run/update-check/$p" | shasum -a 256)" ] || continue
    EXEC+=(--exec "$p")
  done < <(git -C "$HOME/aios/.aios-run/update-check" ls-files -s | awk -F'\t' '$1 ~ /^100755 / {print $2}')
fi
~/aios/hooks/vault/aios-commit -C ~/aios -m "sync: framework → {short-HEAD} (via /aios:update)" "${EXEC[@]}" -- {the Tier-1 paths applied this run} .aios-update
```
`EXEC` also repairs scripts an earlier sync already committed as 100644 — a mode-only change, carried in this same framework-sync commit. On macOS/Linux it stays empty: `cp` preserved the mode and git saw it.

If only the tracker advanced (no Tier-1 file changed), commit just `.aios-update`. **Framework-sync commits stay DISTINCT from operator session-work commits** (clean attribution), and a session's own commit (its named paths) or `/close-day`'s `--vault` sweep stays scoped to vault *content* — never framework infra, which is THIS command's domain. Finally `rm -f "$HOME/aios/.aios-run/update-files"; rm -rf "$HOME/aios/.aios-run/update-check" "$HOME/aios/.aios-run/update-check.lock"` — list, then clone, lock last — unless Step 1's lock refused this run (then neither is this run's to remove). Step 2.1's list is removed with them, on the same condition: `rm -f "$HOME/aios/.aios-run/update-machine-files"`.

**A run that switched from an older spec** (Step 1.5's first block wrote `update-switched-from`) also owns the older steps' clone and lock, so the same cleanup removes them: `[ -f "$HOME/aios/.aios-run/update-switched-from" ] && rm -rf /tmp/aios-update-check /tmp/aios-update-check.lock "$HOME/aios/.aios-run/update-switched-from"`.

> **`hash=` is written ONLY by this command, after a clean fully-applied run. NEVER hand-edit it** — hand-bumping it past un-pulled commits is exactly what creates permanent orphans (see `antifragile.md` #65). The rule is about *that field*, and saying so precisely matters now that the file is no longer single-writer: `hooks/pipeline/aios-star-check --decline` appends `star-ask=` to the same file, deliberately, because a decline must be per-operator rather than per-machine and `.aios-update` is what travels with the vault. It touches nothing else and never reads `hash=`. A rule stated as *"never write this file"* would have been read as forbidding that, or quietly ignored — neither of which protects `hash=`.

## Output format

**If current (tracker matches AND reconcile clean):**
> Your vault infrastructure is current (verified {today}, hash {hash}). Completeness reconcile: clean.

**If the tracker was current but this computer had not run its steps (a machine pass, Step 1):**
> Your vault was already current ({hash}), but this computer had not run that release's setup steps{, and had no record of any}. Ran: {each step, one line each}. {Declined or owed: …}

**If the tracker said current but the reconcile recovered drift (the self-heal case):**
> Tracker claimed current, but the completeness reconcile found + recovered {N} framework file(s) the tracker-diff missed: {brief list}. Tracker was over-claiming; now reconciled to HEAD. (See antifragile #65 — this is the orphan-recovery backstop working.)

**If updates landed:**
```
## Framework updated to {new_hash} (was {old_hash}, {N} commits)

### What's new (changelog)
{action-item-bearing entries; What changed + Action required only}

### Applied (Tier 1)
{file list — grouped by area, e.g. "Root docs (3): README, CHANGELOG, TOOLS"}

### Backed up (your customizations preserved)
{any divergent file → backup path, e.g. "CLAUDE.md → vault/04 - backups/aios-update-2026-05-25/CLAUDE.md"}

### Scripts re-executed
{e.g. "install-wrappers.sh — wrappers refreshed. Open a new terminal."}

### Recovered by completeness reconcile (if any)
{framework files the tracker-diff missed but the Step-6.5 reconcile pulled — names + why it matters (tracker was over-claiming). Omit if reconcile was clean.}

### Duplicates cleaned (only if `--cleanup` was passed)
{duplicates removed after operator confirmation; omit entirely on the default path}

### Advisory (Tier 3 — template evolution)
{missing sections in declared context, if any}
```

**If network error:**
> Could not reach {team_repo_url}. Check your git access and try again.

## Rules

- **Auto-apply, never ask — but never DOWNGRADE.** Tier 1 changes are mandatory infra and the command presents no diff approval flow. That contract assumes the vault is *downstream*, which is true for a consumer and false for anyone whose copy is **ahead** — the framework author, and any fork operator who improves a command before canonical receives it. For them a Tier-1 file that "differs" is often newer, and overwriting it is a silent downgrade that reports success. So the three-way compare now asks a second question before overwriting: **did canonical actually change this file?** If it did not, the local copy is ahead and is kept. This adds a *classifier*, not an approval flow — auto-apply is preserved; it is simply stopped from being wrong in the one direction it cannot detect on its own. **Known limit, stated rather than implied:** when BOTH sides moved, this still backs up and takes canonical. Distinguishing a real merge there needs machinery (a decision ledger, a 3-way merge) whose own failure mode is *suppressing upstream changes* — the opposite of this command's job — so it is deliberately not built. _(Raised as an RFC 2026-08-18 by an operator running a deterministic classifier since 2026-06-23 across 135 adjudications; this takes the one branch that needs no new state and declines the ledger, on the strength of a flaw they reported in it themselves.)_ The operator sees a report of what was done, not a multiple-choice menu.
- **The update always lands — no compare outcome aborts the run.** Every content comparison in this command has THREE outcomes (identical · different · **could not be determined**), and the third one never stops the sync. It degrades to the conservative-but-applying branch — back up then apply, or carry-all then merge — and is **reported as inconclusive** rather than silently mislabeled as a personalization. The reasoning is asymmetric: a sync that stops leaves the vault half-applied and the operator without the fix; a sync that applies with a loud label is recoverable by reading the report. Corollary, and the reason this rule exists: **never read a failed measurement as a substantive result.** `diff` returns 0/1/**2**, and collapsing that to a boolean turned "the comparison did not run" into "the file differs" — which is how this command once reported a phantom self-update and a phantom personalization in the same run.
- **Backup-on-divergence is the safety net.** Operator customizations to Tier 1 files are preserved in `vault/04 - backups/aios-update-{date}/` but are NOT auto-restored. If they want their edits back, they manually merge from the backup.
- **Scripts must run.** A script update that doesn't get executed is half a sync. The wrapper installer is the canonical example — bringing the file without running it leaves the operator's shell on the old code path.
- **The star ask is opt-in by silence and terminal either way.** Step 6.9 runs only on an applied sync with a human present, shows one prompt naming every repo, and then never asks again — `yes` stars via the API (which is thereafter authoritative, so no state is stored), `no` records a decline that travels with the vault. `starred`, `declined` and `unknown` all produce **no output whatsoever**, and `unknown` is deliberately behaviourally identical to `starred`: an inconclusive check must never produce a prompt. Nothing is ever starred without an explicit yes.
- **Completeness reconcile is the source of truth, not the tracker.** Step 6.5 always runs (even on the "current" path) — it compares the vault against canonical HEAD directly, so a desynced tracker self-heals instead of orphaning content. The tracker advances only on a clean, fully-applied run; it is NEVER hand-edited.
- **An empty drift list only counts if the reconcile actually ran.** "0 drift" and "the clone wasn't there" are the same output, because `diff`'s errors go to `/dev/null` — so Step 6.5 asserts the clone exists *before* comparing and refuses to continue if it doesn't. **Never advance the tracker on an empty result you did not first prove was a real measurement.**
- **The clone path is a literal `~/aios/.aios-run/update-check`, deliberately.** Do not "improve" it to `${TMPDIR:-/tmp}`: `$TMPDIR` resolves *differently* in a sandboxed vs un-sandboxed tool call, so a clone written in Step 1 goes missing in Step 6.5 while the path expression still looks right — that substitution is what once made this reconcile report "0 drift" having compared nothing. `~/aios/.aios-run/` is the operator's own folder, gitignored and writable from the sandbox, so the path is the same in every call, sandboxed or not, and only the operator can write there. Step 1 clones with every step required to succeed and checks the clone's `origin` is `clone_url` before anything reads it. Boring and stable beats portable-looking and context-dependent.
- **This command owns the framework-sync commit (atomic apply→advance→commit).** After a clean apply it commits exactly the Tier-1 files it applied + the tracker, via `aios-commit` (scoped). So the vault is always committed + pushable after an update — never applied-but-uncommitted — and a session-end / `/close-day` `aios-commit --vault` stays scoped to vault *content*, never framework infra. Framework-sync and session-work commits are separate concerns with separate owners.
- **Duplicate cleanup is opt-in (`--cleanup`) + report-first.** Post-migration scaffolding, off the default path. The bundled folder structure (`agents/aios/{bundle}/`, `skills/superpowers/`, etc.) is canonical; `custom/` is for genuinely operator-unique extensions only.
- **Tier 2 (operator content) is sacred.** Never touched. Includes everything under the denylist.
- **Self-update is bootstrap-safe by READING the new spec, not by re-invoking the skill.** When `update.md` itself is in the diff, apply + sync to the plugin pipeline FIRST, then `Read` the applied file and continue this run under it (treat `AIOS_UPDATE_REINVOKED=1` as set). A `Skill(aios:update)` re-invocation does **not** reload an already-loaded skill in the same session — it returns *"instructions unchanged"* and the run continues on the OLD spec, silently defeating the guard. **Recursion is bounded structurally by that env flag, not by the compare succeeding** — the content-compare still short-circuits the normal path (after self-apply local matches upstream → Case A → no re-invoke), but an *indeterminate* compare would otherwise keep answering "not identical" forever. The flag makes at-most-once independent of the measurement. Operator sees one report from the outer run; no manual re-invocation needed. See Step 2.5.
- **Cross-repo cascades.** When CHANGELOG hashes don't exist in the cloned repo (common for operators syncing from a fork or downstream mirror), fall back to content-comparison via date header + title (see Step 1.5).
- **Clean up temp clone — and release the lock.** Always `rm -rf "$HOME/aios/.aios-run/update-check" "$HOME/aios/.aios-run/update-check.lock"` at end, even on error — **except when Step 1's lock refused this run**: a refused run never owned the clone or the lock, and cleaning up would destroy the other run's tree, which is the one thing the lock exists to prevent. The order matters: the clone goes first and the lock last, so nothing can acquire the lock while the clone is still being deleted under it. A lock left behind blocks every later update **until someone clears it** — the 30-minute mark only changes the diagnosis from "another run" to "a crashed run" — while a clone left behind is only disk.
- Use `[[wiki-links]]` for project names, context files, ventures mentioned in the report.

## Relationship to /company

`/aios:update` syncs framework infra (commands, templates, hooks, agents, skills, etc.) from the framework upstream tracked in `.aios-update`. `/aios:company` mounts COMPANY venture-context from per-company repos tracked in `USER.md → ## Companies (mounted)`. Different layers, different trackers, never conflated. Running one does not affect the other.
