# ICEKILL

[![CI](https://github.com/WaunCha/icekill/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/WaunCha/icekill/actions/workflows/ci.yml)

A multi-account AWS incident response toolkit in Terraform. Security Hub
raises a finding, EventBridge routes it to a Lambda orchestrator, and the
orchestrator decides whether to act, by how much, and in which account.

## Overview

ICEKILL automates the first steps of AWS incident response: notice a
misconfiguration Security Hub already flagged, decide what to do about
it, and either log the decision or act on it, depending on how much you
trust the pipeline yet, and act in whichever account the misconfiguration
actually lives in. The pipeline shape stays the same across every phase:

```
Security Hub finding -> EventBridge rule -> Lambda orchestrator -> SSM Automation document
```

The orchestrator decides whether to act. The SSM Automation documents are
where the actual remediation logic lives, kept separate so it can be
reviewed, tested, and invoked independently of the detection wiring.

## Architecture

```mermaid
flowchart TB
    subgraph Hub["hub account"]
        SH[Security Hub<br/>delegated administrator] -->|aggregated finding, any account| EB[EventBridge rule<br/>modules/detection]
        EB --> L[Lambda orchestrator<br/>modules/orchestrator]
    end
    subgraph Spoke["finding's own account"]
        SPOKE[spoke-remediation-role] --> DOCS[SSM Automation:<br/>S3.8 / EC2.2 fix]
    end
    L -->|detect mode: log only| CW[CloudWatch Logs]
    L -->|Workflow.Status = NOTIFIED| SH
    L -->|contain mode only:<br/>sts:AssumeRole| SPOKE
```

One orchestrator, deployed once in a hub account, handles findings from
every account in an organization: Security Hub's own delegated-admin
aggregation surfaces every member account's findings in the hub's
EventBridge feed automatically. `remediation_mode` controls the last
edge: in `detect` mode (the default) the orchestrator never assumes a
role or touches another account; in `contain` mode it assumes
`icekill-<environment>-spoke-remediation` in the finding's own account
(hub or member, doesn't matter, same code path either way) and invokes
the fix there.

## Status

**Phase 3 complete.** Cross-account: one orchestrator handles findings
from any account in an organization, not just its own. `detect` mode
logs only; `contain` mode really assumes a role and invokes the matching
SSM Automation document, wherever the finding actually is. `auto` mode is
still an unimplemented placeholder. Every module is written, tested for
real (not just reviewed), and wired together in two ways:
`examples/single-account` (one account acting as its own hub and spoke)
and `examples/multi-account` (a real hub + spoke topology). Full design
rationale: [docs/plan-phase1.md](docs/plan-phase1.md),
[docs/plan-phase2.md](docs/plan-phase2.md),
[docs/plan-phase3.md](docs/plan-phase3.md).

The default deployment (`remediation_mode = "detect"`) mutates nothing.
Switching to `contain` mode is a deliberate opt-in into real, cross-account
changes; read [CLAUDE.md](CLAUDE.md)'s workflow status contract before
doing that against accounts you care about.

**Honest gap:** Phase 3's cross-account assume-role logic is unit-tested
with mocked AWS clients, not integration-tested against a real second
AWS account (this environment doesn't have one). See
`docs/plan-phase3.md` §8 for exactly what that gap is and what closing it
would take.

## Prerequisites

- Terraform >= 1.9
- AWS CLI v2 and credentials for the target account(s)
- Security Hub enabled, with **consolidated control findings** turned on
  (the AWS default for newer accounts). Detection matches on
  `Compliance.SecurityControlId`, which only exists on consolidated
  findings.
- For the multi-account topology: Security Hub registered as a delegated
  administrator at the AWS Organizations level, with member accounts
  auto-enrolled. This repo assumes that's already configured; it's an
  org-wide administrative action, not something its Terraform manages.
- Python 3.12+, only if you want to run the Lambda handler's unit tests
  locally
- [Task](https://taskfile.dev/) if you want to use the `Taskfile.yml`
  shortcuts instead of calling `terraform` directly

## Quick Start

Single account (try it without a real organization):

```bash
cd examples/single-account
terraform init
terraform plan -var="region=us-east-1"
terraform apply -var="region=us-east-1"
```

See [examples/single-account/README.md](examples/single-account/README.md)
for a full walkthrough of `detect` and `contain` mode. For the real
cross-account topology, see
[examples/multi-account/hub/README.md](examples/multi-account/hub/README.md)
and
[examples/multi-account/spoke/README.md](examples/multi-account/spoke/README.md).

## Configuration

| Variable | Default | Description |
|---|---|---|
| `region` | (required) | AWS region to deploy into. No default, on purpose. |
| `environment` | `"dev"` | Used in resource naming and tags across every module, and in the naming convention (below) that lets the orchestrator find the right spoke role/document without explicit wiring. Must match across hub and every spoke. |
| `remediation_mode` | `"detect"` | `detect` (log only), `contain` (really remediate, cross-account), or `auto` (not yet implemented). |
| `lambda_log_retention_days` | `30` | CloudWatch Logs retention for the orchestrator. |

## Modules

| Module | What it does |
|---|---|
| [modules/orchestrator](modules/orchestrator) | Lambda function that parses Security Hub findings; logs (detect) or assumes a spoke role and remediates (contain). |
| [modules/detection](modules/detection) | EventBridge rule matching S3.8/EC2.2 finding-import events, invokes the orchestrator. |
| [modules/remediation-s3-public-access](modules/remediation-s3-public-access) | SSM Automation document that fixes S3.8. |
| [modules/remediation-ec2-default-sg](modules/remediation-ec2-default-sg) | SSM Automation document that fixes EC2.2. |
| [modules/spoke-remediation-role](modules/spoke-remediation-role) | IAM role letting the hub orchestrator invoke this account's remediation documents. |

`examples/single-account` wires all five together for one account.
`examples/multi-account/hub` (detection + orchestrator) and
`examples/multi-account/spoke` (remediation modules + spoke role) split
the same five modules across a real hub/member topology.

## Detection Coverage

| Control | Description | Status |
|---|---|---|
| S3.8 | S3 Block Public Access should be enabled | Detected, fix invoked cross-account in `contain` mode |
| EC2.2 | VPC default security group should not allow inbound or outbound traffic | Detected, fix invoked cross-account in `contain` mode |

More controls are a matter of adding another `modules/remediation-*`
module, extending the detection module's event pattern, and adding an
entry to `CONTROL_DOCUMENT_SUFFIXES` in the orchestrator's `handler.py`,
not a structural change.

## Remediation Modes

- **`detect`** (default): logs the action that would be taken, marks the
  finding `NOTIFIED`, mutates nothing, never assumes a role.
- **`contain`**: assumes `icekill-<environment>-spoke-remediation` in the
  finding's own account and region and starts the matching SSM Automation
  document there for real. Marks the finding `NOTIFIED`, not `RESOLVED`:
  Security Hub sets `RESOLVED` itself once the control passes. If the fix
  cannot be started, the status is left unchanged. If the finding still
  fails an hour or more later, the next Security Hub update retries it.
  Findings logged earlier in `detect` mode are picked up the same way, so
  after switching modes allow up to a day for them.
- **`auto`**: still reserved for a later phase. Same placeholder as
  before: logs `"not implemented"`, marks `NOTIFIED`, mutates nothing.

## Security Model

- The orchestrator's IAM role can always call
  `securityhub:BatchUpdateFindings` and write to its own CloudWatch Logs
  group. It gets `sts:AssumeRole`, scoped to
  `arn:aws:iam::*:role/icekill-<environment>-spoke-remediation` (account
  ID wildcarded on purpose, since it's unknowable for an org-wide
  pipeline; the role *name* is the real boundary), only when
  `remediation_mode` isn't `detect`. No direct `ssm:StartAutomationExecution`
  in the orchestrator's own role: that permission lives in each target
  account's spoke role instead.
- Each spoke role trusts exactly one principal (the hub orchestrator's
  role) and can only `ssm:StartAutomationExecution` on that account's own
  remediation document ARNs, plus `iam:PassRole` on those documents' own
  execution roles, limited to `ssm.amazonaws.com`.
- Each remediation module's IAM role is scoped to exactly the API calls
  its own SSM document makes. The EC2.2 role has no
  `AuthorizeSecurityGroup*` permission at all, since it only ever removes
  rules, and its document fails if any rule is left afterwards.
- Workflow status reflects what actually happened, not a single value
  applied uniformly:

  | Outcome | Status |
  |---|---|
  | `detect` mode | `NOTIFIED` |
  | `contain` mode, fix started | `NOTIFIED`, then `RESOLVED` by Security Hub once the control passes |
  | `contain` mode, fix could not start | unchanged, no update at all |
  | `auto` mode (placeholder) | `NOTIFIED` |

- Full rationale in [CLAUDE.md](CLAUDE.md).

## Testing

```bash
terraform fmt -recursive -check
terraform validate   # per module and every example
terraform test        # per module, mocked aws provider
python -m unittest modules.orchestrator.tests.test_handler -v
python -m unittest discover -s modules/remediation-ec2-default-sg/tests -v
```

GitHub Actions runs all of this, plus a Checkov security scan, on every
push to `main` and every pull request, with no AWS credentials. Checkov
findings that are accepted rather than fixed are skipped inline, each
with its reason, in `modules/orchestrator/main.tf`.

Every module ships its own `tests/*.tftest.hcl` using a mocked `aws`
provider, no real credentials required. The orchestrator's Lambda handler
has a matching Python `unittest` suite that mocks the Security Hub, STS,
and (via a mocked `boto3.Session`) per-account SSM clients. All of it has
actually been run (terraform 1.15.8, python 3.12.10), not just reviewed:
29/29 `terraform test` runs pass across the five modules, 29/29 Python
unit tests pass. Doing so surfaced real bugs a manual review had missed,
more than once; see the comments in `modules/orchestrator/main.tf` and
the affected `tests/*.tftest.hcl` files for what they were.

None of this has been run against a live AWS account (let alone a real
multi-account organization), and `task`/`aws` CLI are not yet installed
in the environment this was built in, so the `Taskfile.yml` shortcuts are
untested; use the `terraform`/`python` commands above directly until
that's sorted out.

Known limit: the orchestrator targets the region each finding came from,
but `examples/multi-account/spoke` deploys to one region per account.
Applying it to a second region in the same account collides on IAM role
names. Until that is supported, a finding from a region with no documents
fails to start and keeps its status.

## Roadmap

- Phase 4: evidence bucket and preservation step ahead of any
  remediation.
- Dead-letter queue and failure alarm for the orchestrator.
- Later: `auto` mode; SSM's native cross-account `TargetLocations`
  execution model as an alternative to the hand-rolled assume-role this
  repo uses now; Step Functions if the orchestration outgrows a single
  Lambda; EC2 isolation and credential-revocation actions as additional
  remediation modules.

## Contributing

This is a personal portfolio project, but issues and pull requests are
welcome if something's broken or worth discussing.

## License

[MIT](LICENSE)
