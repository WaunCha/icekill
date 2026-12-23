# Native terraform test (1.6+), using a mocked aws provider (1.7+) so
# this runs with no real credentials and no cost. Run for real
# (terraform 1.15.8): 7/7 passing.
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
    arn = "arn:aws:iam::123456789012:role/icekill-test-orchestrator"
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
    condition     = aws_lambda_function.orchestrator.function_name == "icekill-test-orchestrator"
    error_message = "Lambda function name should follow the icekill-<environment>-orchestrator convention"
  }

  assert {
    condition     = aws_cloudwatch_log_group.orchestrator.name == "/aws/lambda/icekill-test-orchestrator"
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
    condition     = aws_lambda_function.orchestrator.function_name == "icekill-dev-orchestrator"
    error_message = "environment should default to dev when not set"
  }

  assert {
    condition     = var.remediation_mode == "detect"
    error_message = "remediation_mode must default to detect (see CLAUDE.md: must not change without asking)"
  }
}

run "no_assume_role_permission_in_detect_mode" {
  # apply, not plan: orchestrator_permissions_policy interpolates
  # aws_cloudwatch_log_group.orchestrator.arn, and a new log group's ARN
  # is only known after apply, mocked provider or not (same reason as
  # the remediation modules' document-content tests).
  command = apply

  variables {
    environment      = "test"
    remediation_mode = "detect"
  }

  assert {
    condition     = !strcontains(local.orchestrator_permissions_policy, "sts:AssumeRole")
    error_message = "a detect-mode deployment must get no cross-account capability at all"
  }
}

run "assume_role_permission_scoped_to_spoke_role_name_pattern" {
  # apply, not plan: same reason as the run block above.
  command = apply

  variables {
    environment      = "test"
    remediation_mode = "contain"
  }

  assert {
    condition     = strcontains(local.orchestrator_permissions_policy, "sts:AssumeRole")
    error_message = "contain mode should grant sts:AssumeRole"
  }

  assert {
    condition     = strcontains(local.orchestrator_permissions_policy, "arn:aws:iam::*:role/icekill-test-spoke-remediation")
    error_message = "the policy should be scoped to the icekill-<environment>-spoke-remediation role name, account ID wildcarded"
  }

  assert {
    condition     = !strcontains(local.orchestrator_permissions_policy, "ssm:StartAutomationExecution")
    error_message = "Phase 3 orchestrator must not call SSM directly; it assumes a spoke role and calls SSM there instead"
  }

  assert {
    condition     = !strcontains(local.orchestrator_permissions_policy, "iam:PassRole")
    error_message = "the hub role must not hold PassRole; it belongs to each spoke role, which is what starts the automation"
  }
}

run "auto_mode_also_gets_assume_role_permission" {
  # apply, not plan: same reason as the run blocks above.
  command = apply

  variables {
    environment      = "test"
    remediation_mode = "auto"
  }

  assert {
    condition     = strcontains(local.orchestrator_permissions_policy, "sts:AssumeRole")
    error_message = "the permission is granted per remediation_mode != detect, not per-mode; auto gets it too even though it doesn't use it yet"
  }
}
