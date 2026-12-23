---
name: redis-find-instance
description: Find which Redis/valkey instance backs a service or Sidekiq queue in a given environment (via isc conf), map it to its terraform/instance size in tf-instacart, and check its memory in Datadog. Use when a log says "Dropped job ... due to high Redis memory usage", a queue is backed up, or the user asks "which Redis does service X use" / "how to increase redis memory".
---

# Find the Redis instance behind a service/queue

## 1. Identify the service and queue from the log

A `Dropped job: <JobClass> in queue '<queue>' due to high Redis memory usage` log comes from `InstacartCore::SidekiqMiddleware::DropIfRedisFull` (customers-backend: `dependencies/instacart-core-ruby/lib/instacart_core/sidekiq_middleware/drop_if_redis_full.rb`). It is a Sidekiq **client** middleware, so the log's service tells you which app's enqueue was dropped; the memory check runs against that job's Redis pool. Thresholds: >=80% of maxmemory drops droppable jobs ("standard"), >=90% drops everything ("critical" — message says "critical Redis memory usage").

Scope check (Wittycart, `quickwit_aggregate_logs` or `quickwit_search_logs`): search `"high Redis memory usage"` in the relevant quickwit index, group by `cluster` / `service`. Many different queues dropping at once means a shared pool (usually `ALL__SIDEKIQ_REDIS_URL`), not a domain-specific one.

## 2. Get the Redis URL from isc conf

```bash
isc conf -e <environment> <service-shortname> search -k REDIS_URL --as-json --reason "debugging"
```

- `-e` goes right after `conf` (env values: development, staging, production). Service name has no environment suffix, e.g. `customers-backend` — pattern matches like `*.customers-backend.customers` return the confs.
- Key naming: conf `env/<PREFIX>__<KEY>` becomes ruby `CONF["KEY"]` (`Domain::Conf` reads `ENV` vars prefixed `<domain>__` or `ALL__`). `env/ALL__SIDEKIQ_REDIS_URL` is the shared Sidekiq pool every default-pool domain uses (`domain_jobs_redis_selector default_pool: SIDEKIQ_REDIS_POOL`); a domain can override with `env/<DOMAIN>__SIDEKIQ_REDIS_URL` or `<DOMAIN>__KV_REDIS_URL`. The most specific pattern wins.
- To check which value actually applies to one role, use `isc conf -e <env> <full.service.role> get env/<KEY>`.
- **Gotcha:** override keys can live under a broader pattern than the app's own (e.g. customers-backend domain overrides live under `*.customers`, not `*.customers-backend.customers`). Searching only the app shortname can miss them and point you at the wrong cluster. Always run the search with the `'*'` wildcard service as well and compare which value the specific role actually resolves to. Also verify the mapping in Datadog per-cluster (`autoscaling_group:<cluster>-<env>-valkey-data-node`) before concluding which cluster is full — the ASG tag on the metric is authoritative.

## 3. Map the URL to infrastructure

Two endpoint shapes:

- `redis://<name>.<group>.blitz-<env>...instacart.tools:6379` — blitz proxy fronting a **self-hosted valkey** cluster.
- `redis://<name>.<hash>.ng.0001.use1.cache.amazonaws.com` — ElastiCache.

Find the terraform (repo at `/home/bento/tf-instacart`):

```bash
grep -rln "<short-cluster-name>" /home/bento/tf-instacart/groups | grep -v tfvars
```

- `sh-valkey-<name>.tf` defines the valkey cluster (sentinel config, `maxmemory_policy`, datadog monitoring, instance type var).
- `blitz-<name>.tf` defines the blitz proxy in front of it.
- Instance size: `sh_valkey_<name>_instance_type` in `terraform.<env>.tfvars` in the same dir. Owner is in a comment at the top of the tf file.
- To raise memory: PR bumping the instance type var for that env. Note `maxmemory_policy = "noeviction"` on Sidekiq brokers means a full broker OOMs writes — the only way to hold more backlog is a bigger node.

## 4. Check memory in Datadog

Query `redis.mem.used` and `redis.mem.maxmemory` (`mcp__datadog__get_datadog_metric`), grouped by `host`, filtered on the cluster:

```
max:redis.mem.used{autoscaling_group:<asg-wildcard>} by {host}
max:redis.mem.maxmemory{autoscaling_group:<asg-wildcard>} by {host}
```

- To discover ASG/cluster names first, call `mcp__datadog__get_datadog_metric_context` on `redis.mem.used` with `tag_filter` (e.g. `dev`) and `include_tag_values: true` — it lists `autoscaling_group` / `cluster_name` / `cacheclusterid` values.
- Gotcha: combining `env:development AND <wildcard-tag>` in one filter can return no data; filter on the wildcard tag alone.
- Timeseries of `redis.mem.used` by host over 72h with hourly max rollup shows whether it's a spike or a linear backlog climb (linear climb = enqueue outpacing drain; resizing alone only buys time).

## 5. Confirm reachability if needed

Dev/staging Redis endpoints are VPC-only — `redis-cli`/ruby from the dev box will time out. Use `isc console`/`isc shell` into a dev service of the app to run `Redis.new(url: ...).info` read-only checks, or rely on Datadog.
