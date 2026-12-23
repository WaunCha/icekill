# modules/orchestrator

Lambda function invoked by `modules/detection`'s EventBridge rule. Parses
the incoming Security Hub finding and, depending on `remediation_mode`:

- `detect`: logs the action it would take, marks the finding `NOTIFIED`.
  Never mutates anything, never assumes a role.
- `contain`: assumes `icekill-<environment>-spoke-remediation` in the
  finding's own account (its `AwsAccountId`, which may or may not be
  this Lambda's own account) and invokes the matching SSM Automation
  document there for real (`modules/remediation-s3-public-access` for
  S3.8, `modules/remediation-ec2-default-sg` for EC2.2). Marks the
  finding `NOTIFIED` once the document has started; Security Hub sets
  `RESOLVED` itself when the control passes. Leaves the status unchanged
  if the assume or the SSM call fails. Uses the finding's own region.
  Skips `NOTIFIED` findings it did not set itself, and its own for an
  hour after starting a fix (see "Loop protection" in CLAUDE.md).
- `auto`: still an unimplemented placeholder, same as Phase 1. Logs "not
  implemented", marks `NOTIFIED`, mutates nothing.

Full contract: [docs/plan-phase1.md](../../docs/plan-phase1.md) §4.2,
[docs/plan-phase2.md](../../docs/plan-phase2.md),
[docs/plan-phase3.md](../../docs/plan-phase3.md), [CLAUDE.md](../../CLAUDE.md).

## Contents

- `main.tf`: Lambda function, IAM role and policy, CloudWatch log group,
  `archive_file` packaging of `src/`.
- `variables.tf`, `outputs.tf`, `versions.tf`
- `src/handler.py`: the handler itself, boto3 and stdlib only.
- `tests/test_handler.py`: Python unit tests (`unittest`, no third-party
  test dependencies), mocks the Security Hub and STS clients and the
  `boto3.Session` a successful assume-role builds an SSM client from;
  makes no real AWS calls.
- `tests/orchestrator.tftest.hcl`: native `terraform test` using a mocked
  `aws` provider, no real credentials required.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `environment` | string | `"dev"` | Used in resource naming and tags, and to derive the spoke role ARN this Lambda assumes in `contain` mode. Must match every spoke deployment's `environment`. |
| `remediation_mode` | string | `"detect"` | `detect`, `contain`, or `auto`. Must stay `detect` in every default deployment; see CLAUDE.md. |
| `log_level` | string | `"INFO"` | Python logging level. |
| `lambda_log_retention_days` | number | `30` | CloudWatch Logs retention for the orchestrator's log group. |
| `lambda_timeout_seconds` | number | `30` | Lambda timeout. |
| `lambda_memory_size_mb` | number | `128` | Lambda memory allocation. |

No input names or maps the accounts/documents this orchestrator can
reach: as of Phase 3, that's a naming convention (see
`docs/plan-phase3.md` §4), not explicit per-deployment wiring, so it
scales to any account in an organization without touching this module's
Terraform every time a new member account joins.

## Outputs

| Name | Description |
|---|---|
| `lambda_function_arn` | Consumed by `modules/detection` as the EventBridge target. |
| `lambda_function_name` | |
| `iam_role_arn` | Consumed as `hub_orchestrator_role_arn` by every `modules/spoke-remediation-role` deployment. |
| `log_group_name` | |

## IAM

`securityhub:BatchUpdateFindings` and its own log group, always.
`sts:AssumeRole`, scoped to `arn:aws:iam::*:role/icekill-<environment>-spoke-remediation`
(account ID wildcarded, since it's unknowable in advance for an org-wide
pipeline; the role *name* is not wildcarded, which is the actual security
boundary), only when `remediation_mode` isn't `detect`: a `detect`-only
deployment gets no cross-account capability at all. No direct
`ssm:StartAutomationExecution` in this module's own role as of Phase 3;
that permission, and the `iam:PassRole` that goes with it, live in each
target account's spoke role instead.

## Running the tests

Both suites have actually been run (terraform 1.15.8, python 3.12.10)
and pass: 7/7 `terraform test` runs, 25/25 `unittest` cases. Running
`terraform test` under a mocked provider surfaced real bugs manual review
missed more than once (Phase 1's `aws_iam_policy_document` mocking issue,
Phase 2's mocked-ARN-format issue on `command = apply`); see the comments
in `main.tf` and `tests/*.tftest.hcl` for what they were and how they
were fixed. Phase 3's cross-account assume-role logic is unit-tested
with mocked STS/SSM clients, not integration-tested against a real
second account; see `docs/plan-phase3.md` §8 for why that gap exists and
what it would take to close it.

```bash
# Python unit tests, from the repo root
python -m unittest modules.orchestrator.tests.test_handler -v

# Terraform native tests, from this directory
terraform init
terraform test
```
