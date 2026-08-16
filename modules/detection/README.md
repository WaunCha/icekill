# modules/detection

**Status:** planned, not yet implemented (see [docs/plan-phase1.md](../../docs/plan-phase1.md)).

EventBridge rule that matches Security Hub finding-import events for the two
Phase 1 controls (S3.8, EC2.2) and forwards them to the orchestrator Lambda.

Expected contents once implemented: `main.tf` (`aws_cloudwatch_event_rule`,
`aws_cloudwatch_event_target`), `variables.tf`, `outputs.tf`, `versions.tf`.
