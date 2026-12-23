# modules/remediation-ec2-default-sg

SSM Automation document implementing the real fix for Security Hub control
**EC2.2** (the VPC default security group should not allow inbound or
outbound traffic). Deployed standalone in whichever account it needs to
run in; `modules/orchestrator` reaches it in `contain` mode by assuming
that account's `modules/spoke-remediation-role`, which is granted
permission on this document's ARN specifically (see
`examples/single-account` or `examples/multi-account/spoke` for the
wiring). Also invocable manually, for testing. Full contract:
[docs/plan-phase1.md](../../docs/plan-phase1.md) §4.4,
[docs/plan-phase2.md](../../docs/plan-phase2.md),
[docs/plan-phase3.md](../../docs/plan-phase3.md), [CLAUDE.md](../../CLAUDE.md).

## Contents

- `main.tf`: `aws_ssm_document`, execution `aws_iam_role`/policy.
- `variables.tf`, `outputs.tf`, `versions.tf`
- `documents/ec2-default-sg.yaml.tpl`: the Automation document itself,
  rendered via `templatefile()` so the IAM role's ARN (only known at
  apply time) can be baked in as the `AutomationAssumeRole` parameter's
  default.
- `scripts/verify_no_rules.py`: the final check, embedded into the
  document. Unit-tested in `tests/test_verify_no_rules.py`.
- `tests/remediation-ec2-default-sg.tftest.hcl`: native `terraform test`
  using a mocked `aws` provider.

## What the document does

1. Describes the security group to get its current `IpPermissions` and
   `IpPermissionsEgress`. The EC2 API has no "revoke all" call; you have
   to describe first, then revoke the exact rule sets returned.
2. Revokes every ingress rule found, then every egress rule found. Both
   steps use `onFailure: Continue`, because `RevokeSecurityGroupIngress`/
   `Egress` reject a call with an empty rule list, which happens when the
   group already has no rules in that direction (already EC2.2-compliant,
   not an actual failure).
3. Describes the group again, for evidence.
4. Runs `scripts/verify_no_rules.py`, which fails the execution if any
   rule is left. `onFailure: Continue` hides every revoke error, not only
   the empty-list one, so this step is what makes a denied revoke visible.

The document only ever removes rules. Its IAM role has no
`AuthorizeSecurityGroup*` permission at all.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `environment` | string | `"dev"` | Used in resource naming and tags. |

## Outputs

| Name | Description |
|---|---|
| `automation_document_name` | |
| `automation_document_arn` | Wired into `modules/spoke-remediation-role`'s `automation_document_arns`, which is what actually grants a spoke role permission to start this document. |
| `automation_role_arn` | The document's own execution role (what the automation's steps run as). Wired into `modules/spoke-remediation-role`'s `automation_role_arns`. |

## Testing it manually

Independent of the orchestrator, the document can be invoked directly,
against a real (ideally throwaway) default security group:

```bash
aws ssm start-automation-execution \
  --document-name icekill-dev-remediate-ec2-2 \
  --parameters GroupId=sg-0123456789abcdef0
```

A Security Hub EC2.2 finding's `Resources[0].Id` is the group's ARN
(`arn:aws:ec2:region:account:security-group/sg-...`); extract the
`sg-...` portion to get `GroupId`.

## Running the tests

Run for real with terraform 1.15.8: 5/5 passing (unchanged by Phase 3;
this module itself has no cross-account concerns, only the role that
invokes it does).

```bash
terraform init
terraform test
```
