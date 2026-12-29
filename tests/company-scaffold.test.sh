#!/usr/bin/env bash
# tests/company-scaffold.test.sh
#
# /aios:company --create and --mount (#679): the shell block the command gives is run as written, against a
# throwaway template and a throwaway remote, and the words around it keep what a new company depends on.
# No network, no GitHub account. Usage: bash tests/company-scaffold.test.sh. Written for bash 3.2.
set -u
cd "$(dirname "$0")/.." || exit 1
C="$PWD/plugins/aios/commands/company.md"; PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
T="$(mktemp -d "${TMPDIR:-/tmp}/cs.XXXXXX")" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$T/gitconfig"
# A computer whose git still starts repos on "master": the block may not lean on that setting.
printf '[user]\n\tname = t\n\temail = t@example.invalid\n[init]\n\tdefaultBranch = master\n' > "$T/gitconfig"

git init -q "$T/tpl"; ( cd "$T/tpl" && mkdir -p context agents && echo GPL > LICENSE && echo x > .aios-template-repo && echo '# Acme' > context/README.md && echo a > "agents/onboarding-{company}.md" && git add -A && git commit -qm "template history" )
git init -q --bare "$T/remote.git"; mkdir "$T/bin"
# gh stands in for GitHub: it answers "repo create --push" by pushing to the throwaway remote.
cat > "$T/bin/gh" <<G
#!/bin/sh
echo "\$*" >> "$T/gh.log"
src=.; while [ \$# -gt 0 ]; do case "\$1" in --source) src=\$2; shift;; --source=*) src=\${1#--source=};; esac; shift; done
git -C "\$src" remote add origin "$T/remote.git" && git -C "\$src" push -q -u origin main
G
chmod +x "$T/bin/gh"
awk '/^### Step 5 — Push to remote/{f=1} /^### Step 6 — Register/{f=0} f' "$C" | awk -v T="$T" '/^```bash/{b=1;n++;next} /^```/{b=0} b{print > (T "/raw" n)}'
# Two blocks: the drafted files go in between, so a session runs them in two calls.
for n in 1 2; do [ -s "$T/raw$n" ] || { no "the command has no shell block $n in Step 5"; : > "$T/raw$n"; }; cat "$T/raw$n" \
  | sed -e "s#https://github.com/The-AIOS/company-template.git#file://$T/tpl#" -e "s#~/aios#$T/aios#g" -e "s#{company}#acme#g" -e 's/{Company}/Acme/g; s/{org}/acme/g; s/{repo from Step 2}/acme-context/; s/{private or public, from Step 2}/private/' > "$T/part$n.sh"; done
cat "$T/part1.sh" "$T/part2.sh" > "$T/block.sh"
grep -v '^ *#' "$T/block.sh" | grep '[{}]' >/dev/null && no "a placeholder in the block has no value" "$(grep -v '^ *#' "$T/block.sh" | grep '[{}]')" || ok "every placeholder in the block is one the command asks for"
# The clone fails (no network, a typo) and the session is standing in the vault: its history must survive.
mkdir "$T/aios"; ( cd "$T/aios" && git init -q && git commit -q --allow-empty -m vault )
sed "s#file://$T/tpl#file://$T/nowhere#" "$T/block.sh" > "$T/broken.sh"; ( cd "$T/aios"; PATH="$T/bin:$PATH" bash "$T/broken.sh" ) > /dev/null 2>&1; rc=$?
[ "$rc" != 0 ] && [ "$(git -C "$T/aios" log --oneline 2>/dev/null | wc -l | tr -d ' ')" = 1 ] && [ ! -e "$T/gh.log" ] && ok "a clone that fails stops there, and the vault's own history is untouched" || no "a failed clone went on inside the vault"
# The second call starts somewhere else, with a private note there: Claude Code puts a session back in its own folder.
S="$T/aios/.aios-run/acme-scaffold"; mkdir "$T/elsewhere"; echo private > "$T/elsewhere/diary.md"; cp "$T/elsewhere/diary.md" "$T/aios/diary.md"
( cd "$T"; PATH="$T/bin:$PATH" bash "$T/part1.sh" ) > "$T/out" 2>&1 && echo drafted > "$S/context/voice.md" \
  && ( cd "$T/elsewhere"; PATH="$T/bin:$PATH" bash "$T/part2.sh" ) >> "$T/out" 2>&1 && ok "both blocks run to the end, the second from another folder" || no "a block stops" "$(tail -3 "$T/out")"
grep -q '^repo create acme/acme-context --private ' "$T/gh.log" 2>/dev/null && ok "it creates the repo it pushes to, private" || no "the repo is never created" "$(cat "$T/gh.log" 2>/dev/null)"
g(){ git -C "$T/remote.git" "$@"; }
[ "$(g rev-list --count main 2>/dev/null)" = 1 ] && ok "the company's repo starts on main, with its own history" || no "wrong branch, or the template's history came along" "$(g branch -a)"
l=$(g ls-tree -r --name-only main 2>/dev/null)
printf '%s\n' "$l" | grep -qx context/voice.md && ! printf '%s\n' "$l" | grep -q diary && [ ! -e "$T/elsewhere/.git" ] && ok "what is published is the scaffold with the drafted files, and nothing from where the session stood" || no "the wrong folder was published" "$l"
# If the scaffold can't be a repo of its own, git would take the vault around it: the check has to stop there.
rm -rf "$S/.git" "$T/gh.log"; sed 's/^git init .*/:/' "$T/part2.sh" > "$T/noinit.sh"; ( cd "$T/aios"; PATH="$T/bin:$PATH" bash "$T/noinit.sh" ) > "$T/out" 2>&1; rc=$?
[ "$rc" != 0 ] && [ ! -e "$T/gh.log" ] && [ "$(git -C "$T/aios" log --oneline | wc -l | tr -d ' ')" = 1 ] && ok "a scaffold with no repo of its own stops before the commit" || no "it committed or published the vault around it" "$(tail -3 "$T/out")"
grep -v '^ *#' "$T/block.sh" | grep -E '(^|[ ;&(])cd |=\.( |$)| \.( |$)|^ *git (add|commit|push|remote)' >/dev/null && no "a line leans on the folder the session is in" "$(grep -v '^ *#' "$T/block.sh" | grep -E '(^|[ ;&(])cd |=\.( |$)| \.( |$)|^ *git (add|commit|push|remote)')" || ok "every line names its folder"
printf '%s\n' "$l" | grep -qx LICENSE-TEMPLATE && ! printf '%s\n' "$l" | grep -qxE 'LICENSE|\.aios-template-repo' && ok "the company's own context isn't declared GPL" || no "wrong licence files" "$l"

grep -E '(^|[^a-z])/tmp/' "$C" >/dev/null && no "a clone goes to /tmp, which a session can't always read" || ok "clones stay in the vault's own run folder"
grep -q 'Repo name? (default: `{company}-context`)' "$C" && ok "the default name says whose repo it is" || no "the default name is generic"
awk '/^```bash/{b=1;next} /^```/{b=0} b' "$C" | grep -E '^ *spawn ' >/dev/null && no "the command tells a session to call spawn, which it may not" || ok "no step has a session call spawn"
grep -q 'Lands at `vault/00 - notes/context/ventures/{company}/CLAUDE.md`' "$C" && ok "the company's operating manual has a place to land" || no "CLAUDE.md has no destination"
[ "$(grep -c '^> /aios:company --mount {source-url}' "$C")" = 2 ] && ok "both invites carry the command people can type" || no "an invite carries a command that isn't one"
# The company's name comes from its own repo and becomes a folder here. A plugin it ships can start hooks.
n=$(awk '/^### Step 3 — Determine company name/{f=1;next} /^### /{f=0} f' "$C")
for w in 'lowercase letters, numbers and hyphens' 'never `aios` or `custom`' 'already exists in `agents/`' 'before it goes into any path or command' 'ask the operator for a short name'; do case "$n" in *"$w"*) ;; *) no "the rule for a company's name lost a part" "$w"; n="";; esac; done; [ -n "$n" ] && ok "a company's name is checked before it becomes a folder"
b=$(awk '/^### Step 5.6 /{f=1;next} /^### /{f=0} f' "$C" | grep -n 'ask for that plugin by name' | head -1 | cut -d: -f1); i=$(awk '/^### Step 5.6 /{f=1;next} /^### /{f=0} f' "$C" | grep -n 'claude plugin install <plugin>@the-aios' | tail -1 | cut -d: -f1)
[ -n "$b" ] && [ -n "$i" ] && [ "$b" -lt "$i" ] && ok "a company's plugin is asked for, with its hooks and connectors, before it is installed" || no "a plugin is installed without saying what starts with it" "ask at ${b:-none}, install at ${i:-none}"
printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"; [ "$FAIL" = 0 ]
