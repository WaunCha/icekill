# CLAUDE.md

Guidance for Claude Code (or any contributor) working in this repo. Read
this before touching anything. If a change would contradict a rule here,
stop and ask rather than proceeding.

## What this is

KILLICE is a multi-account AWS incident response toolkit, built as a public
portfolio repo: README and docs quality matter as much as the code. The
pipeline shape is:

```
Security Hub finding -> EventBridge rule -> Lambda orchestrator -> SSM Automation document
```

The orchestrator decides *whether* to act; the SSM documents are where the
actual remediation logic lives. This separation is deliberate: it keeps
the Lambda thin and auditable, and lets remediation logic be reviewed,
tested, and invoked (eventually manually, later automatically) independent
of the detection wiring.

**Current phase:** Phase 1 only. Single AWS account, `detect` mode. Full
scope and rationale: [docs/plan-phase1.md](docs/plan-phase1.md). Do not
build ahead of the approved phase. See "Scope discipline" below.

## Module hierarchy and directory layout

Follows the standard Terraform progression: resource -> resource module ->
composition. Environments and reusable modules are kept separate.

```
killice/
├── CLAUDE.md
├── README.md                          # public-facing narrative, headings only until Phase 1 lands
├── Taskfile.yml                       # task runner, see "Windows constraints" below
├── .gitattributes                     # enforces LF
├── .gitignore
├── docs/
│   └── plan-phase1.md                 # the implementation plan for the current phase
├── modules/                           # reusable, single-responsibility resource modules
│   ├── detection/                     # EventBridge rule + Security Hub event pattern
│   ├── orchestrator/                  # Lambda function + its IAM role/log group
│   ├── remediation-s3-public-access/  # SSM Automation doc for S3.8 (written, not invoked in Phase 1)
│   └── remediation-ec2-default-sg/    # SSM Automation doc for EC2.2 (written, not invoked in Phase 1)
└── examples/
    └── single-account/                # the Phase 1 composition, wires all modules together, deployable
```

Each module under `modules/` is self-contained: `main.tf`, `variables.tf`,
`outputs.tf`, `versions.tf`, and (where it has real logic to unit-test)
`tests/*.tftest.hcl`. A module never reaches into another module's state or
resources directly. Composition happens one level up, in
`examples/single-account` (and, in later phases, per-account roots).

