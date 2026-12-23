---
name: sns-hub-publish
description: >-
  Provides publishing and testing of messages against the Instacart hub SNS
  topic (instacart-hub-publish), including SNS:Publish AuthorizationError
  diagnosis, dev-account AWS credentials, and filter-policy-safe test
  publishes. Use when: publishing to the hub topic, running integration tests
  that publish hub events, hitting "no resource-based policy allows the
  SNS:Publish action" (or any SNS:Publish AuthorizationError) on the hub
  topic, or needing dev-account AWS credentials for SNS testing.
---

# SNS hub publish

## Topic ARNs and accounts

The topic's resource policy contains no grant that authorizes human publishers from outside the topic's own AWS account: its default statement is scoped to the topic's account, and the only cross-account publisher grant is for the databricks/dataeng accounts. The caller's account must match:

| Environment | Topic ARN | AWS account |
|---|---|---|
| dev | `arn:aws:sns:us-east-1:856735595868:instacart-hub-publish-dev` | 856735595868 (Instacart Dev) |
| staging | `arn:aws:sns:us-east-1:143926955519:instacart-hub-publish-stg` | 143926955519 (prod account) |
| prod | `arn:aws:sns:us-east-1:143926955519:instacart-hub-publish` | 143926955519 — humans have no publish grant |

Topic policy: `groups/infra/pub-sub-hub/hub.tf` in the tf-instacart repo (`sns_topic_policy_document`). The only cross-account publisher grant (`AllowDataEngPublish`) is for databricks/dataeng accounts, not humans.

## Identity requirements

The Okta `Developer` role (and every Developer-family role that inherits it, e.g. `Developer-Fulfillment`) carries the identity grant `snsHubPublishDevelopment` in `core/105-okta/role-developer.tf` in the tf-instacart repo — `sns:Publish` on the **dev** topic and `catalog_outsource_task_updates-dev` only. There is no human grant for the stg or prod hub topics.

## Diagnosing publish failures

Establish which identity the failing process is actually using before interpreting the error: run `aws sts get-caller-identity` in the same environment the failing process runs in, and compare the returned `Account` and `Arn` with the topic's account in the table above. That comparison picks the branch:

- **Caller account ≠ topic account** — a cross-account publish can only be authorized by the topic's resource policy, and the hub topics' only cross-account publisher grant covers the databricks/dataeng accounts, not humans. Typical case: a prod-account `Developer` role publishing to the dev topic — the identity grant names the topic ARN, but identity grants don't authorize cross-account requests. Fix: get credentials in the topic's account (below).
- **Caller account = topic account** — a same-account publish is allowed when either the identity policy or the topic policy allows it, and the error wording usually points at the identity side: the role lacks the `snsHubPublishDevelopment` grant (staging/prod hub topics, or a role outside the Developer family). For staging this needs a tf-instacart PR adding the stg topic ARN to `snsHubPublishDevelopment` in `core/105-okta/role-developer.tf` (add to the existing statement's `resources`; the grant lives in the role's customer-managed policy, whose per-policy limit is 6,144 characters, so extend the existing statement rather than adding another policy). Prod publish from humans is intentionally not granted. If the account matches and the role should carry the grant but publishing still fails, look for an explicit deny in an attached policy, a permissions boundary, or an SCP before proposing IAM changes.

The AuthorizationError wording names which policy type AWS reported as the blocker — "no resource-based policy allows the SNS:Publish action" (topic policy) vs "no identity-based policy allows the SNS:Publish action" (identity policy) — but a request denied by both policy types can be reported either way, so treat it as corroboration, not the branch selector.

## Getting dev-account credentials

```bash
isc login aws --account development --role Developer --profile development
aws sts get-caller-identity --profile development   # Account must be 856735595868
```

The `development` profile is written by the isc CLI to the shared credentials file `~/.aws/credentials` — `isc login aws` always persists the session keys there, there is no non-persisting mode. The file holds live session credentials until they expire, so keep it owner-only (`chmod 600 ~/.aws/credentials`) and remove the `[development]` block from it when testing is done so the keys aren't left on disk or captured by backups; sessions expire within a few hours regardless. Rerun the login on `ExpiredToken`. The saved Okta session usually lets the login complete without MFA prompts.

The login alone is not enough. Every process that publishes to the hub topic — CLI, test runner, or app under test — must resolve credentials to the dev account at launch. Hub publish clients built on AWS SDK v1 (`session.NewSession()`, e.g. pumpkin-go's `hub.NewHubPublishClient`) read credentials in this order: exported `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`/`AWS_SESSION_TOKEN` env vars first (including the legacy `AWS_ACCESS_KEY`/`AWS_SECRET_KEY` aliases, and a web-identity token file if one is set), then the profile named by `AWS_PROFILE`, else the `default` profile — typically a prod-account login. Exported static keys win over `AWS_PROFILE`, and each test run is a fresh process, so clear every variable that outranks the profile and set it in the same invocation, every time:

```bash
env -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u AWS_SESSION_TOKEN \
  -u AWS_ACCESS_KEY -u AWS_SECRET_KEY \
  -u AWS_WEB_IDENTITY_TOKEN_FILE -u AWS_ROLE_ARN -u AWS_ROLE_SESSION_NAME \
  -u AWS_DEFAULT_PROFILE \
  AWS_PROFILE=development <command that runs the test suite>
```

Verify with the same variable set the publishing process will run under — with these cleared, the CLI and an SDK v1 session resolve the same profile:

```bash
env -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u AWS_SESSION_TOKEN \
  -u AWS_ACCESS_KEY -u AWS_SECRET_KEY \
  -u AWS_WEB_IDENTITY_TOKEN_FILE -u AWS_ROLE_ARN -u AWS_ROLE_SESSION_NAME \
  -u AWS_DEFAULT_PROFILE \
  AWS_PROFILE=development aws sts get-caller-identity   # Account must be 856735595868 for the dev topic
```

## Publishing without disturbing consumers

Every hub subscription has a filter policy: `routing_keys` must be in the queue's event types (plus `ping`), and a `properties` message attribute must exist. To send a connectivity test that SNS accepts but delivers to **no consumer queue**, omit the `routing_keys` message attribute:

```bash
aws sns publish --profile development --region us-east-1 \
  --topic-arn arn:aws:sns:us-east-1:856735595868:instacart-hub-publish-dev \
  --message '{"test":"hub-publish-check"}'
```

Pass `--region us-east-1` explicitly: the topic ARN doesn't select the CLI's endpoint, so a profile with no configured region fails before publishing. A returned `MessageId` shows SNS accepted the publish. To actually exercise a consumer, set both filter attributes as a JSON map of `DataType`/`StringValue` — `routing_keys` = an event type the target queue subscribes to, `properties` = the hub envelope's properties object, JSON-encoded as a string. SNS fan-out applies: **every** subscription whose filter matches receives the message, not just the target queue — an event type shared by other dev consumers (or `ping`, which every subscription accepts) reaches all of them. Confirm which subscriptions filter on the chosen event type before publishing a real payload, and prefer a dedicated event type or the attribute-less probe above when other consumers are live:

```bash
aws sns publish --profile development --region us-east-1 \
  --topic-arn arn:aws:sns:us-east-1:856735595868:instacart-hub-publish-dev \
  --message '<hub message envelope JSON>' \
  --message-attributes '{"routing_keys":{"DataType":"String","StringValue":"<event_type>"},"properties":{"DataType":"String","StringValue":"{\"priority\":\"0\"}"}}'
```
