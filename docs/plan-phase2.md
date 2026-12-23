# Phase 2 Implementation Plan

> Superseded in part: `contain` mode no longer sets `RESOLVED`, and the
> spoke role now has `iam:PassRole` on the documents' roles. See
> "Workflow status contract" in [CLAUDE.md](../CLAUDE.md).

Status: **approved, implementing.** Builds on
[docs/plan-phase1.md](plan-phase1.md); read that first for the pipeline
shape and Phase 1 module contracts, which this phase extends rather than
replaces.

## 1. Objective

Wire `contain` mode: when the orchestrator receives a finding and
`remediation_mode` is `contain`, it actually invokes the matching SSM
Automation document instead of only logging what it would do.

`detect` mode is unchanged. `auto` mode stays unimplemented; the roadmap
in `docs/plan-phase1.md` §8 only ever scoped Phase 2 to `contain`.

## 2. Decisions confirmed before implementation

- **Workflow status on successful containment: `RESOLVED`, not
  `NOTIFIED`.** Phase 1 used `NOTIFIED` specifically because nothing had
  actually happened yet; that reasoning no longer holds once `contain`
  mode really fixes the misconfiguration. `RESOLVED` is the factually
  accurate status.
- **On failure (the SSM call itself errors, or no automation document is
  configured for the control): leave the finding `NEW`.** No
  `BatchUpdateFindings` call happens at all for that finding. It stays
  visible as needing attention rather than being marked as handled when
  it wasn't. There is no retry/alerting mechanism built yet (that is
  Step Functions territory, still on the roadmap), so `NEW` is the
  honest state.
- `auto` mode keeps Phase 1's placeholder behavior exactly: logs "not
  implemented", marks `NOTIFIED`, mutates nothing.

## 3. Component changes

### 3.1 `modules/orchestrator`

New inputs:

- `automation_documents` (`map(string)`, default `{}`): Security Hub
  control ID to SSM Automation document *name*. Used at runtime to look
  up which document to invoke for a given finding.
- `automation_document_arns` (`list(string)`, default `[]`): the same
  documents' ARNs, used only for IAM policy resource scoping. Kept
  separate from `automation_documents` rather than derived from it,
  since the real ARN is a module output, not something to reconstruct
  from a name.
- Cross-variable validation (Terraform 1.9+, which this repo is pinned
  to): `automation_documents` must be non-empty when `remediation_mode`
  is not `detect`. Catches a composition wiring mistake at plan time
  instead of at first invocation.

New IAM statement, added only when `automation_document_arns` is
non-empty (a `detect`-only deployment that never wires remediation
modules in gets no SSM permission at all, not an unused one):

- `ssm:StartAutomationExecution`, scoped to exactly the document ARNs
  passed in, not `*`.
- No `iam:PassRole`. The documents embed their `AutomationAssumeRole` as
  a document-level default (see `modules/remediation-*/documents/*.yaml.tpl`),
  and the orchestrator's `StartAutomationExecution` call never overrides
  that parameter. `iam:PassRole` is only required when the *caller*
  explicitly passes a role ARN as an API parameter; a role embedded in
  the document's own default does not require it. Verified against AWS
  documentation on the embedded-assume-role pattern, not assumed.

New Lambda environment variable: `AUTOMATION_DOCUMENTS`, the
`automation_documents` map JSON-encoded, so `handler.py` can look up a
document name by control ID without a second data source.

### 3.2 `src/handler.py`

Per-finding processing now produces a `workflow_status` of `"NOTIFIED"`,
`"RESOLVED"`, or `None` (meaning: don't touch this finding's status),
instead of Phase 1's single, uniform `"NOTIFIED"` for everything
processed:

- `detect`: unchanged, always `"NOTIFIED"`.
- `contain`, control has a mapped document: build the document's
  parameters from the finding's resource ARN (`BucketName` for S3.8,
  `GroupId` for EC2.2), call `ssm:StartAutomationExecution`. Success:
  `"RESOLVED"`. Failure (the SSM call raises, for any reason): `None`.
- `contain`, control has no mapped document: log a warning, `None`.
- `auto`: unchanged from Phase 1, logs "not implemented", `"NOTIFIED"`.

`_update_workflow_status` now groups findings by `(product_arn,
workflow_status)` instead of just `product_arn`, since
`BatchUpdateFindings` applies one status per call. Findings with
`workflow_status = None` are filtered out before grouping; no API call
happens for them at all.

Parameter extraction from a finding's resource ARN is a small
control-specific function, not a generic mapping, since the two controls'
SSM documents take different parameter shapes (bucket name vs. security
group ID). If a third control is added later without updating this
function, invocation fails safely: caught, logged, finding left `NEW`,
same as any other contain-mode failure.

## 4. Testing plan

Same bar as Phase 1's verification pass, not a lighter one:

- `tests/test_handler.py`: new cases for contain-mode success (asserts
  `start_automation_execution` called with the right document and
  parameters, and `BatchUpdateFindings` called with `RESOLVED`),
  contain-mode with no document mapped (asserts no SSM call, no
  Security Hub update at all), contain-mode where the SSM call raises
  (same assertion), and parameter extraction for both controls.
  `detect`/`auto` cases from Phase 1 still apply unchanged.
- `tests/orchestrator.tftest.hcl`: cross-variable validation
  (`automation_documents` required when mode isn't `detect`), and that
  the SSM IAM statement is present when `automation_document_arns` is
  set and absent when it isn't.
- Both suites actually run (terraform 1.15.8, python 3.12.10) before
  this is considered done, not just reviewed. Phase 1's verification
  pass found two real bugs that manual review missed; no reason to
  assume this phase is different.

## 5. Still out of scope

Unchanged from `docs/plan-phase1.md` §2, plus `auto` mode itself:
cross-account assume-role, evidence bucket, Step Functions orchestration,
EC2 isolation actions, credential revocation, and now also `auto` mode
(no behavior beyond Phase 1's placeholder). None of these get built or
stubbed here.
