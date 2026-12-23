---
name: staging-customers-backend
description: Deploy a customers-backend branch to a personal staging service on AWS ECS and run console tests against it. Use when the user wants to test a carrot customers-backend change (job, domain code, RPC) in staging, create or fix a personal staging service, run perform_now job tests, or debug a failing staging deploy (image pull errors, dead tasks, missing Docker tags).
---

# Run customers-backend in staging (personal service)

Covers the happy path for deploying any customers-backend build to a personal
staging service and running synchronous job/domain code in its console, plus
the full troubleshooting catalog for deploy failures seen in the wild
(field-tested 2026-09-23 on `shaun.api.customers-backend.customers`).

Conventions: `<user>` is your short alphabetic ISC username (e.g. `shaun`),
`<branch>` is the carrot branch, `<sha>` is the full 40-char build SHA.

## Happy path

1. **Check for an existing personal API service** (read-only, agent-safe):

   ```bash
   isc deploys -e staging <user>.api.customers-backend.customers --count 5
   isc ecs -e staging describe <user>.api.customers-backend.customers
   ```

   Wildcards (`*.api.customers-backend.customers`) prompt past 10 matches —
   pipe `echo y |` and cap with `--count`. A healthy reference service to
   compare configs: `nathan.api.customers-backend.customers` (14848 MB /
   1.36 cores, tracks master builds via CD).

2. **Create the service only if absent** (agent-blocked; human terminal):

   ```bash
   isc ecs -e staging staging customers-backend --user <user> --role api --no-ask-launch
   ```

   `--no-ask-launch` creates infra without deploying (so you can deploy an
   exact build next). Do NOT pass `--cluster customers` for staging — staging
   services use the default `staging` cluster (confirmed by V4 domain Sidekiq
   setup docs and by working services).

3. **Verify the exact build exists and passed** (agent-safe):

   ```bash
   isc builds 'customers-backend@<branch>' --detail --count 25
   ```

   Cross-check the PR head SHA with `gh pr view <n> --json headRefOid`.
   Deploy the exact full SHA, not a short ref.

4. **Deploy the build:**

   ```bash
   isc launch -e staging <user>.api.customers-backend.customers \
     customers-backend@<sha> --follow --yes --skip-deploy-status-check
   ```

   `--yes` + `--skip-deploy-status-check` matter in non-TTY runs: isc prompts
   to confirm after a previously failed deploy and aborts with
   "attempted to confirm but input was not a TTY" otherwise.

   Success looks like `Main deployment: 1/1 tasks running` →
   `Main deployment steady-state` → `Deploy complete`. Takes ~3-5 min.

5. **Open the console** (interactive, human terminal):

   ```bash
   isc console -e staging <user>.api.customers-backend.customers
   ```

   Domain internals are `private_constant` (V4 rule), so `RetailerIntegrationsDomain::Models::X`
   raises NameError from a console. Reach them with `const_get` (bypasses
   privacy; `send(:Models)` does NOT work on Ruby 3.3):

   ```ruby
   d = RetailerIntegrationsDomain
   model_k = d.const_get(:Models).const_get(:RetailerIntegrationOrder)
   job_k   = d.const_get(:Jobs).const_get(:CancelOrderJob)
   ```

   If `defined?(SomeDomain)` is nil the domain isn't loaded in that service
   (`REQUIRED_DOMAINS` conf gates domains per service).

6. **`perform_now` is the synchronous test path.** InstacartCore's
   `perform_now` runs `run_callbacks :perform`, so `around_perform` hooks
   (metrics, instrumentation) DO fire — no Sidekiq worker or queue needed.
   No enqueue, no retries. Errors re-raise; wrap in begin/rescue for the
   expected class.

## Reference facts

- Staging service URL: `https://<user>-api-customers-backend-customers-stg.instacart.team/`
- Datadog/Wittycart service tag is `<user>.api.customers-backend.customers-stg` (note `-stg` suffix).
- Datadog hostname is `instacart.datadoghq.com`.
- customers-backend staging emits NO Ruby app logs — only container/system
  logs (vault sidecar, nginx). Debug app behavior via console; use Datadog
  metric queries for emissions.
- Staging services scale to 0 tasks 24h after the last deploy, and are
  deleted after 30 days. Relaunch (or `isc scale --desired 1`) to revive.
- Feature-variant visibility for a retailer can be checked read-only via the
  Roulette MCP (`searchFeatures`) before relying on `visible?` in console.
- Blazer has staging DB data sources (`orders_staging`, `users_staging`, ...).
  Rules: every query needs a `{blazer_now}` time-range filter, 25s timeout.
  Unindexed scans time out — filter by indexed columns (e.g.
  `retailer_id = 1 AND updated_at >= {blazer_now} - interval '14 days'`).
  Sharded foreign tables (`*_0`..`*_5`) are permission-denied; use the parent
  table name.
- ISC default sizing for customers-backend personal services is 4096 MB /
  1 core (`app_to_domain.py` in isc-client). 4096 MB can be tight; a known
  healthy config is 14848 MB / 1.36 cores. Resize with
  `isc ecs -e staging modify <svc> --rammb 14848 --cores 1.36` (agent-blocked;
  takes effect on next deploy).

## AI-agent-mode blocks

ISC refuses infra-modifying commands when it detects an agent
(`ecs.staging`, `ecs.modify`, `ecs.delete`, `task.create`, `launch`
confirmations): `[AGENT SAFETY] ... blocked in AI agent mode`. Read-only
commands (deploys, builds, buildlogs, conf list/get, ecs describe, scale
view) work fine.

- Running the command via the session's `!` prefix does NOT help — still
  detected. The human must use a real terminal outside Claude Code.
