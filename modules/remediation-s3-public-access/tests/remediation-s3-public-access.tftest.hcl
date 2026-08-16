# Native terraform test (1.6+), mocked aws provider (1.7+), command = plan
# throughout. templatefile() runs for real (it's a local function, not a
# provider call), so these assertions exercise the actual rendered
# document content, not a mock.
#
# Not yet run in this environment: terraform was not found on PATH when
# this repo was scaffolded (see CLAUDE.md "Tooling availability").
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
    condition     = aws_ssm_document.s3_public_access.name == "killice-test-remediate-s3-8"
    error_message = "SSM document name should follow the killice-<environment>-remediate-s3-8 convention"
  }

  assert {
    condition     = aws_iam_role.s3_public_access_automation.name == "killice-test-remediate-s3-8"
    error_message = "IAM role name should match the document name"
  }
}

run "document_is_an_automation_document" {
  command = plan

  assert {
    condition     = aws_ssm_document.s3_public_access.document_type == "Automation"
    error_message = "This must be an Automation document, not a Command document"
  }

  assert {
    condition     = aws_ssm_document.s3_public_access.document_format == "YAML"
    error_message = "Document format should be YAML"
  }
}

run "document_content_calls_the_expected_s3_apis" {
  command = plan

  assert {
    condition     = strcontains(aws_ssm_document.s3_public_access.content, "PutPublicAccessBlock")
    error_message = "Document must call PutPublicAccessBlock; that is the actual fix"
  }

  assert {
    condition     = strcontains(aws_ssm_document.s3_public_access.content, "BucketName")
    error_message = "Document must take BucketName as a parameter"
  }

  assert {
    condition     = strcontains(aws_ssm_document.s3_public_access.content, "BlockPublicAcls: true")
    error_message = "Document must set all four public access block settings to true"
  }
}

run "iam_policy_scoped_to_public_access_block_actions_only" {
  command = plan

  assert {
    condition     = strcontains(data.aws_iam_policy_document.s3_public_access_automation.json, "s3:PutBucketPublicAccessBlock")
    error_message = "Automation role must be able to call PutBucketPublicAccessBlock"
  }

  assert {
    condition     = !strcontains(data.aws_iam_policy_document.s3_public_access_automation.json, "s3:*")
    error_message = "Automation role must not have a wildcard s3:* action"
  }
}
