---
name: isc-conf-search
description: Check ISC service configuration (env vars / confs) accurately via the isc CLI. Use whenever you need to know whether an env var or conf key is set on a service — especially before concluding it is "missing" or planning a tf-instacart / isc conf change.
---

# ISC conf search

## The CLI

Binary: `/home/bento/.isc/bin/isc`. The `-e <env>` flag is GLOBAL and must come BEFORE `conf`:

```bash
isc -e production conf <service> search -k <KEY_SUBSTRING>
isc -e staging conf <pattern> search -k <KEY_SUBSTRING>
```

Valid environments: `production`, `staging`, `development` (not "dev", not "prod").

Example — list all RPC addr vars on the customers workers:

```bash
/home/bento/.isc/bin/isc -e production conf worker.instacart.customers search -k _ADDR
```

Output columns: `pattern` (the ISC pattern the conf row belongs to), `environment`, `key` (e.g. `env/RPC_...`), `is_secret`, `value`.

## THE critical gotcha: pattern inheritance is invisible to per-service search

`isc conf <service> search` returns ONLY rows whose pattern is that exact service name or that service's own `*.`-prefixed patterns. It does NOT show confs the service **inherits** from wildcard or base-service patterns — so a var can be fully provisioned and still look "missing". This has caused a wrong "not set" conclusion (and a whole unnecessary Terraform plan) before. Always check patterns before declaring a key missing.

Confs resolve onto a service via these pattern kinds:

| Pattern on the conf row | Applies to |
|---|---|
| `api.web.instacart.customers` (exact) | just that service |
| `worker.instacart.customers` (base service, no `*`) | the base service AND all `prefix.` variants: `high.worker.`, `low.worker.`, `express.worker.`, `ads.worker.`, … |
| `*.worker.instacart.customers` | all `prefix.worker.instacart.customers` variants |
| `*.customers` (org-level wildcard) | EVERY service ending in `.customers` — api, workers, everything |

### How to see the truth

1. **Search the pattern directly** — patterns are addressable as the "service" argument:

   ```bash
   isc -e production conf '*.customers' search -k RPC_INSTACART_DISPATCH_V1_ADDR
   isc -e production conf worker.instacart.customers search -k FULFILLMENT_DOMAINS_DISPATCH
   ```

   A row here whose pattern covers your service means the service HAS the (inherited) var.

   Manual ISC confs can be added by anyone at any time (they are not all terraform-owned), so a "missing" conclusion has a shelf life — re-run the pattern-direct search immediately before acting on it or proposing a tf change.

2. **Or ask for the resolved view** — `isc conf get` resolves pattern inheritance for a concrete service (use this to confirm before acting on a conclusion). KEY is a POSITIONAL argument — `get -k KEY` fails with "No such option: -k":

   ```bash
   isc -e production conf high.worker.instacart.customers get env/RPC_INSTACART_DISPATCH_V1_ADDR
   ```

   (If `get` is unavailable for the key, fall back to method 1 plus the pattern table above.)

3. The ISC web UI's **"All Patterns"** tab on a service page shows inherited rows — that's the human-friendly cross-check.

4. `isc -e <env> conf <pattern> blame` (no key argument) shows the audit trail — who set each conf and when. Useful when recency matters, but it can 502 server-side, so treat it as best-effort.

## Pumpkin client addr vars specifically

When a Ruby/Go client needs a service address, the env var name choice matters — there are TWO naming families, and a Spice client and an RPC client for the same service resolve different names:

- `Pumpkin::RPC::Client` (pbgen style): the **canonical** name for a pumpkin package is `RPC_` + package path uppercased, dots → underscores, + `_ADDR` (e.g. package `instacart.fulfillment.domains.dispatch.v1` → `RPC_INSTACART_FULFILLMENT_DOMAINS_DISPATCH_V1_ADDR`). `Pumpkin::RPC::Client#hostname` (`pumpkin/pumpkin-ruby/lib/pumpkin/rpc/client.rb`) falls back to exactly this name when the `on:` ENV passed to `connects_to_service` is nil. Packages also have **legacy short** names set as plain ISC confs (e.g. `RPC_INSTACART_DISPATCH_V1_ADDR`).
- `Pumpkin::Spice::Client` (`pumpkin/pumpkin-ruby-spice/lib/pumpkin/spice/client.rb`, `canonical_env_addr`): `SVC_` + service_name uppercased, dots/dashes → underscores, + `_ADDR`. E.g. service_name `"fulfillment-provider-service.fulfillment"` → `SVC_FULFILLMENT_PROVIDER_SERVICE_FULFILLMENT_ADDR` (exists on `*.customers-backend.customers` in prod/staging/dev pointing at the spice fqdn `rpc-fulfillment-provider-service-fulfillment[.staging|.dev].icprivate.com:50051`).
- Known coverage (as of 2026-11): `RPC_INSTACART_DISPATCH_V1_ADDR` is on the `*.customers` wildcard in prod/staging/dev (covers every customers service, api included); `RPC_INSTACART_FULFILLMENT_DOMAINS_DISPATCH_V1_ADDR` is only on the `worker.instacart.customers` pattern (covers worker variants but NOT `api.web.instacart.customers`).
- Before writing a new client, search BOTH naming families (and legacy short names) on the patterns covering every runtime the call will execute in (check the enqueueing job's `queue_as` — e.g. `queue_as :high` runs on `high.worker.instacart.customers`).

## Before proposing a tf-instacart change

- Most RPC addr confs on customers services are manual ISC entries, NOT Terraform-managed. Grep tf-instacart for the key and for the service's wildcard patterns before assuming a stack owns it.
- customers stacks typically have only two Atlantis workspaces — `dev` and `default` (production). Staging confs on those services are usually manual and cannot be managed by those stacks at all.
- tf-instacart repo rules: no local plan/apply; add isc_conf resources to the existing stack that owns the service (exemplar: `groups/fulfillment/fulfillment-providers/rpc-confs.tf`, and `groups/customers/boba/isc.tf` + per-env `terraform.{dev,prod,staging}.tfvars` for the variable pattern).
- isc_conf values only reach running tasks at DEPLOY time — a new/changed conf needs a service redeploy to take effect.

## Workflow summary

1. `isc -e <env> conf <service> search -k <KEY>` for the direct view.
2. If empty, search the covering patterns: the base service name, `*.<base service>`, and `*.<org>` (e.g. `*.customers`).
3. Confirm with `isc conf get` on the concrete service (or the ISC UI All Patterns tab).
4. Repeat per environment (`production`, `staging`, `development`) — coverage can differ.
5. Only then conclude anything about provisioning or plan a change.
