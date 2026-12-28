// One more try for a macOS job GitHub never started (#575).
//
// GitHub cancels a job after 15 minutes with no runner free. Nothing ran, but the pull request's
// checks read as failed until someone starts the job again. This starts it again, and nothing else:
// it reads the finished run's jobs, and re-runs one only when no runner ever picked it up. It checks
// out no pull-request code and changes no issue, label or branch.
//
// Pure functions are exported for the test; run() is what the workflow calls through
// actions/github-script.

const MAX_ATTEMPT = 3;           // the first run and two more; after that a person decides
const QUEUE_LIMIT_MIN = 14;      // GitHub gives up at 15; a job cancelled sooner was superseded or stopped by hand

// The macOS job of a run that waited out the queue without a runner, or null.
function unstarted(jobs) {
  return (jobs || []).find(j =>
    (j.labels || []).some(l => /^macos/i.test(l)) &&
    j.conclusion === 'cancelled' && !j.runner_name && (j.steps || []).length === 0 &&
    (Date.parse(j.completed_at) - Date.parse(j.created_at)) / 60000 >= QUEUE_LIMIT_MIN) || null;
}

async function run({ github, context, core }) {
  const r = context.payload.workflow_run;
  const repo = { owner: context.repo.owner, repo: context.repo.repo };
  if (r.run_attempt >= MAX_ATTEMPT) return core.info(`attempt ${r.run_attempt}: no further try`);
  const { data } = await github.rest.actions.listJobsForWorkflowRun({ ...repo, run_id: r.id, filter: 'latest', per_page: 100 });
  const job = unstarted(data.jobs);
  if (!job) return core.info('every macOS job got a runner, or was stopped before the queue ran out');
  // A newer run of the same branch shares this one's concurrency group, and starting an old job again
  // would cancel it. Only the branch's newest run is tried again.
  const { data: runs } = await github.rest.actions.listWorkflowRuns({
    ...repo, workflow_id: r.workflow_id, branch: r.head_branch, event: r.event, per_page: 1 });
  if (!runs.workflow_runs.length || runs.workflow_runs[0].id !== r.id) return core.info('a newer run exists for this branch: left alone');
  await github.rest.actions.reRunJobForWorkflowRun({ ...repo, job_id: job.id });
  core.notice(`"${job.name}" never got a runner; started it again (attempt ${r.run_attempt + 1} of ${MAX_ATTEMPT})`);
}

module.exports = { run, unstarted, MAX_ATTEMPT, QUEUE_LIMIT_MIN };
