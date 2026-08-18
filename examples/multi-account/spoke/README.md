# examples/multi-account/spoke

The spoke half of the Phase 3 cross-account composition, applied once per
member account. Full contract:
[docs/plan-phase3.md](../../../docs/plan-phase3.md) §6,
[CLAUDE.md](../../../CLAUDE.md).

## What this deploys

The same two remediation modules `examples/single-account` uses
(`modules/remediation-s3-public-access`, `modules/remediation-ec2-default-sg`),
plus `modules/spoke-remediation-role`: the IAM role that lets the hub
account's orchestrator reach into this account and invoke them.

## Usage

Deploy `examples/multi-account/hub` first and note its
`orchestrator_role_arn` output. Then, in each member account, with that
account's own credentials:

```bash
cd examples/multi-account/spoke
terraform init
terraform plan \
  -var="region=us-east-1" \
  -var="hub_orchestrator_role_arn=arn:aws:iam::<hub-account-id>:role/killice-dev-orchestrator"
terraform apply \
  -var="region=us-east-1" \
  -var="hub_orchestrator_role_arn=arn:aws:iam::<hub-account-id>:role/killice-dev-orchestrator"
```

`environment` must match the value used for the hub deployment: the
hub's orchestrator derives this account's spoke role ARN from
`AwsAccountId` + `environment` at runtime, not from any Terraform-level
wiring between the two stacks.

This is a separate Terraform composition from the hub on purpose, not a
provider alias inside one run: applying it per-account, with that
account's own credentials, mirrors how multi-account organizations
actually manage this (a spoke stack per member account, not one
Terraform run holding assume-role rights into every account in the org).

## Outputs

| Name | Description |
|---|---|
| `s3_remediation_document_name` | |
| `ec2_remediation_document_name` | |
| `spoke_remediation_role_arn` | For visibility only; not consumed by any Terraform wiring. |
