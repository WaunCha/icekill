# Native terraform test (1.6+), using a mocked aws provider (1.7+) so
# this runs with no real credentials and no cost. See CLAUDE.md "Tooling
# availability": not yet run in this environment, terraform was not found
# on PATH when this repo was scaffolded.
#
# Run from this module's directory:
#   terraform test

mock_provider "aws" {}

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
