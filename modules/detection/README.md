# modules/detection

EventBridge rule that matches Security Hub finding-import events for the
two controls this repo covers (S3.8, EC2.2) and invokes the orchestrator
Lambda. Full contract: [docs/plan-phase1.md](../../docs/plan-phase1.md) §4.1,
[CLAUDE.md](../../CLAUDE.md).

## Contents

- `main.tf`: `aws_cloudwatch_event_rule`, `aws_cloudwatch_event_target`,
  `aws_lambda_permission`.
- `variables.tf`, `outputs.tf`, `versions.tf`
- `tests/detection.tftest.hcl`: native `terraform test` using a mocked
  `aws` provider, no real credentials required.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `environment` | string | `"dev"` | Used in resource naming and tags. |
| `remediation_mode` | string | `"detect"` | Must match the orchestrator's. `contain` also matches `NOTIFIED` findings; other modes match `NEW` only. |
| `orchestrator_lambda_arn` | string | (required) | ARN of the orchestrator Lambda to invoke. Pass `module.orchestrator.lambda_function_arn`. |
| `orchestrator_lambda_name` | string | (required) | Name of the orchestrator Lambda, used to scope the invoke permission. Pass `module.orchestrator.lambda_function_name`. |

This module takes the orchestrator's ARN and name as inputs rather than
looking them up, to avoid a dependency cycle between the two modules. It
also owns the `aws_lambda_permission` granting EventBridge invoke rights,
since that permission is naturally the caller's to grant, not the
callee's to request.

## Outputs

| Name | Description |
|---|---|
| `event_rule_arn` | |
| `event_rule_name` | |

## Prerequisite: consolidated control findings

The event pattern matches on `detail.findings[].Compliance.SecurityControlId`
(`"S3.8"`, `"EC2.2"`), the consolidated-controls field, not the legacy
`GeneratorId`. If the target account has consolidated control findings
disabled, this rule will not match anything. This is a deployment
prerequisite to check in the target account, not something this module
tries to detect or work around.

## Running the tests

Run for real with terraform 1.15.8: 6/6 passing.

```bash
terraform init
terraform test
```
