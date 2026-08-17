# examples/single-account

The Phase 1 composition: wires `modules/detection`, `modules/orchestrator`,
`modules/remediation-s3-public-access`, and `modules/remediation-ec2-default-sg`
together into a single deployable stack for one AWS account. This is both
the reference deployment and the example a reader would `terraform init`
to try KILLICE. Full contract:
[docs/plan-phase1.md](../../docs/plan-phase1.md) §4.5, [CLAUDE.md](../../CLAUDE.md).

## What this deploys

- An EventBridge rule watching for Security Hub findings on controls S3.8
  and EC2.2.
- A Lambda function that, in `detect` mode (the only mode Phase 1
  implements), logs the remediation action it would take and marks the
  finding `NOTIFIED`. It never mutates anything.
- Two SSM Automation documents that implement the real fixes for S3.8 and
  EC2.2. Both are deployed but not invoked by anything in this stack.

Nothing in this stack changes any resource in your account. The
worst-case outcome of deploying it is Security Hub findings getting
marked `NOTIFIED` and some CloudWatch log lines being written.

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
`remediation_mode` defaults to `detect` and should stay there in Phase 1;
see CLAUDE.md if you're tempted to change it.

State is local (no backend block) since this is a portfolio example. See
`versions.tf` for the S3 backend block to switch to before using this
against a real account you care about.

## Trying it out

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

## Outputs

| Name | Description |
|---|---|
| `orchestrator_lambda_function_name` | |
| `orchestrator_log_group_name` | |
| `detection_event_rule_name` | |
| `s3_remediation_document_name` | Not invoked automatically; run manually per `modules/remediation-s3-public-access/README.md`. |
| `ec2_remediation_document_name` | Not invoked automatically; run manually per `modules/remediation-ec2-default-sg/README.md`. |
