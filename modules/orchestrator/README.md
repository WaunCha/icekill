# modules/orchestrator

**Status:** planned, not yet implemented (see [docs/plan-phase1.md](../../docs/plan-phase1.md)).

Lambda function invoked by the detection module's EventBridge rule. Parses
the incoming Security Hub finding, logs the action it *would* take, and
(Phase 1 only) updates the finding's workflow status to `NOTIFIED` so it
does not re-trigger. Performs no infrastructure mutation in Phase 1
regardless of `remediation_mode`.

Expected contents once implemented: `main.tf` (`aws_lambda_function`,
execution `aws_iam_role`/policy, `aws_cloudwatch_log_group`,
`aws_lambda_permission`), `variables.tf`, `outputs.tf`, `versions.tf`,
`src/handler.py` (boto3 + stdlib only).
