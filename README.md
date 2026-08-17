# KILLICE

A multi-account AWS incident response toolkit in Terraform. Security Hub
raises a finding, EventBridge routes it to a Lambda orchestrator, and the
orchestrator decides whether to act. Phase 1 (this repo, right now) only
ever logs what it would do.

## Overview

KILLICE automates the first steps of AWS incident response: notice a
misconfiguration Security Hub already flagged, decide what to do about
it, and either log the decision or act on it, depending on how much you
trust the pipeline yet. The pipeline shape stays the same across every
phase:

```
Security Hub finding -> EventBridge rule -> Lambda orchestrator -> SSM Automation document
```

The orchestrator decides whether to act. The SSM Automation documents are
where the actual remediation logic lives, kept separate so it can be
reviewed, tested, and invoked independently of the detection wiring.

## Architecture

```mermaid
flowchart LR
    SH[Security Hub<br/>finding: S3.8 or EC2.2 FAILED] -->|finding-import event| EB[EventBridge rule<br/>modules/detection]
    EB -->|invoke| L[Lambda orchestrator<br/>modules/orchestrator]
    L -->|structured log only| CW[CloudWatch Logs]
    L -->|BatchUpdateFindings<br/>Workflow.Status = NOTIFIED| SH
    L -.not invoked in Phase 1.-> SSMS[SSM Automation: S3.8 fix<br/>modules/remediation-s3-public-access]
    L -.not invoked in Phase 1.-> SSME[SSM Automation: EC2.2 fix<br/>modules/remediation-ec2-default-sg]
```

The dotted lines are the point of Phase 1: the SSM Automation documents
exist and are deployed, but nothing calls them yet.

## Status

**Phase 1 complete.** Single AWS account, `detect` mode only. Every
module in this repo is written, tested (native `terraform test` and
Python `unittest`, both mocked, neither run against a real AWS account
yet), and wired together in `examples/single-account`. Full design
rationale: [docs/plan-phase1.md](docs/plan-phase1.md).

Nothing in this repo mutates AWS resources. The orchestrator logs and
marks findings `NOTIFIED`; that's the extent of what it does right now.

## Prerequisites

- Terraform >= 1.9
- AWS CLI v2 and credentials for the target account
- Security Hub enabled, with **consolidated control findings** turned on
  (the AWS default for newer accounts). Detection matches on
  `Compliance.SecurityControlId`, which only exists on consolidated
  findings.
- Python 3.12+, only if you want to run the Lambda handler's unit tests
  locally
- [Task](https://taskfile.dev/) if you want to use the `Taskfile.yml`
  shortcuts instead of calling `terraform` directly

## Quick Start

```bash
cd examples/single-account
terraform init
terraform plan -var="region=us-east-1"
terraform apply -var="region=us-east-1"
```

See [examples/single-account/README.md](examples/single-account/README.md)
for a full walkthrough, including how to trigger a finding and watch
`detect` mode respond to it.

## Configuration

| Variable | Default | Description |
|---|---|---|
| `region` | (required) | AWS region to deploy into. No default, on purpose. |
| `environment` | `"dev"` | Used in resource naming and tags across every module. |
| `remediation_mode` | `"detect"` | `detect`, `contain`, or `auto`. Must stay `detect` in Phase 1. |
| `lambda_log_retention_days` | `30` | CloudWatch Logs retention for the orchestrator. |

## Modules

| Module | What it does |
|---|---|
| [modules/orchestrator](modules/orchestrator) | Lambda function that parses Security Hub findings, logs the action it would take, and marks the finding `NOTIFIED`. |
| [modules/detection](modules/detection) | EventBridge rule matching S3.8/EC2.2 finding-import events, invokes the orchestrator. |
| [modules/remediation-s3-public-access](modules/remediation-s3-public-access) | SSM Automation document that fixes S3.8. Deployed, not invoked. |
| [modules/remediation-ec2-default-sg](modules/remediation-ec2-default-sg) | SSM Automation document that fixes EC2.2. Deployed, not invoked. |

`examples/single-account` is the composition wiring all four together for
one account.

## Detection Coverage

| Control | Description | Status |
|---|---|---|
| S3.8 | S3 Block Public Access should be enabled | Detected, fix written, not auto-invoked |
| EC2.2 | VPC default security group should not allow inbound or outbound traffic | Detected, fix written, not auto-invoked |

More controls are a matter of adding another `modules/remediation-*`
module and extending the detection module's event pattern, not a
structural change.

## Remediation Modes

`remediation_mode` accepts three values. Phase 1 only implements one of
them for real:

- **`detect`** (default, and the only mode Phase 1 acts on): logs the
  action that would be taken, marks the finding `NOTIFIED`, mutates
  nothing.
- **`contain`**: reserved for Phase 2. Currently logs `"not implemented
  in Phase 1"` and still mutates nothing.
- **`auto`**: reserved for a later phase. Same behavior as `contain` for
  now.

## Security Model

- The orchestrator's IAM role can call `securityhub:BatchUpdateFindings`
  and write to its own CloudWatch Logs group. Nothing else. No
  `ssm:StartAutomationExecution` permission exists anywhere in Phase 1.
- Each remediation module's IAM role is scoped to exactly the API calls
  its own SSM document makes. The EC2.2 role has no
  `AuthorizeSecurityGroup*` permission at all, since it only ever removes
  rules.
- The orchestrator sets a finding's workflow status to `NOTIFIED`, never
  `RESOLVED`. `NOTIFIED` is accurate in `detect` mode: the finding was
  seen and logged, not fixed.
- Full rationale in [CLAUDE.md](CLAUDE.md).

## Testing

```bash
terraform fmt -recursive -check
terraform validate   # per module and the example
terraform test        # per module, mocked aws provider
python -m unittest modules.orchestrator.tests.test_handler -v
```

Every module ships its own `tests/*.tftest.hcl` using a mocked `aws`
provider, no real credentials required. The orchestrator's Lambda handler
has a matching Python `unittest` suite that mocks the Security Hub
client. All of it has actually been run (terraform 1.15.8, python
3.12.10), not just reviewed: 17/17 `terraform test` runs pass across the
four modules, 10/10 Python unit tests pass. Doing so surfaced two real
bugs a manual review had missed; see the comments in
`modules/orchestrator/main.tf` and the affected `tests/*.tftest.hcl`
files for what they were.

None of this has been run against a live AWS account, and `task`/`aws`
CLI are not yet installed in the environment this was built in, so the
`Taskfile.yml` shortcuts are untested; use the `terraform`/`python`
commands above directly until that's sorted out.

## Roadmap

- Phase 2: wire `contain` mode, orchestrator invokes the SSM Automation
  documents for real.
- Phase 3: cross-account assume-role, one pipeline covering an
  organization instead of a single account.
- Phase 4: evidence bucket and preservation step ahead of any
  remediation.
- Later: Step Functions if the orchestration outgrows a single Lambda;
  EC2 isolation and credential-revocation actions as additional
  remediation modules.

## Contributing

This is a personal portfolio project, but issues and pull requests are
welcome if something's broken or worth discussing.

## License

[MIT](LICENSE)
