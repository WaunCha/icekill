locals {
  name_prefix = "icekill-${var.environment}"

  common_tags = {
    Project     = "icekill"
    Environment = var.environment
    ManagedBy   = "terraform"
  }

  # Consolidated Security Hub control findings, not the legacy
  # GeneratorId. See CLAUDE.md "Security Hub finding matching" for why,
  # and the prerequisite this assumes about the target account.
  security_control_ids = ["S3.8", "EC2.2"]

  # Only contain mode also takes NOTIFIED, to reach findings detect mode
  # already logged and to retry fixes that did not work. handler.py's
  # _should_contain decides which of those to act on. Without that check
  # this would loop: every status update emits another Imported event.
  workflow_statuses = var.remediation_mode == "contain" ? ["NEW", "NOTIFIED"] : ["NEW"]

  event_pattern = {
    source        = ["aws.securityhub"]
    "detail-type" = ["Security Hub Findings - Imported"]
    detail = {
      findings = {
        Compliance = {
          SecurityControlId = local.security_control_ids
          Status            = ["FAILED"]
        }
        RecordState = ["ACTIVE"]
        Workflow = {
          Status = local.workflow_statuses
        }
      }
    }
  }
}

resource "aws_cloudwatch_event_rule" "security_hub_findings" {
  name        = "${local.name_prefix}-detect-security-hub"
  description = "Matches Security Hub findings for controls S3.8 and EC2.2 failing (RecordState ACTIVE), routes to the orchestrator Lambda."

  event_pattern = jsonencode(local.event_pattern)

  tags = local.common_tags
}

resource "aws_cloudwatch_event_target" "orchestrator" {
  rule      = aws_cloudwatch_event_rule.security_hub_findings.name
  target_id = "orchestrator-lambda"
  arn       = var.orchestrator_lambda_arn
}

# Lives here rather than in modules/orchestrator: this is the caller
# granting itself permission to invoke the callee, which avoids a
# dependency cycle between the two modules (see docs/plan-phase1.md §4.1).
resource "aws_lambda_permission" "allow_eventbridge" {
  statement_id  = "AllowEventBridgeInvoke"
  action        = "lambda:InvokeFunction"
  function_name = var.orchestrator_lambda_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.security_hub_findings.arn
}
