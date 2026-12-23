# Phase 3 Implementation Plan

> Superseded in part: `contain` mode no longer sets `RESOLVED`, and the
> spoke role now has `iam:PassRole` on the documents' roles. See
> "Workflow status contract" in [CLAUDE.md](../CLAUDE.md).

Status: **implementing.** Bigger architectural jump than Phase 2: this
changes the account topology, not just the orchestrator's behavior.
Several decisions here were made without a stop-and-confirm round (the
user said "keep going" rather than answer them), so they're written down
explicitly below for review rather than buried in commit messages.

## 1. Objective

One orchestrator, deployed once in a hub account, detects and (in
`contain` mode) remediates findings from every account in an
organization, not just its own account.

## 2. What research changed about the plan

Before writing anything, two things needed checking rather than guessing,
since a wrong assumption here means designing around a mechanism that
doesn't work:

- **Detection needs no changes.** Security Hub's delegated-administrator
  finding aggregation automatically includes member accounts' findings
  in the hub account's own `Security Hub Findings - Imported` EventBridge
  feed, once the org-level delegation is configured. `modules/detection`
  and its event pattern are untouched by this phase.
- **Containment is the hard part**, because fixing a resource means
  acting *in the account that resource lives in*, not the hub account.
  SSM has a native cross-account "delegated administrator" execution
  model (`StartAutomationExecution` with `TargetLocations`), but the
  specific IAM role names/trust policies for it came back from research
  as a synthesized summary, not a page I could point to with confidence,
  and it requires its own separate Organizations-level SSM delegation on
  top of Security Hub's. Given `docs/plan-phase1.md`'s own roadmap
  already said **"cross-account assume-role"**, not "SSM delegated
  administration," this plan uses a hand-rolled assume-role pattern
  instead: simpler, fully within this repo's own IAM (nothing to get
  wrong in an AWS-managed role name), and consistent with what was
  already committed to in writing before this phase started.

## 3. Architecture

```mermaid
flowchart TB
    subgraph Hub["hub account (examples/multi-account/hub)"]
        SH[Security Hub<br/>delegated administrator] -->|aggregated finding-import event, any member account| EB[EventBridge rule<br/>modules/detection, unchanged]
        EB --> L[Lambda orchestrator<br/>modules/orchestrator]
    end
    subgraph Spoke["each member account (examples/multi-account/spoke)"]
        SPOKE[spoke-remediation-role<br/>trusts hub orchestrator role] --> DOCS[SSM Automation documents<br/>same two modules as before]
    end
    L -->|"sts:AssumeRole into\nicekill-&lt;env&gt;-spoke-remediation"| SPOKE
    L -.detect mode: log only, no assume-role.-> CW[CloudWatch Logs]
```

`examples/single-account` becomes the degenerate case of this same
pattern: hub and spoke are the same account, and the orchestrator assumes
a spoke role that trusts itself. One code path for both topologies, not
a special case for single-account.

## 4. Naming convention replaces explicit per-deployment wiring

Phase 2's `automation_documents` (map) and `automation_document_arns`
(list) inputs required wiring specific document names/ARNs into the
orchestrator at deploy time. That doesn't scale to "any account in an
org": nobody wants to update the hub's Terraform every time a new
member account joins. Phase 3 replaces explicit wiring with a naming
convention the orchestrator derives at runtime from data already in the
finding and its own `environment`:

- Spoke role ARN: `arn:aws:iam::<AwsAccountId>:role/icekill-<environment>-spoke-remediation`
- Document name: `icekill-<environment>-remediate-<control-suffix>`, where
  the suffix comes from a small explicit dict (`CONTROL_DOCUMENT_SUFFIXES`
  in `handler.py`), not a generic string transform, so adding a control
  with an unexpected format doesn't silently produce a wrong name.

`AwsAccountId` is a top-level field on every Security Hub finding
(separate from `Resources[].Id`), already present in every event; no new
data was needed to make this work.

