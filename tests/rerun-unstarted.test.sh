#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# A macOS job that never got a runner is started again, and nothing else is (#575)
#
# WHAT IT HOLDS
#   * only a macOS job cancelled after the full queue wait, with no runner and no step, is started
#     again; one that ran and failed, one superseded early, and a Linux job are left alone
#   * at most two more tries, and never for a run a newer one replaced (its restart would cancel the
#     newer run, which shares its concurrency group)
#   * the workflow follows validate.yml by its exact name, runs from the default branch, checks out no
#     pull-request code, and may write to `actions` only
#   * the macOS job itself has a time limit
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
command -v node >/dev/null 2>&1 || { echo "SKIP: node not found" >&2; exit 0; }
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
S=.github/scripts/rerun-unstarted.js; W=.github/workflows/rerun-unstarted.yml; V=.github/workflows/validate.yml

out=$(node -e '
const m = require("./.github/scripts/rerun-unstarted.js");
const T = min => new Date(Date.UTC(2026, 11, 14, 16, min)).toISOString();
const job = o => ({ id: 7, name: "macOS", labels: ["macos-15-intel"], conclusion: "cancelled", runner_name: "", steps: [], created_at: T(0), completed_at: T(15), ...o });
async function go({ jobs, attempt = 1, newest = 1 }) {
  const did = [];
  const github = { rest: { actions: {
    listJobsForWorkflowRun: async () => ({ data: { jobs } }),
    listWorkflowRuns: async a => { if (a.branch !== "b" || a.event !== "pull_request" || a.workflow_id !== 3) throw new Error("asked about another branch"); return { data: { workflow_runs: [{ id: newest }] } }; },
    reRunJobForWorkflowRun: async a => { did.push(a.job_id); } } } };
  const context = { repo: { owner: "o", repo: "r" }, payload: { workflow_run: { id: 1, run_attempt: attempt, workflow_id: 3, head_branch: "b", event: "pull_request" } } };
  await m.run({ github, context, core: { info() {}, notice() {} } });
  return did.join(",") || "none";
}
(async () => {
  const linux = { id: 9, name: "Repo structure", labels: ["ubuntu-latest"], conclusion: "failure", runner_name: "x", steps: [{}], created_at: T(0), completed_at: T(20) };
  console.log("no-runner", await go({ jobs: [linux, job({})] }));
  console.log("ran-and-failed", await go({ jobs: [job({ conclusion: "failure", runner_name: "GitHub Actions 1", steps: [{}, {}] })] }));
  console.log("cancelled-while-running", await go({ jobs: [job({ runner_name: "GitHub Actions 1", steps: [{}] })] }));
  console.log("superseded-early", await go({ jobs: [job({ completed_at: T(3) })] }));
  console.log("linux", await go({ jobs: [job({ labels: ["ubuntu-latest"] })] }));
  console.log("third-try", await go({ jobs: [job({})], attempt: 2 }));
  console.log("no-fourth", await go({ jobs: [job({})], attempt: 3 }));
  console.log("newer-run", await go({ jobs: [job({})], newest: 2 }));
})().catch(e => { console.log("ERROR", e.message); process.exit(1); });' 2>&1)
is(){ local got; got=$(printf '%s\n' "$out" | sed -n "s/^$1 //p"); [ "$got" = "$2" ] && ok "$3" || no "$3" "expected '$2', got '$got' — $out"; }
is no-runner 7 "a macOS job that waited out the queue with no runner is started again, and only that job"
is ran-and-failed none "a macOS job that ran and failed is left for a person"
is cancelled-while-running none "one cancelled while it ran is left alone"
is superseded-early none "one cancelled before the queue ran out is left alone (a newer push, or a person)"
is linux none "a Linux job is never started again"
is third-try 7 "a second cancelled try gets a third"
is no-fourth none "there is no fourth"
is newer-run none "a run a newer one replaced is left alone"

calls=$(grep -vE '^[[:space:]]*//' "$S" | grep -oE 'rest\.[a-zA-Z]+\.[a-zA-Z]+' | sort -u | tr '\n' ' ')
[ "$calls" = "rest.actions.listJobsForWorkflowRun rest.actions.listWorkflowRuns rest.actions.reRunJobForWorkflowRun " ] \
  && ok "the script reads runs and starts one job, and calls nothing else" || no "unexpected API calls" "$calls"
name=$(sed -n 's/^name: //p' "$V" | head -1)
grep -F "workflows: ['$name']" "$W" >/dev/null && ok "it follows validate.yml by its exact name" || no "the followed name is not validate.yml's" "$name"
on=$(awk '/^on:/{f=1;next} f&&/^[a-z]/{exit} f' "$W" | grep -E '^  [a-z_]+:' | tr -d ' ')
[ "$on" = "workflow_run:" ] && ok "a finished checks run is the only thing that starts it" || no "other triggers" "$on"
perm=$(awk '/^permissions:/{f=1;next} f&&/^[a-z]/{exit} f' "$W" | tr -d ' ' | grep -v '^$' | tr '\n' ' ')
jperm=$(awk '/^    permissions:/{p=1;next} p&&/^      [a-z-]+:/{print;next} p{p=0}' "$W" | tr -d ' ' | sort | tr '\n' ' ')
[ "$perm" = "contents:read " ] && [ "$jperm" = "actions:write contents:read " ] && ok "it may start jobs, and write nothing else" || no "unexpected permissions" "$perm / $jperm"
grep -E '^ +ref: ' "$W" | grep -vF '${{ github.event.repository.default_branch }}' >/dev/null || ! grep -E '^ +ref: ' "$W" >/dev/null \
  && no "it checks out something other than the default branch" || ok "it checks out the default branch, never a pull request's code"
grep -E 'workflow_run\.(head_branch|head_sha|head_commit|display_title|pull_requests)' "$W" >/dev/null && no "the workflow puts a pull request's own text in a step" || ok "no text a pull request controls reaches a step"

mac=$(awk '/^  primitives_bash32:/{f=1} f&&/^    steps:/{exit} f' "$V")
printf '%s\n' "$mac" | grep -E '^    timeout-minutes: [0-9]+$' >/dev/null && ok "the macOS job has a time limit" || no "the macOS job can run for hours"
printf '%s\n' "$mac" | grep -E '^    runs-on: macos-' >/dev/null && ok "the macOS job asks for a macOS runner by name" || no "no macOS runner label"
bare=$(grep -nE 'apt-get update' "$V" | grep -vE '^[0-9]+:[[:space:]]*#' | grep -vF 'packages.microsoft.com' || true)
[ -z "$bare" ] && ok "installing zsh does not wait on Microsoft's package source" || no "a step still depends on it" "$bare"
printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
