# modules/remediation-s3-public-access

**Status:** planned, not yet implemented (see [docs/plan-phase1.md](../../docs/plan-phase1.md)).

SSM Automation document implementing the real fix for Security Hub control
**S3.8** (S3 Block Public Access should be enabled). Written and deployed
in Phase 1, but not wired to the orchestrator Lambda; nothing invokes it
yet. Invocation is a Phase 2+ (`contain`/`auto` mode) concern.

Expected contents once implemented: `main.tf` (`aws_ssm_document`,
execution `aws_iam_role`/policy scoped to
`s3:PutBucketPublicAccessBlock`/`s3:GetBucketPublicAccessBlock`),
`variables.tf`, `outputs.tf`, `versions.tf`, `documents/s3-public-access.yaml`.