Do not flatten this into one giant root module. Do not add a `modules/`
entry that bundles more than one AWS-service concern. If a change needs a
new concern (e.g. a new control's remediation), it gets its own module
directory, not a new resource bolted onto an existing module.

## Naming conventions

- **Resource labels:** descriptive, not generic. `aws_lambda_function.orchestrator`,
  not `aws_lambda_function.main`. Reserve `this` for a module with exactly
  one resource of that type where no other name would add information.
- **Variables:** prefixed with context, not just the bare concept:
  `remediation_mode`, `security_hub_control_ids`, `lambda_log_retention_days`,
  not `mode`, `control_ids`, `retention_days`.
- **AWS resource *names*** (the `name`/`function_name`/`role_name` argument
  a human sees in the console, as opposed to the Terraform label): prefix
  with `killice-${var.environment}-`, e.g. `killice-dev-orchestrator`,
  `killice-dev-detect-security-hub`. Every module that creates a named AWS
  resource takes `environment` as an input variable. Don't hardcode `dev`
  or `prod` inside a module.
- **Files:** standard `main.tf` / `variables.tf` / `outputs.tf` / `versions.tf`
  split, even in small modules. Don't collapse everything into one file.
- **Tags:** every taggable resource gets at minimum
  `Project = "killice"`, `Environment = var.environment`,
  `ManagedBy = "terraform"`. Apply via a `locals.common_tags` map merged
  into each resource's `tags`, not copy-pasted per resource.

## Provider and version pinning (non-negotiable)

```hcl
terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}
```

This block (or the module-appropriate subset) goes in every module's and
every composition's `versions.tf`. Do not loosen either constraint, do not
add a second provider version pin that disagrees with this one, and do not
bump either without asking first. A provider major-version bump is a
separate, explicitly-approved PR, never bundled with a feature change.
`.terraform.lock.hcl` is committed per module/composition once
`terraform init` has been run against it.

## Windows constraints (read before suggesting a command)

This is developed on **native Windows 11, no WSL**. Every command you
propose must work in PowerShell as given, or be wrapped through Task.

- **No `make`.** Use `Taskfile.yml` (`task <name>`, see the file itself for
  the full list: `fmt`, `validate`, `lint`, `test`, `plan`, `clean`,
  `check`). Task's runner (`mvdan/sh`) interprets a POSIX-like shell
  internally, so the Unix-style command lines inside `Taskfile.yml` (`rm
  -rf`, `for`, etc.) work unmodified on Windows. This is *not* the same
  thing as requiring bash or WSL, and you should not "translate" those
  lines to PowerShell syntax.
- **Lambda handlers: boto3 + stdlib only.** No third-party pip
  dependencies of any kind. The reason is concrete, not stylistic: any
  package with a compiled extension (e.g. anything pulling in C/Rust
  wheels) gets resolved to a Windows wheel if installed here, and that
  binary will not load on the Amazon Linux Lambda runtime. Since boto3
  ships in the Lambda runtime already, packaging is a plain `zip` of the
  `.py` source. No `pip install -t` step, no cross-compilation concern.
  If a task seems to need a third-party package, stop and ask; the answer
  is almost always "restructure to avoid it," not "find a pure-Python
  alternative and add it anyway."
- **LF line endings** are enforced repo-wide via `.gitattributes`. Don't
  add a file type exception without a concrete reason (binary formats only).
- **Tooling availability:** `terraform` (1.15.8) and `python` (3.12.10)
  are installed and confirmed working: every module's `terraform test`
  suite and the orchestrator's `unittest` suite have actually been run,
  not just reviewed (see "Validation workflow" below). `aws` CLI and
  `task` are not yet installed; install both before relying on the
  `Taskfile.yml` shortcuts or deploying against a real account.

## `remediation_mode` contract

```hcl
variable "remediation_mode" {
  description = "Controls whether the orchestrator acts on findings. detect: log only, never mutate or invoke SSM. contain/auto: reserved for later phases."
  type        = string
  default     = "detect"

  validation {
    condition     = contains(["detect", "contain", "auto"], var.remediation_mode)
    error_message = "remediation_mode must be one of: detect, contain, auto."
  }
}
```

- Default is `detect` and **must stay `detect`** in every example and
  composition shipped in Phase 1. Do not change the default without
  explicit approval. This is the safety rail that keeps the whole
  pipeline non-mutating while it's under active development.
- All three values are accepted by validation so the variable's interface
  is stable across phases. In Phase 1, the Lambda branches on
  `remediation_mode` but the `contain`/`auto` branches only log a
  `"not implemented in Phase 1"` warning and return; they never invoke an
  SSM document. This was a deliberate choice (confirmed) over rejecting
  `contain`/`auto` at plan time, specifically so Phase 2 doesn't require
  reshaping the variable's contract.

## Security Hub finding matching

- The EventBridge rule matches on **`detail.findings[].Compliance.SecurityControlId`**
  (consolidated control findings, `"S3.8"` and `"EC2.2"`), not the legacy
  `GeneratorId`. This assumes consolidated control findings are enabled,
  which is the AWS default for accounts created after the consolidated
  controls GA. If a target account has consolidated findings disabled,
  the rule will not match. That's a deployment prerequisite to document
  in the example's README, not something to silently work around by
  adding a `GeneratorId` fallback.
- Pattern also filters `RecordState = ACTIVE`, `Compliance.Status =
  FAILED`, and `Workflow.Status = NEW`. The last one is what prevents the
  rule from re-matching a finding the orchestrator already processed.
- After processing, the orchestrator sets `Workflow.Status = NOTIFIED` via
  `securityhub:BatchUpdateFindings`, not `RESOLVED`. `NOTIFIED` is
  factually accurate in `detect` mode (the finding was seen and logged,
  the underlying misconfiguration is still present); `RESOLVED` would
  claim a fix that didn't happen. This is what breaks the loop: `NOTIFIED`
  findings no longer match the `Workflow.Status = NEW` filter.

## Scope discipline (Phase 1)

**In scope**, and only this:

- EventBridge rule for S3.8 and EC2.2 finding-import events
- Lambda orchestrator: logs intended action, updates workflow status,
  performs no mutation
- Two SSM Automation documents (S3.8 fix, EC2.2 fix): written and
  deployed, never invoked by anything in Phase 1
- `remediation_mode` variable, defaulting to and effectively pinned at
  `detect`

**Out of scope for this repo state.** Do not build, do not stub beyond a
single roadmap bullet in `README.md`:

- Cross-account assume-role
- Evidence bucket / evidence preservation
- Step Functions orchestration
- EC2 isolation actions
- Credential revocation actions

If a task seems to require touching any of the out-of-scope items above,
stop and ask. Don't build a "just in case" placeholder module for them.

## What you must not change without asking

- `remediation_mode` default (`detect`)
- The Terraform/provider version pins above
- The Phase 1 scope boundaries listed above
- The finding-match field (`SecurityControlId`) and workflow-status target
  (`NOTIFIED`) decisions
- Module directory boundaries once Phase 1 implementation is approved and
  merged
- The decision to leave the SSM documents unwired (no Lambda -> SSM
  invocation) in Phase 1

## Validation workflow

`terraform fmt:check`, `validate`, and `test` have all been run for real
across every module (see "Tooling availability" above); `lint` and `plan`
still need `task`/`aws` installed first:

```bash
task fmt:check
task validate
task lint     # tflint/checkov if present; skipped with a warning otherwise
task test     # native `terraform test`, 1.6+
task plan     # plans examples/single-account only, never applies
```

`task check` runs `fmt:check` + `validate` + `lint` as a single pre-commit
bundle. There is no CI pipeline yet in Phase 1. Adding one is a Phase 2+
concern, noted in the README roadmap, not built ahead of schedule.

Never run `terraform apply` in this repo without a reviewed plan artifact
and explicit go-ahead. This applies doubly to `examples/single-account`
since it's the one composition a reader might actually deploy.
