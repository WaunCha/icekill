# Phase 1 Implementation Plan

Status: **proposed, awaiting approval.** No `.tf` or `.py` files exist yet.
This document is the thing to approve or push back on before any code is
written. See [CLAUDE.md](../CLAUDE.md) for the conventions that will
apply once it is.

## 1. Objective

Stand up a detect-only containment pipeline for one AWS account that:

1. Notices when Security Hub reports a bucket failing **S3.8** (S3 Block
   Public Access should be enabled) or a default security group failing
   **EC2.2** (default SG should not allow inbound/outbound traffic).
2. Logs, in structured form, exactly what remediation *would* happen.
3. Marks the finding as seen so the pipeline doesn't re-fire on it.
4. Ships the real remediation logic as SSM Automation documents that are
   deployed and independently reviewable/testable, but not yet wired to
   anything that invokes them.

Success for Phase 1 is: a reviewer can fail S3.8 or EC2.2 in a sandbox
account, watch a single structured log line appear describing the
would-be fix, see the finding's workflow status flip to `NOTIFIED`, and
confirm nothing in the account actually changed.

## 2. Non-goals (explicitly deferred)

Cross-account assume-role, an evidence bucket, Step Functions
orchestration, EC2 isolation actions, credential revocation. These get one
roadmap bullet in `README.md` and nothing else. No placeholder modules,
no unused variables anticipating them.

## 3. Architecture

```mermaid
flowchart LR
    SH[Security Hub<br/>finding: S3.8 or EC2.2 FAILED] -->|finding-import event| EB[EventBridge rule<br/>modules/detection]
    EB -->|invoke| L[Lambda orchestrator<br/>modules/orchestrator]
    L -->|structured log only| CW[CloudWatch Logs]
    L -->|BatchUpdateFindings<br/>Workflow.Status = NOTIFIED| SH
    L -.not invoked in Phase 1.-> SSMS[SSM Automation: S3.8 fix<br/>modules/remediation-s3-public-access]
    L -.not invoked in Phase 1.-> SSME[SSM Automation: EC2.2 fix<br/>modules/remediation-ec2-default-sg]
```

The dotted lines are the point: the SSM documents exist and are deployed,
but the orchestrator never calls `ssm:StartAutomationExecution` in Phase 1.
That call is added in whatever phase turns on `contain`/`auto` mode.

## 4. Component design

### 4.1 `modules/detection`

- `aws_cloudwatch_event_rule` on the default event bus, `event_pattern`:
  ```json
  {
    "source": ["aws.securityhub"],
    "detail-type": ["Security Hub Findings - Imported"],
    "detail": {
      "findings": {
        "Compliance": {
          "SecurityControlId": ["S3.8", "EC2.2"],
          "Status": ["FAILED"]
        },
        "RecordState": ["ACTIVE"],
        "Workflow": { "Status": ["NEW"] }
      }
    }
  }
  ```
