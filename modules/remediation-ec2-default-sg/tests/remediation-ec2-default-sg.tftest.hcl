# Native terraform test (1.6+), mocked aws provider (1.7+). Most runs use
# command = plan; the one asserting on rendered document content uses
# command = apply, since that content depends on a new IAM role's ARN via
# templatefile(), which is only known after apply (mocked provider or
# not; see that run block for why).
#
# Run for real (terraform 1.15.8): 5/5 passing.
#
# Run from this module's directory:
#   terraform test

mock_provider "aws" {}

run "resources_follow_naming_convention" {
  command = plan

  variables {
    environment = "test"
  }

  assert {
    condition     = aws_ssm_document.ec2_default_sg.name == "icekill-test-remediate-ec2-2"
    error_message = "SSM document name should follow the icekill-<environment>-remediate-ec2-2 convention"
  }

  assert {
    condition     = aws_iam_role.ec2_default_sg_automation.name == "icekill-test-remediate-ec2-2"
    error_message = "IAM role name should match the document name"
  }
}

run "document_is_an_automation_document" {
  command = plan

  assert {
    condition     = aws_ssm_document.ec2_default_sg.document_type == "Automation"
    error_message = "This must be an Automation document, not a Command document"
  }
}

run "document_content_calls_the_expected_ec2_apis" {
  # apply, not plan: content is rendered via templatefile() from
  # aws_iam_role.ec2_default_sg_automation.arn, and a new resource's ARN
  # is only known after apply, mocked provider or not. Free and safe
  # against a mocked provider; no real resources are created.
  command = apply

  assert {
    condition     = strcontains(aws_ssm_document.ec2_default_sg.content, "DescribeSecurityGroups")
    error_message = "Document must read the group's current rules before revoking them"
  }

  assert {
    condition     = strcontains(aws_ssm_document.ec2_default_sg.content, "RevokeSecurityGroupIngress")
    error_message = "Document must revoke ingress rules"
  }

  assert {
    condition     = strcontains(aws_ssm_document.ec2_default_sg.content, "RevokeSecurityGroupEgress")
    error_message = "Document must revoke egress rules"
  }

  assert {
    condition     = !strcontains(aws_ssm_document.ec2_default_sg.content, "AuthorizeSecurityGroup")
    error_message = "Document must only ever remove rules, never add them"
  }
}

run "document_fails_if_rules_remain" {
  # apply, not plan: same reason as the run block above. yamldecode also
  # proves the embedded script did not break the document's YAML.
  command = apply

  assert {
    condition     = reverse(yamldecode(aws_ssm_document.ec2_default_sg.content).mainSteps)[0].name == "verifyNoRulesRemain"
    error_message = "Verification must be the last step"
  }

  assert {
    condition     = try(reverse(yamldecode(aws_ssm_document.ec2_default_sg.content).mainSteps)[0].onFailure, "Abort") == "Abort"
    error_message = "A failed verification must fail the execution"
  }

  assert {
    condition     = trimspace(reverse(yamldecode(aws_ssm_document.ec2_default_sg.content).mainSteps)[0].inputs.Script) == trimspace(file("scripts/verify_no_rules.py"))
    error_message = "The embedded script must match scripts/verify_no_rules.py exactly"
  }
}

run "iam_policy_scopes_revoke_to_security_groups_only" {
  command = plan

  assert {
    condition     = strcontains(local.ec2_default_sg_automation_policy, "security-group/*")
    error_message = "Revoke* actions should be scoped to the security-group resource type"
  }

  assert {
    condition     = !strcontains(local.ec2_default_sg_automation_policy, "ec2:*")
    error_message = "Automation role must not have a wildcard ec2:* action"
  }

  assert {
    condition     = !strcontains(local.ec2_default_sg_automation_policy, "AuthorizeSecurityGroup")
    error_message = "Automation role must never be able to add rules, only revoke them"
  }
}
