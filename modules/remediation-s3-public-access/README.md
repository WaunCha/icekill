# modules/remediation-s3-public-access

SSM Automation document implementing the real fix for Security Hub control
**S3.8** (S3 Block Public Access should be enabled). Written and deployed
in Phase 1, but not wired to the orchestrator Lambda; nothing invokes it
yet. Invocation is a Phase 2+ (`contain`/`auto` mode) concern. Full
contract: [docs/plan-phase1.md](../../docs/plan-phase1.md) §4.3,
[CLAUDE.md](../../CLAUDE.md).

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
| `automation_document_arn` | |
| `automation_role_arn` | Exposed so a later phase can wire the orchestrator to invoke this without re-deriving the role. |

## Testing it manually

The document is deployed standalone and can be invoked directly, against
a real (ideally throwaway) bucket:

```bash
aws ssm start-automation-execution \
  --document-name killice-dev-remediate-s3-8 \
  --parameters BucketName=your-test-bucket
```

## Running the tests

Terraform was not confirmed on PATH when this module was written (see
CLAUDE.md "Tooling availability"). Once it is:

```bash
terraform init
terraform test
```