- `aws_cloudwatch_event_target` pointing at the orchestrator Lambda's ARN
  (passed in as a module input, not looked up, which keeps this module
  from depending on `orchestrator`'s internals).
- `aws_lambda_permission` (`principal = "events.amazonaws.com"`, `source_arn`
  = the rule's ARN). This has to live somewhere; putting it in
  `detection` (the caller) rather than `orchestrator` (the callee) avoids a
  dependency cycle between the two modules.
- Inputs: `environment`, `orchestrator_lambda_arn`, `orchestrator_lambda_name`.
- Outputs: `event_rule_arn`, `event_rule_name`.

Assumption flagged for confirmation before build: this requires
**consolidated control findings** enabled in Security Hub (AWS default for
newer accounts). The example's README will call this out as a
prerequisite rather than the module trying to detect and branch on it.

### 4.2 `modules/orchestrator`

- `aws_lambda_function`: Python 3.12 runtime, handler `handler.lambda_handler`,
  source zipped from `src/` via `archive_file` data source, no layers, no
  VPC config (doesn't need network access to anything but AWS APIs).
- Environment variables passed to the function: `REMEDIATION_MODE`
  (from `var.remediation_mode`), `LOG_LEVEL`.
- `aws_iam_role` + inline/managed policy, least privilege:
  - `securityhub:BatchUpdateFindings` (this action does not support
    resource-level IAM permissions at all; `Resource: "*"` is the actual
    maximum precision available, confirmed against the AWS Service
    Authorization Reference during implementation, not a shortcut we
    settled for)
  - `logs:CreateLogGroup` / `CreateLogStream` / `PutLogEvents` scoped to
    its own log group
  - Nothing else. No `ssm:StartAutomationExecution` in Phase 1. Adding it
    now, unused, would misrepresent what the code path actually does and
    would need a second review pass when it's wired up for real.
- `aws_cloudwatch_log_group` with an explicit retention (`variables.tf`:
  `lambda_log_retention_days`, default 30). Never leave Lambda's implicit
  never-expire log group.
- Handler logic (`src/handler.py`, boto3 + stdlib only):
  1. Parse the EventBridge event, extract the finding(s) from `detail.findings`.
  2. For each finding, build a structured log record: control ID, resource
     ARN, account, region, and the specific action that *would* be taken
     (e.g. `"would call PutPublicAccessBlock on arn:aws:s3:::example"`).
     `json.dumps` it to a single `print()`/`logging` call. Structured logs
     over multi-line prose, so CloudWatch Logs Insights queries work later.
  3. Branch on `REMEDIATION_MODE`:
     - `detect`: log only (step 2 already did this).
     - `contain` / `auto`: log a `"not implemented in Phase 1"` warning at
       the same structured-log call site, still no mutation.
  4. Call `securityhub:BatchUpdateFindings` to set `Workflow.Status = NOTIFIED`
     for the finding, with a `Note` explaining why (references the log
     stream so a human can find the detail).
  5. No `raise` on individual finding failures inside a batch. Log the
     error for that finding and continue, so one malformed finding can't
     block the rest of the batch. Let the Lambda itself fail (non-zero /
     exception) only on errors that indicate a systemic problem (e.g. the
     `BatchUpdateFindings` call itself failing due to a permissions issue).
- Inputs: `environment`, `remediation_mode`, `lambda_log_retention_days`.
- Outputs: `lambda_function_arn`, `lambda_function_name` (consumed by
  `modules/detection`).

### 4.3 `modules/remediation-s3-public-access` (S3.8)

- `aws_ssm_document` (`document_type = "Automation"`, `document_format =
  "YAML"`), content in `documents/s3-public-access.yaml`.
- Automation steps: `aws:executeAwsApi` calling
  `s3:PutPublicAccessBlock` with all four block settings `true`, on a
  `BucketName` document parameter. A preceding `aws:executeAwsApi` step
  calling `GetPublicAccessBlock` first, so the document's output shows
  before/after state. Useful evidence even before anything invokes it
  automatically.
- `aws_iam_role` for the automation's `AssumeRole` (`ssm.amazonaws.com`),
  policy scoped to `s3:GetBucketPublicAccessBlock` /
  `s3:PutBucketPublicAccessBlock` only.
- Not referenced by `modules/orchestrator`'s IAM role or by
  `modules/detection`. Deployed standalone, invocable manually
  (`aws ssm start-automation-execution`) for testing.
- Inputs: `environment`. Outputs: `automation_document_name`,
  `automation_role_arn` (so a later phase can pass them into the
  orchestrator without re-deriving names).

### 4.4 `modules/remediation-ec2-default-sg` (EC2.2)

- Same shape as 4.3. Automation steps: `DescribeSecurityGroups` on the
  VPC's default SG, then `RevokeSecurityGroupIngress` /
  `RevokeSecurityGroupEgress` for every rule found (default SGs start with
  an allow-all-from-self ingress rule and allow-all egress rule, and EC2.2
  fails on either being present). Parameters: `VpcId` or `GroupId`.
- IAM role scoped to `ec2:DescribeSecurityGroups`,
  `ec2:RevokeSecurityGroupIngress`, `ec2:RevokeSecurityGroupEgress`.

### 4.5 `examples/single-account`

- Root composition. `versions.tf` per the pinned constraints in
  `CLAUDE.md`. `providers.tf` with a single `aws` provider block
  (`region` as a variable, no default, forcing the reader to choose).
- Local backend (`backend "local"` implicit / no backend block).
  Deliberate for a portfolio example: a reader shouldn't need to
  provision an S3 state bucket just to try this. `docs/plan-phase1.md`
  (this section) and the example's README will show the S3+lock-file
  backend block to switch to for a real deployment, per the remote-backend
  guidance in `CLAUDE.md`, but won't wire it as the default.
- Calls all four modules, wires `orchestrator`'s outputs into `detection`'s
  inputs. `remediation-s3-public-access` and `remediation-ec2-default-sg`
  are called but their outputs are not consumed by anything else in Phase
  1 (that wiring is the Phase 2 change).
- `variables.tf`: `environment` (default `"dev"`), `region` (no default),
  `remediation_mode` (default `"detect"`, validated per the contract in
  `CLAUDE.md`), `lambda_log_retention_days` (default 30).
- `outputs.tf`: surfaces the Lambda function name/log group name and the
  two SSM document names, so a reader can find them in the console without
  digging through `terraform show`.

## 5. IAM summary (least privilege, by principal)

| Principal | Can do | Cannot do |
|---|---|---|
| Orchestrator Lambda role | `securityhub:BatchUpdateFindings` (action-only scoping, this action has no resource-level permissions), write its own log group | Anything to S3, EC2, IAM, or `ssm:StartAutomationExecution` |
| S3.8 automation role | `s3:Get/PutBucketPublicAccessBlock` | Anything outside those two actions |
| EC2.2 automation role | `ec2:DescribeSecurityGroups`, `Revoke*SecurityGroup*` | `Authorize*` (it only ever removes rules, never adds) |
| EventBridge rule | `lambda:InvokeFunction` on the orchestrator only | Nothing else, no wildcard target |

## 6. Testing plan

- `terraform fmt -check`, `terraform validate` on every module and the
  example (via `task check` / `task validate`).
- Native `terraform test` (1.6+) per module where there's branching logic
  worth asserting on. Mainly `orchestrator`'s variable validation
  (`remediation_mode` rejects a fourth value) and `detection`'s event
  pattern shape (`command = plan`, since the pattern is fully known at
  plan time).
- Lambda handler: plain `unittest`/`pytest` against `handler.py` with a
  mocked EventBridge event fixture and a stubbed `boto3` Security Hub
  client (no real AWS calls). One test per branch in the mode-dispatch
  logic (`detect`, `contain`, `auto`), plus one asserting
  `BatchUpdateFindings` is called with `Workflow.Status = NOTIFIED` and
  never with `RESOLVED`.
- `checkov`/`tflint` via `task lint`, best-effort (skipped with a warning
  if not installed, see `CLAUDE.md` tooling note).
- Manual end-to-end check before calling Phase 1 done: in a sandbox
  account, use `aws securityhub batch-import-findings` (or genuinely
  misconfigure a throwaway bucket/SG) to trigger S3.8 or EC2.2, confirm
  the CloudWatch log line appears and the finding flips to `NOTIFIED`,
  confirm no AWS resource actually changed.

## 7. Assumptions and open items

Flagging these explicitly rather than guessing silently:

- **Consolidated control findings enabled** in the target account,
  required for `SecurityControlId` matching (§4.1). Documented as a
  deployment prerequisite, not auto-detected.
- **Local tooling not yet confirmed installed** in this dev environment
  (`terraform`, `aws`, `task`, `python` were all absent from PATH when
  this repo was scaffolded, see `CLAUDE.md`). Needs to be resolved before
  implementation starts, or tasks get run from CI instead.
- **No CI pipeline in Phase 1.** `task check` is the whole story for now.
  Worth a README roadmap bullet, not worth building ahead of the account
  work.
- **Region**: `examples/single-account` takes `region` with no default,
  forcing an explicit choice. Flag if you'd rather it default to a
  specific region (e.g. `us-east-1`) for a smoother first-run experience.

## 8. Roadmap (for the README, one line each, not built here)

- Phase 2: wire `contain` mode. Orchestrator invokes the SSM Automation
  documents for real, gated by mode.
- Phase 3: cross-account assume-role, so one pipeline covers an
  organization, not just one account.
- Phase 4: evidence bucket and preservation step ahead of any remediation.
- Later: Step Functions if the orchestration outgrows a single Lambda;
  EC2 isolation and credential-revocation actions as additional
  remediation modules once the above is proven out.

## 9. Sequencing for implementation (once this plan is approved)

1. `modules/orchestrator` first (it's what everything else targets):
   handler and tests, then the Terraform around it.
2. `modules/detection`, pointed at a stub/real orchestrator ARN.
3. `modules/remediation-s3-public-access` and
   `modules/remediation-ec2-default-sg` in parallel. They don't depend on
   1 or 2.
4. `examples/single-account` wiring all four together.
5. Fill in `README.md` section bodies (currently headings only) once
   there's something real to describe.
