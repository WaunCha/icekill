# examples/single-account

The composition: wires `modules/detection`, `modules/orchestrator`,
`modules/remediation-s3-public-access`, and `modules/remediation-ec2-default-sg`
together into a single deployable stack for one AWS account. This is both
the reference deployment and the example a reader would `terraform init`
to try KILLICE. Full contract:
[docs/plan-phase1.md](../../docs/plan-phase1.md) §4.5,
[docs/plan-phase2.md](../../docs/plan-phase2.md), [CLAUDE.md](../../CLAUDE.md).

## What this deploys

- An EventBridge rule watching for Security Hub findings on controls S3.8
  and EC2.2.
- A Lambda orchestrator whose behavior depends on `remediation_mode`:
  - `detect` (default): logs the remediation action it would take, marks
    the finding `NOTIFIED`. Never mutates anything.
  - `contain`: actually invokes the matching SSM Automation document.
    Marks the finding `RESOLVED` on success, leaves it `NEW` on failure.
  - `auto`: still an unimplemented placeholder.
- Two SSM Automation documents implementing the real fixes for S3.8 and
  EC2.2, wired to the orchestrator so `contain` mode can invoke them, and
  also invocable manually regardless of mode.

With the default `remediation_mode = "detect"`, nothing in this stack
changes any resource in your account. The worst-case outcome of deploying
it that way is Security Hub findings getting marked `NOTIFIED` and some
CloudWatch log lines being written. Switching to `contain` mode is a
deliberate opt-in into real mutation; see CLAUDE.md before doing that
against an account you care about.

## Prerequisites

- Terraform >= 1.9, AWS provider ~> 5.0 (pinned in `versions.tf`).
- AWS credentials for the target account, with permission to create
  Lambda functions, IAM roles, CloudWatch Logs groups, EventBridge rules,
  and SSM documents.
- **Security Hub enabled**, with the AWS Foundational Security Best
  Practices standard active, and **consolidated control findings
  enabled** (the AWS default for newer accounts). The detection module
  matches on `Compliance.SecurityControlId`, which only exists on
  consolidated findings; see `modules/detection/README.md`.

## Usage

```bash
cd examples/single-account
terraform init
terraform plan -var="region=us-east-1"
terraform apply -var="region=us-east-1"
```

`region` has no default: you have to choose one explicitly.
`remediation_mode` defaults to `detect`; see CLAUDE.md before changing it
to `contain`.

State is local (no backend block) since this is a portfolio example. See
`versions.tf` for the S3 backend block to switch to before using this
against a real account you care about.

## Trying it out (detect mode, the default)

1. Deploy this stack.
2. In the target account, make an S3 bucket public (or fail EC2.2 by
   leaving a default security group's rules in place) so Security Hub
   generates a finding, or use
   `aws securityhub batch-import-findings` to simulate one.
3. Watch the orchestrator's CloudWatch Logs group (see the
   `orchestrator_log_group_name` output) for a structured log line
   describing the action it would take.
4. Confirm the finding's workflow status flips to `NOTIFIED` in the
   Security Hub console.
5. Confirm nothing in the account actually changed. That's the point of
   `detect` mode.

## Trying it out (contain mode)

Only against a sandbox account, and only once you have read CLAUDE.md's
workflow status contract:

1. `terraform apply -var="region=us-east-1" -var="remediation_mode=contain"`.
2. Trigger an S3.8 or EC2.2 finding, same as above.
3. Watch the log group for an `"invoked <document-name>"` action and an
   `automation_execution_id`.
4. Confirm the finding's workflow status flips to `RESOLVED`, and that
   the underlying misconfiguration (the public bucket, the open default
   SG) is actually fixed.
5. To see the failure path, remove the automation document's permission
   temporarily, or trigger a control with no entry in
   `automation_documents`, and confirm the finding is left `NEW` rather
   than marked with a status that would misrepresent what happened.

## Outputs

| Name | Description |
|---|---|
| `orchestrator_lambda_function_name` | |
| `orchestrator_log_group_name` | |
| `detection_event_rule_name` | |
| `s3_remediation_document_name` | Invoked automatically in `contain` mode; also runnable manually per `modules/remediation-s3-public-access/README.md`. |
| `ec2_remediation_document_name` | Invoked automatically in `contain` mode; also runnable manually per `modules/remediation-ec2-default-sg/README.md`. |
