---
name: fps-local-rpc-testing
description: Test an FPS (fulfillment_provider_service) RPC locally by running spice on :5700 from a graft worktree against local DynamoDB, then grpcurl it. Use when asked to locally test an FPS RPC/handler change, run spice from a graft worktree, grpcurl localhost:5700, load rows into local DynamoDB for FPS, or troubleshoot local FPS spice that won't start, returns Unimplemented, or loses DynamoDB tables.
---

# Test an FPS RPC locally (graft worktree → local Dynamo → grpcurl)

Happy path, then the failure modes hit in real sessions. Assumes the FPS graft
worktree for the PR already exists (check `graft list`; create with
`graft new <branch> fulfillment/fulfillment_provider_service --edit --sparse`
if not).

## 1. Point bento at the worktree

```sh
bento profile set -d /home/bento/grafts/carrot/<worktree> fulfillment/fulfillment-provider-service-staging
```

- `bento set-carrot-dir` (mentioned in `docs/staging-testing.md`) DOES NOT
  EXIST. `bento profile set -d` is the real mechanism — it rewrites
  `active_profile.path` in `~/.config/bento/config.yml`.
- Note the prior value of `bento repo list` output before changing anything,
  and restore it (not unset) during cleanup — it may point at another
  worktree.
- Verify: `grep -A2 active_profile ~/.config/bento/config.yml` must show the
  worktree path, or bento builds from the old checkout.

## 2. Expand the sparse cone

Bento needs dirs the PR's sparse cone doesn't include. Run as needed when
setup/start fails with a missing-path error:

```sh
graft add-dir /infra/bento-templates /infra/local/script /infra/local/logging /infra/local/datastores
```

`bento setup` aborts with `no such service: logging` if `/infra/local/logging`
is missing; `setup-prerun.sh` fails without `/infra/local/script`.

## 3. Local DynamoDB (only if the RPC reads/writes Dynamo)

```sh
# Container must run with -sharedDb, or tables silently vanish (see troubleshooting)
docker run -d --name fpt-dynamodb-local -p 8000:8000 \
  amazon/dynamodb-local:latest -jar DynamoDBLocal.jar -inMemory -sharedDb
```

Create the table the RPC needs (example: `relay_action_logs` with GSI):

```sh
aws dynamodb create-table --endpoint-url http://localhost:8000 --region us-east-1 \
  --table-name relay_action_logs \
  --attribute-definitions AttributeName=pk,AttributeType=S AttributeName=sk,AttributeType=S \
    AttributeName=gsi_date_type_subtype_retailer_successful,AttributeType=S \
  --key-schema AttributeName=pk,KeyType=HASH AttributeName=sk,KeyType=RANGE \
  --global-secondary-indexes '[{"IndexName":"gsi_date_type_subtype_retailer_successful-index","KeySchema":[{"AttributeName":"gsi_date_type_subtype_retailer_successful","KeyType":"HASH"},{"AttributeName":"sk","KeyType":"RANGE"}],"Projection":{"ProjectionType":"ALL"},"ProvisionedThroughput":{"ReadCapacityUnits":10,"WriteCapacityUnits":10}}]' \
  --provisioned-throughput ReadCapacityUnits=10,WriteCapacityUnits=10
```

Load rows as DynamoDB JSON, 25 per `batch-write-item` call (python script to
convert from CSV/rows). Always cross-check with a direct
`aws dynamodb query --endpoint-url http://localhost:8000 ... --select COUNT`.

Point FPS at it via the worktree's `.env.personal` (envloader loads it last, so
it wins; append, and remove the lines again during cleanup):

```
RELAY_ACTION_LOGS_DYNAMO_TABLE=relay_action_logs
RELAY_ACTION_LOGS_DDB_ENDPOINT=http://localhost:8000
```

Env var names live in `pkg/config/dynamodb.go` for relay action logs; check
the matching config file for other Dynamo tables.

## 4. Start and call

```sh
bento setup            # or: bento restart fulfillment-provider-service/spice
grpcurl -plaintext localhost:5700 list   # confirm the new RPC is present
grpcurl -plaintext -d '{...}' localhost:5700 \
  instacart.fulfillment.fulfillment_providers.fulfillment_relay.v1.FulfillmentRelayService/<Rpc>
```

RPC not listed → `Unimplemented` means bento is still building from the old
carrot dir (check step 1).

## 5. Cleanup

```sh
# 1. Restore bento (use the ORIGINAL profile path and repo override values noted earlier)
bento profile set -d /home/bento/carrot fulfillment/fulfillment-provider-service-staging
bento repo set carrot <prior-value-from-bento-repo-list>
bento setup
# 2. Remove the appended test env lines from the worktree's .env.personal
# 3. Leave the fpt-dynamodb-local container up (shared with local-isolated
#    testing); its data is in-memory so tables vanish on restart anyway.
```

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `bento: Unknown command: set-carrot-dir` | Use `bento profile set -d <path> <profile>` instead (see step 1). |
| spice serves `Unimplemented` for the new RPC | bento built from the old checkout — `active_profile.path` not updated, or setup ran before `bento profile set`. Verify config.yml, then `bento setup`. |
| spice "running" but health "failed", 5700 refuses connections | spice panicked at boot. Read `<carrot-dir>/fulfillment/fulfillment_provider_service/bento/tmp/spice.log` — missing required config vars print as `config 'X' is required and no value is set`. Set X in that checkout's `.env.personal` and restart. Known case: `RPC_INSTACART_AVAILABILITY_V1_ADDR=https://rpc-availability-dev.dev.instacart.tools` (required since ~2026-09 master merge; any parseable address works if the RPC isn't on the tested path). Healthcheck "failed" while grpcurl works is fine — judge by actual serving. |
| DynamoDB tables vanish between commands | Container ran without `-sharedDb`, so DynamoDB Local scopes the DB per AWS credential set; a fresh shell can pick different creds. Recreate the container with `-sharedDb` (step 3) and reload. |
| `bento setup` aborts: `no such service: logging` or setup-prerun script not found | Sparse cone gap — `graft add-dir` the missing `/infra/...` dirs (step 2). |
| bento restart/setup exceeds healthcheck retries | Not fatal by itself — check `bento status` and grpcurl directly; spice may be up or may have panicked (see spice.log row above). |
| Table "non-existent" right after creating it | Same `-sharedDb` credential-scoping issue. |
| Worktree .env.personal edits blocked by permissions | Give the user the exact `echo ... >> .env.personal` / `sed -i` command to run with the `!` prefix. |

## Verification habits

- Compute expected values independently (e.g. from the source CSV/fixture)
  and diff against the RPC response programmatically — don't eyeball.
- Probe error paths (missing key, empty required field, bad time window,
  fan-out limits) and diff against the exact messages in the handler code.
- Cross-check row counts with a direct `aws dynamodb query` on the GSI/table.
