# examples/multi-account/hub

The hub half of the Phase 3 cross-account composition: `modules/detection`
+ `modules/orchestrator` deployed in a dedicated security-tooling
account. Full contract: [docs/plan-phase3.md](../../../docs/plan-phase3.md),
[CLAUDE.md](../../../CLAUDE.md).

## Prerequisite: Security Hub delegated administration

This account must already be registered as the Security Hub delegated
administrator for the organization, with member accounts auto-enrolled
and finding aggregation configured. That is an AWS Organizations-level
administrative action, not a per-account resource, and is out of this
repo's Terraform on purpose (see `docs/plan-phase3.md` §7). Once it's
configured, `modules/detection`'s EventBridge rule automatically receives
finding-import events for every member account's findings, no
per-account detection wiring needed.

## What this deploys

Same orchestrator as `examples/single-account`, minus any local
remediation modules: a dedicated hub account isn't expected to run the
kind of workloads S3.8/EC2.2 apply to. In `contain` mode, the
orchestrator assumes `icekill-<environment>-spoke-remediation` in
whichever account a finding's `AwsAccountId` names, which must be
deployed there via `examples/multi-account/spoke`.

## Usage

```bash
cd examples/multi-account/hub
terraform init
terraform plan -var="region=us-east-1"
terraform apply -var="region=us-east-1"
```

Take note of the `orchestrator_role_arn` output: every
`examples/multi-account/spoke` deployment needs it as
`hub_orchestrator_role_arn`.

`remediation_mode` should stay `detect` until every member account you
expect to remediate has its spoke stack deployed and trusting this
account's orchestrator role; see CLAUDE.md's workflow status contract
before switching to `contain`.

## Outputs

| Name | Description |
|---|---|
| `orchestrator_role_arn` | Hand this to every spoke deployment. |
| `orchestrator_lambda_function_name` | |
| `orchestrator_log_group_name` | |
| `detection_event_rule_name` | |
