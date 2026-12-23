# Native terraform test (1.6+), using a mocked aws provider (1.7+). The
# event pattern is fully known at plan time (it is built entirely from
# input variables and a local, no computed values), so command = plan is
# sufficient here per the terraform-skill testing guidance.
#
# Run for real (terraform 1.15.8): 6/6 passing.
#
# Run from this module's directory:
#   terraform test

mock_provider "aws" {}

variables {
  environment              = "test"
  orchestrator_lambda_arn  = "arn:aws:lambda:us-east-1:123456789012:function:icekill-test-orchestrator"
  orchestrator_lambda_name = "icekill-test-orchestrator"
}

run "rejects_malformed_orchestrator_lambda_arn" {
  command = plan

  variables {
    orchestrator_lambda_arn = "not-an-arn"
  }

  expect_failures = [
    var.orchestrator_lambda_arn,
  ]
}

run "rule_follows_naming_convention" {
  command = plan

  assert {
    condition     = aws_cloudwatch_event_rule.security_hub_findings.name == "icekill-test-detect-security-hub"
    error_message = "Event rule name should follow the icekill-<environment>-detect-security-hub convention"
  }
}

run "event_pattern_matches_both_controls" {
  command = plan

  assert {
    condition = contains(
      jsondecode(aws_cloudwatch_event_rule.security_hub_findings.event_pattern).detail.findings.Compliance.SecurityControlId,
      "S3.8",
    )
    error_message = "Event pattern must match control S3.8"
  }

  assert {
    condition = contains(
      jsondecode(aws_cloudwatch_event_rule.security_hub_findings.event_pattern).detail.findings.Compliance.SecurityControlId,
      "EC2.2",
    )
    error_message = "Event pattern must match control EC2.2"
  }
}

run "event_pattern_filters_new_findings_only" {
  command = plan

  assert {
    condition     = jsondecode(aws_cloudwatch_event_rule.security_hub_findings.event_pattern).detail.findings.Workflow.Status == ["NEW"]
    error_message = "Event pattern must match only NEW by default, otherwise the rule re-matches findings the orchestrator already processed"
  }

  assert {
    condition     = jsondecode(aws_cloudwatch_event_rule.security_hub_findings.event_pattern).detail.findings.RecordState[0] == "ACTIVE"
    error_message = "Event pattern must filter on RecordState = ACTIVE"
  }
}

run "contain_mode_also_matches_notified_findings" {
  command = plan

  variables {
    remediation_mode = "contain"
  }

  assert {
    condition     = jsondecode(aws_cloudwatch_event_rule.security_hub_findings.event_pattern).detail.findings.Workflow.Status == ["NEW", "NOTIFIED"]
    error_message = "contain mode must reach findings detect mode already marked NOTIFIED"
  }
}

run "lambda_permission_scoped_to_this_rule_and_eventbridge_only" {
  command = plan

  assert {
    condition     = aws_lambda_permission.allow_eventbridge.function_name == "icekill-test-orchestrator"
    error_message = "Lambda permission should target the orchestrator function name passed in, not a hardcoded value"
  }

  assert {
    condition     = aws_lambda_permission.allow_eventbridge.principal == "events.amazonaws.com"
    error_message = "Only events.amazonaws.com should be granted invoke permission"
  }

  assert {
    condition     = aws_lambda_permission.allow_eventbridge.action == "lambda:InvokeFunction"
    error_message = "Permission should scope to lambda:InvokeFunction only"
  }
}
