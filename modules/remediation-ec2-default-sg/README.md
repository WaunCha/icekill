# modules/remediation-ec2-default-sg

**Status:** planned, not yet implemented (see [docs/plan-phase1.md](../../docs/plan-phase1.md)).

SSM Automation document implementing the real fix for Security Hub control
**EC2.2** (the VPC default security group should not allow inbound or
outbound traffic). Written and deployed in Phase 1, but not wired to the
orchestrator Lambda; nothing invokes it yet. Invocation is a Phase 2+
(`contain`/`auto` mode) concern.

Expected contents once implemented: `main.tf` (`aws_ssm_document`,
execution `aws_iam_role`/policy scoped to
`ec2:RevokeSecurityGroupIngress`/`ec2:RevokeSecurityGroupEgress`/
`ec2:DescribeSecurityGroups`), `variables.tf`, `outputs.tf`, `versions.tf`,
`documents/ec2-default-sg.yaml`.
