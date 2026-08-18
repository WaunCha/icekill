# modules/remediation-s3-public-access

SSM Automation document implementing the real fix for Security Hub control
**S3.8** (S3 Block Public Access should be enabled). Deployed standalone
in whichever account it needs to run in; `modules/orchestrator` reaches
it in `contain` mode by assuming that account's
`modules/spoke-remediation-role`, which is granted permission on this
document's ARN specifically (see `examples/single-account` or
`examples/multi-account/spoke` for the wiring). Also invocable manually,
for testing. Full contract: [docs/plan-phase1.md](../../docs/plan-phase1.md) §4.3,
[docs/plan-phase2.md](../../docs/plan-phase2.md),
[docs/plan-phase3.md](../../docs/plan-phase3.md), [CLAUDE.md](../../CLAUDE.md).

## Contents

- `main.tf`: `aws_ssm_document`, execution `aws_iam_role`/policy.
- `variables.tf`, `outputs.tf`, `versions.tf`
- `documents/s3-public-access.yaml.tpl`: the Automation document itself,
  rendered via `templatefile()` so the IAM role's ARN (only known at
  apply time) can be baked in as the `AutomationAssumeRole` parameter's
  default.
- `tests/remediation-s3-public-access.tftest.hcl`: native `terraform test`
  using a mocked `aws` provider.

## What the document does

1. Reads the bucket's current Block Public Access configuration (best
   effort; not fatal if none exists yet, since that is itself the S3.8
   finding).
2. Calls `PutPublicAccessBlock` with all four settings (`BlockPublicAcls`,
   `IgnorePublicAcls`, `BlockPublicPolicy`, `RestrictPublicBuckets`) set
   to `true`.
3. Reads the configuration back, for evidence that the fix took effect.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `environment` | string | `"dev"` | Used in resource naming and tags. |

## Outputs

| Name | Description |
|---|---|
| `automation_document_name` | |
| `automation_document_arn` | Wired into `modules/spoke-remediation-role`'s `automation_document_arns`, which is what actually grants a spoke role permission to start this document. |
| `automation_role_arn` | The document's own execution role (what the automation's steps run as). Not consumed by any other module; exposed for visibility. |

## Testing it manually

Independent of the orchestrator, the document can be invoked directly,
against a real (ideally throwaway) bucket:

```bash
aws ssm start-automation-execution \
  --document-name killice-dev-remediate-s3-8 \
  --parameters BucketName=your-test-bucket
```

## Running the tests

Run for real with terraform 1.15.8: 4/4 passing (unchanged by Phase 3;
this module itself has no cross-account concerns, only the role that
invokes it does).

```bash
terraform init
terraform test
```
