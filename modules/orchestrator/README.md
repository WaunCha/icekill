# modules/orchestrator

Lambda function invoked by `modules/detection`'s EventBridge rule. Parses
the incoming Security Hub finding and, depending on `remediation_mode`:

- `detect`: logs the action it would take, marks the finding `NOTIFIED`.
  Never mutates anything.
- `contain`: invokes the matching SSM Automation document for real
  (`modules/remediation-s3-public-access` for S3.8,
  `modules/remediation-ec2-default-sg` for EC2.2). Marks the finding
  `RESOLVED` on success; leaves it `NEW` on failure (no automation
  document configured for the control, or the SSM call itself errors).
- `auto`: still an unimplemented placeholder, same as Phase 1. Logs "not
  implemented", marks `NOTIFIED`, mutates nothing.

Full contract: [docs/plan-phase1.md](../../docs/plan-phase1.md) §4.2,
[docs/plan-phase2.md](../../docs/plan-phase2.md), [CLAUDE.md](../../CLAUDE.md).

## Contents

- `main.tf`: Lambda function, IAM role and policy, CloudWatch log group,
  `archive_file` packaging of `src/`.
- `variables.tf`, `outputs.tf`, `versions.tf`
- `src/handler.py`: the handler itself, boto3 and stdlib only.
- `tests/test_handler.py`: Python unit tests (`unittest`, no third-party
  test dependencies), mocks the Security Hub and SSM clients, makes no
  real AWS calls.
- `tests/orchestrator.tftest.hcl`: native `terraform test` using a mocked
  `aws` provider, no real credentials required.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `environment` | string | `"dev"` | Used in resource naming and tags. |
| `remediation_mode` | string | `"detect"` | `detect`, `contain`, or `auto`. Must stay `detect` in every default deployment; see CLAUDE.md. |
| `automation_documents` | map(string) | `{}` | Control ID to SSM Automation document name (e.g. `{"S3.8" = "killice-dev-remediate-s3-8"}`). Required non-empty when `remediation_mode` isn't `detect`. |
| `automation_document_arns` | list(string) | `[]` | The same documents' ARNs, for IAM policy scoping only. |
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

## IAM

`securityhub:BatchUpdateFindings` and its own log group, always.
`ssm:StartAutomationExecution`, scoped to exactly the ARNs in
`automation_document_arns`, only when that list is non-empty: a
`detect`-only deployment that never wires remediation modules in gets no
SSM permission at all. No `iam:PassRole`: the SSM documents embed their
`AutomationAssumeRole` as a document default, and `handler.py` never
overrides that parameter at invocation time. See the comment in `main.tf`
for the source this was checked against.

## Running the tests

Both suites have actually been run (terraform 1.15.8, python 3.12.10)
and pass: 8/8 `terraform test` runs, 14/14 `unittest` cases. Running
`terraform test` under a mocked provider surfaced real bugs manual review
missed, twice now (Phase 1's `aws_iam_policy_document` mocking issue, and
Phase 2's mocked-ARN-format issue on `command = apply`); see the comments
in `main.tf` and `tests/*.tftest.hcl` for what they were and how they
were fixed.

```bash
# Python unit tests, from the repo root
python -m unittest modules.orchestrator.tests.test_handler -v

# Terraform native tests, from this directory
terraform init
terraform test
```
