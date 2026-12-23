# modules/spoke-remediation-role

IAM role letting a hub account's orchestrator Lambda reach into this
account to invoke its local SSM Automation remediation documents. This
is what makes `contain` mode work across accounts (or, for
`examples/single-account`, within one account acting as its own spoke).
Full contract: [docs/plan-phase3.md](../../docs/plan-phase3.md) §5,
[CLAUDE.md](../../CLAUDE.md).

## Why this is a separate role from the others

Three distinct roles are in play per account with this deployed, each
with a narrower job than the last:

1. The hub orchestrator's own role (`modules/orchestrator`, unrelated to
   this module) is what the *Lambda* runs as.
2. **This module's role** is what lets the hub *reach into* an account at
   all: trusts exactly `hub_orchestrator_role_arn`, can only
   `ssm:StartAutomationExecution` on the document ARNs passed in and
   `iam:PassRole` on those documents' own roles, to SSM only.
3. Each SSM document's own `AutomationAssumeRole`
   (`modules/remediation-s3-public-access` /
   `modules/remediation-ec2-default-sg`) is what the *document's steps*
   run as once started; unrelated to how the document got invoked.

Conflating any two of these would blur "who can trigger remediation" with
"what remediation is allowed to do."

## The name is load-bearing

The role's name (`icekill-<environment>-spoke-remediation`) is not just a
naming-convention nicety: `modules/orchestrator`'s `handler.py` derives
this exact ARN at runtime from the finding's `AwsAccountId` and its own
`environment`, rather than having it wired in explicitly (that wouldn't
scale to "any account in an organization"; see
`docs/plan-phase3.md` §4). Renaming this resource breaks every
cross-account remediation call until the next contain-mode failure
surfaces it.

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `environment` | string | `"dev"` | Must match the value used for the hub's orchestrator deployment. |
| `hub_orchestrator_role_arn` | string | (required) | The only principal trusted to assume this role. |
| `automation_document_arns` | list(string) | (required, non-empty) | This account's own remediation document ARNs. |
| `automation_role_arns` | list(string) | (required, non-empty, no wildcards) | The IAM roles those documents run as. |

## Outputs

| Name | Description |
|---|---|
| `spoke_role_arn` | Not consumed by any Terraform wiring; matches what the orchestrator derives at runtime. Exposed for visibility/debugging. |
| `spoke_role_name` | |

## Running the tests

```bash
terraform init
terraform test
```