The orchestrator's own IAM permission changes to match: `sts:AssumeRole`
scoped to `arn:aws:iam::*:role/icekill-<environment>-spoke-remediation`
(account ID wildcarded, since it's unknowable in advance for an org-wide
pipeline; the role *name* stays fully specific, which is the actual
security boundary here) instead of Phase 2's direct
`ssm:StartAutomationExecution`. Still conditional on
`remediation_mode != "detect"`, same least-privilege-by-default posture
as Phase 2.

## 5. New module: `modules/spoke-remediation-role`

Deployed once per account that has remediable resources (every member
account, and the hub account too if it also runs the kind of resources
S3.8/EC2.2 cover). IAM role trusting exactly one principal
(`hub_orchestrator_role_arn`, an input), with `ssm:StartAutomationExecution`
scoped to that account's own local `remediation-s3-public-access` /
`remediation-ec2-default-sg` document ARNs. This is a third, distinct
role from the other two already in play per account: the hub
orchestrator's own role (exists, unrelated), this new spoke role (lets
the hub *reach into* the account), and each SSM document's own
`AutomationAssumeRole` (lets the *document itself* call S3/EC2 APIs,
unchanged from Phase 1). Conflating any two of these would break the
separation between "who can trigger remediation" and "what remediation
is allowed to do."

## 6. Compositions

- `examples/single-account`: adds a local `spoke-remediation-role`
  deployment, self-trusting (`hub_orchestrator_role_arn =
  module.orchestrator.iam_role_arn`, same account). Proves the hub/spoke
  code path works without a real second account.
- `examples/multi-account/hub`: `modules/detection` +
  `modules/orchestrator` only. No local remediation modules: a dedicated
  security-tooling hub account is assumed not to run the kind of
  workloads S3.8/EC2.2 apply to. Outputs the orchestrator's role ARN, to
  be handed to every spoke deployment.
- `examples/multi-account/spoke`: `modules/remediation-s3-public-access`
  + `modules/remediation-ec2-default-sg` + `modules/spoke-remediation-role`,
  taking `hub_orchestrator_role_arn` as a required input. Applied once
  per member account, with that account's own credentials/backend, not
  from the hub's Terraform run. This mirrors how multi-account
  organizations actually operate (a spoke stack applied per-account, not
  one Terraform run holding credentials for every account in the org) and
  avoids requiring this repo's deployer identity to have org-wide
  assume-role rights just to plan.

## 7. Explicitly out of scope, still

- **Registering the Security Hub delegated administrator and enabling
  member auto-enrollment at the AWS Organizations level.** This is an
  org-wide administrative action, not a per-account resource; treated as
  an assumed prerequisite the same way "consolidated control findings
  enabled" was in Phase 1, not something this repo's Terraform configures.
- SSM's native `TargetLocations`/delegated-administrator execution model
  (see §2). Hand-rolled assume-role does the same job for this repo's
  scope, with nothing to import from an unverified AWS doc summary.
- Evidence bucket, Step Functions, EC2 isolation, credential revocation,
  `auto` mode: unchanged from prior phases' out-of-scope lists.

## 8. Testing plan, and its real limit

Same tooling as before: `terraform test` per module (mocked `aws`
provider) and `tests/test_handler.py` (mocked `boto3` clients, now
including `sts`). What's different this time: **none of this can be
integration-tested against a real cross-account setup**, because that
would require an actual AWS Organization with a hub and at least one
member account, which this environment doesn't have. Unit and
mocked-provider tests can confirm the IAM policies are shaped correctly
and the handler's control flow does what it's supposed to; they cannot
confirm an actual `sts:AssumeRole` call across two real accounts
succeeds. That gap is disclosed here, not hidden: this phase is
architecturally sound and unit-verified, not end-to-end-verified, and
that distinction matters more here than it did for the single-account
phases.

## 9. What you'd need before deploying this for real

- A real AWS Organization, a designated hub/security-tooling account, and
  at least one member account.
- Security Hub delegated administrator registered, with member accounts
  auto-enrolled and finding aggregation configured, per AWS's own setup
  guide (not this repo's Terraform).
- `examples/multi-account/hub` applied once, in the hub account.
- `examples/multi-account/spoke` applied once per member account, in
  that account, with `hub_orchestrator_role_arn` set to the hub stack's
  output.
