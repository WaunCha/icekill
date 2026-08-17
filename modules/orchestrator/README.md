# modules/orchestrator

Lambda function invoked by `modules/detection`'s EventBridge rule. Parses
the incoming Security Hub finding, logs the action it would take, and
updates the finding's workflow status to `NOTIFIED` so it does not
re-trigger. Performs no infrastructure mutation in Phase 1 regardless of
`remediation_mode`. Full contract: [docs/plan-phase1.md](../../docs/plan-phase1.md) §4.2,
[CLAUDE.md](../../CLAUDE.md).

## Contents

- `main.tf`: Lambda function, IAM role and policy, CloudWatch log group,
  `archive_file` packaging of `src/`.
- `variables.tf`, `outputs.tf`, `versions.tf`
- `src/handler.py`: the handler itself, boto3 and stdlib only.
- `tests/test_handler.py`: Python unit tests (`unittest`, no third-party
  test dependencies), mocks the Security Hub client, makes no real AWS
  calls.
- `tests/orchestrator.tftest.hcl`: native `terraform test` using a mocked
  `aws` provider, no real credentials required.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `environment` | string | `"dev"` | Used in resource naming and tags. |
| `remediation_mode` | string | `"detect"` | `detect`, `contain`, or `auto`. Must stay `detect` in Phase 1; see CLAUDE.md. |
| `log_level` | string | `"INFO"` | Python logging level. |
| `lambda_log_retention_days` | number | `30` | CloudWatch Logs retention for the orchestrator's log group. |
| `lambda_timeout_seconds` | number | `30` | Lambda timeout. |
| `lambda_memory_size_mb` | number | `128` | Lambda memory allocation. |

## Outputs

| Name | Description |
|---|---|
| `lambda_function_arn` | Consumed by `modules/detection` as the EventBridge target. |
| `lambda_function_name` | |
| `iam_role_arn` | |
| `log_group_name` | |

## Running the tests

Both suites have actually been run (terraform 1.15.8, python 3.12.10)
and pass: 4/4 `terraform test` runs, 10/10 `unittest` cases. Running
`terraform test` under a mocked provider surfaced two real bugs a manual
review missed; see the comments in `main.tf` and `tests/*.tftest.hcl` for
what they were and how they were fixed.

```bash
# Python unit tests, from the repo root
python -m unittest modules.orchestrator.tests.test_handler -v

# Terraform native tests, from this directory
terraform init
terraform test
```

## What this module deliberately does not do

No `ssm:StartAutomationExecution` permission and no call to it in
`src/handler.py`. Wiring the orchestrator to actually invoke
`modules/remediation-s3-public-access` / `modules/remediation-ec2-default-sg`
is a Phase 2 change (`contain`/`auto` mode), not built here. See
[CLAUDE.md](../../CLAUDE.md) "What you must not change without asking."