- `isc launch` works from the agent when no confirmation is needed
  (`--yes --skip-deploy-status-check`).
- `isc run` and `isc console` are interactive-only: `isc run` fails with
  `Cannot perform start session: EOF` without a TTY. `isc task create`
  (non-interactive one-off) is agent-blocked. If the user is around, hand
  them console snippets to paste.

## Troubleshooting a failed deploy

### Symptom: deploy fails, `0/0 tasks running (N pending)`, never healthy

Don't trust log guesses — get the stopped task's real reason from AWS:

```bash
TASKS=$(aws ecs list-tasks --cluster staging \
  --service-name <user>_api_customers-backend_customers-stg \
  --desired-status STOPPED --query 'taskArns' --output text)
aws ecs describe-tasks --cluster staging --tasks <first 1-2 ARNs> \
  --query 'tasks[].{stopped:stoppedReason,code:stopCode,containers:containers[].{name:name,reason:reason,exitCode:exitCode}}'
```

(The service name is dashes→underscores + `-stg`. `describe-tasks` accepts
max 10 ARNs.)

- **`CannotPullImageManifestError: manifest unknown`** → the image tag is
  gone from ECR. See the ECR lifecycle section below. This is the most likely
  cause for PR-branch builds deployed hours after CI.
- **App container exits with code + reason** → app crash; no Ruby logs exist
  in staging, so reproduce in console or check Datadog for boot-time
  container logs.
- **`Task failed to start` with no container reason** → resource/host issue;
  compare RAM/cores against the reference service and resize with
  `isc ecs modify`.

Vault sidecar logs (`instacart-vault-client` "shutdown signal received" /
"exited cleanly") are a symptom of the task being torn down, NOT the cause.
App container logs being absent is normal (no Ruby app logs in staging).

### ECR lifecycle policy expires PR-branch images (root cause of many "manifest unknown")

The `customers-backend` ECR repo policy (check with
`aws ecr get-lifecycle-policy --repository-name customers-backend`) preserves
only `deployed-*`, `in-use-*`, `master-*`, `main-*` prefixed tags; everything
else beyond the newest ~1000 images is expired — and the repo churns fast
enough that a PR build's tags can be deleted **within a few hours** of CI.
Personal staging deploys do NOT get a `deployed-<sha>` tag (verify:
`aws ecr batch-get-image --repository-name customers-backend --image-ids imageTag=deployed-<sha>`),
so personal deploys of PR builds race this policy.

Diagnosis trail (reusable):

```bash
# 1. Task def image vs what's actually in ECR
aws ecs describe-task-definition --task-definition <user>_api_customers-backend_customers-stg \
  --query 'taskDefinition.containerDefinitions[?name==`app`].image' --output text
aws ecr batch-get-image --repository-name customers-backend \
  --image-ids imageTag=<sha> --query 'images[].imageId.imageTag'
# 2. Confirm the lifecycle policy did it (CloudTrail)
aws cloudtrail lookup-events --lookup-attribute AttributeKey=ResourceName,AttributeValue=arn:aws:ecr:us-east-1:143926955519:repository/customers-backend \
  --start-time <push time> --end-time <later> --output json | grep -c '<sha>'
# PolicyExecutionEvent hits = lifecycle expiry. (ISC's own routine deletes
# only look like `deployed-...` BatchDeleteImage on other repos — ignore those.)
```

Note: builds push both `<sha>-arm64` and the un-suffixed multi-arch
`<sha>` (a manifest list). The un-suffixed tag is what deploys reference.
The `-arm64` tag can outlive the un-suffixed one. All staging cluster hosts
sampled are arm64 (m7g Graviton), so an arm64-only image runs fine there.

**Fix:** rebuild the branch so CI re-pushes fresh tags, then deploy
immediately (new images are the newest, so the count-based rule won't touch
them for a while):

1. `mcp__buildkite__rebuild_build` on the build (or `isc build`).
2. Poll the `docker_build` job group (`mcp__buildkite__list_jobs` with
   `group_key: docker_build`) — deploy as soon as "Build ARM64 Docker image"
   AND "Build manifest list" pass (~8-10 min); no need to wait for the full
   test suite since `isc launch --yes` skips the CI-status check.
3. Verify the tag: `aws ecr batch-get-image ... imageTag=<sha>`.
4. `isc launch ... --follow --yes --skip-deploy-status-check`.

A developer-role `aws ecr put-image` retag is NOT possible
(AccessDeniedException), so rebuilding is the only agent-side path.

This is a systemic issue worth reporting to #eng-isc: PR-build images expire
before personal staging deploys can consume them.

### Symptom: `deploy_error ... target group ... does not exist`

Known ISC/AWS race. Delete and recreate the service (`isc ecs -e staging
delete <svc>` then step 2).

### Console errors

- `private constant ... referenced (NameError)` → use the `const_get` chain
  (happy path step 5).
- `undefined method 'Models'` → you used `send(:Models)`; Ruby 3.3 `send`
  can't reach constants. Use `const_get`.
- Model class raises or domain missing → `defined?(Domain)` nil means
  `REQUIRED_DOMAINS` on the service doesn't include it;
  `isc conf -e staging <svc> set REQUIRED_DOMAINS <domain>` + relaunch.

## Post-run verification (metrics)

Emit check via Datadog: query
`sum:custom.<metric>{env:staging} by {<tags>}` over the test window, scoped
to `service:<user>.api.customers-backend.customers-stg` if the metric is
service-tagged. Metric tools: `mcp__datadog__get_datadog_metric` /
`mcp__log-nexus-wittycart__metric_nexus_query_metric`. If a metric doesn't
appear, check container/system logs in Wittycart (staging index) for the
emission-failure log line before assuming a code issue.
