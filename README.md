# KILLICE

A multi-account AWS incident response toolkit in Terraform. Security Hub
raises a finding, EventBridge routes it to a Lambda orchestrator, and the
orchestrator decides whether to act, and by how much.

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
    L -->|detect mode: log only| CW[CloudWatch Logs]
    L -->|Workflow.Status = NOTIFIED / RESOLVED| SH
    L -->|contain mode only| SSMS[SSM Automation: S3.8 fix<br/>modules/remediation-s3-public-access]
    L -->|contain mode only| SSME[SSM Automation: EC2.2 fix<br/>modules/remediation-ec2-default-sg]
```

`remediation_mode` controls which of those last two edges are live. In
`detect` mode (the default) the orchestrator never calls either document;
in `contain` mode it does.

## Status

**Phase 2 complete.** Single AWS account. `detect` mode logs only;
`contain` mode really invokes the matching SSM Automation document;
`auto` mode is still an unimplemented placeholder. Every module is
written, tested for real (not just reviewed), and wired together in
`examples/single-account`. Full design rationale:
[docs/plan-phase1.md](docs/plan-phase1.md),
[docs/plan-phase2.md](docs/plan-phase2.md).

The default deployment (`remediation_mode = "detect"`) mutates nothing.
Switching to `contain` mode is a deliberate opt-in into real changes;
read [CLAUDE.md](CLAUDE.md)'s workflow status contract before doing that
against an account you care about.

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
for a full walkthrough of both `detect` and `contain` mode.

## Configuration

| Variable | Default | Description |
|---|---|---|
| `region` | (required) | AWS region to deploy into. No default, on purpose. |
| `environment` | `"dev"` | Used in resource naming and tags across every module. |
| `remediation_mode` | `"detect"` | `detect` (log only), `contain` (really remediate), or `auto` (not yet implemented). |
| `lambda_log_retention_days` | `30` | CloudWatch Logs retention for the orchestrator. |

## Modules

| Module | What it does |
|---|---|
| [modules/orchestrator](modules/orchestrator) | Lambda function that parses Security Hub findings; logs (detect) or invokes (contain) the matching remediation. |
| [modules/detection](modules/detection) | EventBridge rule matching S3.8/EC2.2 finding-import events, invokes the orchestrator. |
| [modules/remediation-s3-public-access](modules/remediation-s3-public-access) | SSM Automation document that fixes S3.8. Invoked by the orchestrator in `contain` mode. |
| [modules/remediation-ec2-default-sg](modules/remediation-ec2-default-sg) | SSM Automation document that fixes EC2.2. Invoked by the orchestrator in `contain` mode. |

`examples/single-account` is the composition wiring all four together for
one account.

## Detection Coverage

| Control | Description | Status |
|---|---|---|
| S3.8 | S3 Block Public Access should be enabled | Detected, fix invoked in `contain` mode |
| EC2.2 | VPC default security group should not allow inbound or outbound traffic | Detected, fix invoked in `contain` mode |

More controls are a matter of adding another `modules/remediation-*`
module, extending the detection module's event pattern, and adding an
entry to the orchestrator's `automation_documents` map, not a structural
change.

## Remediation Modes

- **`detect`** (default): logs the action that would be taken, marks the
  finding `NOTIFIED`, mutates nothing.
- **`contain`**: invokes the matching SSM Automation document for real.
  Marks the finding `RESOLVED` on success. On failure (no document
  configured for the control, or the SSM call itself errors), leaves the
  finding `NEW` rather than mark it with a status that would misrepresent
  what happened.
- **`auto`**: still reserved for a later phase. Same placeholder as
  `detect`'s non-implementation used to be: logs `"not implemented"`,
  marks `NOTIFIED`, mutates nothing.

## Security Model

- The orchestrator's IAM role can always call
  `securityhub:BatchUpdateFindings` and write to its own CloudWatch Logs
  group. It gets `ssm:StartAutomationExecution`, scoped to exactly the
  remediation documents wired in, only when at least one is; a
  detect-only deployment that never wires remediation modules in has no
  SSM permission at all. No `iam:PassRole` anywhere: the SSM documents
  embed their execution role as a document-level default, and the
  orchestrator never overrides it.
- Each remediation module's IAM role is scoped to exactly the API calls
  its own SSM document makes. The EC2.2 role has no
  `AuthorizeSecurityGroup*` permission at all, since it only ever removes
  rules.
- Workflow status reflects what actually happened, not a single value
  applied uniformly:

  | Outcome | Status |
  |---|---|
  | `detect` mode | `NOTIFIED` |
  | `contain` mode, succeeded | `RESOLVED` |
  | `contain` mode, failed | left `NEW`, no update at all |
  | `auto` mode (placeholder) | `NOTIFIED` |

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
has a matching Python `unittest` suite that mocks the Security Hub and
SSM clients. All of it has actually been run (terraform 1.15.8, python
3.12.10), not just reviewed: 21/21 `terraform test` runs pass across the
four modules, 14/14 Python unit tests pass. Doing so surfaced real bugs a
manual review had missed, more than once; see the comments in
`modules/orchestrator/main.tf` and the affected `tests/*.tftest.hcl`
files for what they were.

None of this has been run against a live AWS account, and `task`/`aws`
CLI are not yet installed in the environment this was built in, so the
`Taskfile.yml` shortcuts are untested; use the `terraform`/`python`
commands above directly until that's sorted out.

## Roadmap

- Phase 3: cross-account assume-role, one pipeline covering an
  organization instead of a single account.
- Phase 4: evidence bucket and preservation step ahead of any
  remediation.
- Later: `auto` mode; Step Functions if the orchestration outgrows a
  single Lambda; EC2 isolation and credential-revocation actions as
  additional remediation modules.

## Contributing

This is a personal portfolio project, but issues and pull requests are
welcome if something's broken or worth discussing.

## License

[MIT](LICENSE)
