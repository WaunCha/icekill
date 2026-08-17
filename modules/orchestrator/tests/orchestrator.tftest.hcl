# Native terraform test (1.6+), using a mocked aws provider (1.7+) so
# this runs with no real credentials and no cost. Run for real
# (terraform 1.15.8): 4/4 passing.
#
# Run from this module's directory:
#   terraform test

mock_provider "aws" {}

# Without this, mock_provider generates a random placeholder string for
# aws_iam_role.orchestrator's computed arn under command = apply. That's
# fine for values used as opaque string content (e.g. interpolated into
# a JSON policy), but aws_lambda_function's `role` argument is
# provider-validated to look like an ARN, so a run block using command =
# apply and touching that dependency chain fails without a realistic
# override here.
override_resource {
  target = aws_iam_role.orchestrator
  values = {
    arn = "arn:aws:iam::123456789012:role/killice-test-orchestrator"
  }
}

run "rejects_invalid_remediation_mode" {
  command = plan

  variables {
    environment      = "test"
    remediation_mode = "not-a-real-mode"
  }

  expect_failures = [
    var.remediation_mode,
  ]
}

run "rejects_invalid_log_level" {
  command = plan

  variables {
    environment = "test"
    log_level   = "VERBOSE"
  }

  expect_failures = [
    var.log_level,
  ]
}

run "detect_mode_plans_with_expected_naming" {
  command = plan

  variables {
    environment      = "test"
    remediation_mode = "detect"
  }

  assert {
    condition     = aws_lambda_function.orchestrator.function_name == "killice-test-orchestrator"
    error_message = "Lambda function name should follow the killice-<environment>-orchestrator convention"
  }

  assert {
    condition     = aws_cloudwatch_log_group.orchestrator.name == "/aws/lambda/killice-test-orchestrator"
    error_message = "Log group name should match the Lambda function name"
  }

  assert {
    condition     = aws_lambda_function.orchestrator.runtime == "python3.12"
    error_message = "Orchestrator must run on python3.12"
  }
}

run "default_environment_is_dev" {
  command = plan

  assert {
    condition     = aws_lambda_function.orchestrator.function_name == "killice-dev-orchestrator"
    error_message = "environment should default to dev when not set"
  }

  assert {
    condition     = var.remediation_mode == "detect"
    error_message = "remediation_mode must default to detect (see CLAUDE.md: must not change without asking)"
  }
}

run "rejects_contain_mode_without_automation_documents" {
  command = plan

  variables {
    environment      = "test"
    remediation_mode = "contain"
    # automation_documents left at its default {} on purpose.
  }

  expect_failures = [
    var.automation_documents,
  ]
}

run "accepts_contain_mode_with_automation_documents" {
  command = plan

  variables {
    environment          = "test"
    remediation_mode     = "contain"
    automation_documents = { "S3.8" = "killice-test-remediate-s3-8" }
  }

  assert {
    condition     = var.remediation_mode == "contain"
    error_message = "contain mode with automation_documents set should plan cleanly"
  }
}

run "no_ssm_permission_without_automation_document_arns" {
  # apply, not plan: orchestrator_permissions_policy interpolates
  # aws_cloudwatch_log_group.orchestrator.arn, and a new log group's ARN
  # is only known after apply, mocked provider or not (same reason as
  # the remediation modules' document-content tests).
  command = apply

  variables {
    environment = "test"
    # automation_document_arns left at its default [] on purpose.
  }

  assert {
    condition     = !strcontains(local.orchestrator_permissions_policy, "ssm:StartAutomationExecution")
    error_message = "a deployment with no automation_document_arns wired in must get no SSM permission at all"
  }
}

run "ssm_permission_scoped_to_provided_document_arns" {
  # apply, not plan: same reason as the run block above.
  command = apply

  variables {
    environment = "test"
    automation_document_arns = [
      "arn:aws:ssm:us-east-1:123456789012:document/killice-test-remediate-s3-8",
    ]
  }

  assert {
    condition     = strcontains(local.orchestrator_permissions_policy, "ssm:StartAutomationExecution")
    error_message = "wiring in automation_document_arns should grant ssm:StartAutomationExecution"
  }

  assert {
    condition     = strcontains(local.orchestrator_permissions_policy, "killice-test-remediate-s3-8")
    error_message = "the policy should reference the specific document ARN passed in, not a wildcard"
  }

  assert {
    condition     = !strcontains(local.orchestrator_permissions_policy, "iam:PassRole")
    error_message = "no PassRole needed: the documents embed their AutomationAssumeRole as a default, see main.tf comment"
  }
}
