# Native terraform test (1.6+), mocked aws provider (1.7+).
#
# Run from this module's directory:
#   terraform test

mock_provider "aws" {}

variables {
  environment               = "test"
  hub_orchestrator_role_arn = "arn:aws:iam::111111111111:role/icekill-test-orchestrator"
  automation_document_arns = [
    "arn:aws:ssm:us-east-1:222222222222:document/icekill-test-remediate-s3-8",
  ]
  automation_role_arns = [
    "arn:aws:iam::222222222222:role/icekill-test-remediate-s3-8",
  ]
}

run "rejects_malformed_hub_orchestrator_role_arn" {
  command = plan

  variables {
    hub_orchestrator_role_arn = "not-a-role-arn"
  }

  expect_failures = [
    var.hub_orchestrator_role_arn,
  ]
}

run "rejects_empty_automation_document_arns" {
  command = plan

  variables {
    automation_document_arns = []
  }

  expect_failures = [
    var.automation_document_arns,
  ]
}

run "rejects_wildcard_automation_role_arns" {
  command = plan

  variables {
    automation_role_arns = ["arn:aws:iam::222222222222:role/*"]
  }

  expect_failures = [
    var.automation_role_arns,
  ]
}

run "pass_role_limited_to_the_given_roles_and_ssm" {
  command = plan

  assert {
    condition = one([
      for s in jsondecode(local.permissions_policy).Statement : s if s.Action == "iam:PassRole"
    ]).Resource == ["arn:aws:iam::222222222222:role/icekill-test-remediate-s3-8"]
    error_message = "PassRole must cover exactly the automation roles passed in"
  }

  assert {
    condition = one([
      for s in jsondecode(local.permissions_policy).Statement : s if s.Action == "iam:PassRole"
    ]).Condition.StringEquals["iam:PassedToService"] == "ssm.amazonaws.com"
    error_message = "PassRole must be limited to SSM"
  }
}

run "role_name_matches_the_convention_orchestrator_relies_on" {
  command = plan

  assert {
    condition     = aws_iam_role.spoke_remediation.name == "icekill-test-spoke-remediation"
    error_message = "role name must be icekill-<environment>-spoke-remediation: handler.py derives this exact name at runtime"
  }
}

run "trust_policy_names_only_the_hub_orchestrator_role" {
  command = plan

  assert {
    condition     = strcontains(local.assume_role_policy, "arn:aws:iam::111111111111:role/icekill-test-orchestrator")
    error_message = "trust policy must reference the specific hub_orchestrator_role_arn passed in"
  }

  assert {
    condition     = !strcontains(local.assume_role_policy, "\"AWS\":\"*\"")
    error_message = "trust policy must never trust a wildcard principal"
  }
}

run "permissions_scoped_to_provided_document_arns_only" {
  command = plan

  assert {
    condition     = strcontains(local.permissions_policy, "ssm:StartAutomationExecution")
    error_message = "spoke role must be able to start the local automation documents"
  }

  assert {
    condition     = strcontains(local.permissions_policy, "icekill-test-remediate-s3-8")
    error_message = "policy should reference the specific document ARN passed in, not a wildcard"
  }

  assert {
    condition     = !strcontains(local.permissions_policy, "ssm:*")
    error_message = "spoke role must not have a wildcard ssm:* action"
  }
}
