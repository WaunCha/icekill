locals {
  name_prefix = "killice-${var.environment}"

  common_tags = {
    Project     = "killice"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

# Zips modules/orchestrator/src into a deploy artifact. boto3 ships in the
# Lambda runtime already, so this is a plain zip of the .py source, no
# pip install step. See CLAUDE.md "Windows constraints" for why the
# handler must stay boto3 + stdlib only.
data "archive_file" "orchestrator_source" {
  type        = "zip"
  source_dir  = "${path.module}/src"
  output_path = "${path.module}/build/orchestrator.zip"
}

# Plain jsonencode() rather than the aws_iam_policy_document data source
# on purpose: that data source is pure local computation (no real AWS
# API call), but terraform test's mock_provider intercepts it like any
# other data source and returns a placeholder that is not valid JSON,
# which breaks any resource depending on it. jsonencode() is a built-in
# function, so it always computes for real regardless of provider
# mocking. Found by actually running `terraform test`, not by review.
locals {
  orchestrator_assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "sts:AssumeRole"
        Principal = { Service = "lambda.amazonaws.com" }
      },
    ]
  })

  # AWS Security Hub does not support resource-level permissions for
  # BatchUpdateFindings (it isn't scoped to a hub or finding ARN in IAM),
  # so "*" here is the actual maximum precision available, not a
  # shortcut. Verified against the AWS Service Authorization Reference
  # and the Security Hub user guide's own example policies, both of
  # which use Resource: "*" for this action:
  # https://docs.aws.amazon.com/service-authorization/latest/reference/list_awssecurityhub.html
  # https://github.com/awsdocs/aws-security-hub-user-guide/blob/master/doc_source/finding-update-batchupdatefindings.md
  #
  # The SSM statement only gets added when automation_document_arns is
  # non-empty, so a detect-only deployment that never wires remediation
  # modules in gets no ssm:StartAutomationExecution permission at all,
  # not an unused one. No iam:PassRole: the documents embed their
  # AutomationAssumeRole as a document-level default (see
  # modules/remediation-*/documents/*.yaml.tpl) and handler.py never
  # overrides that parameter. PassRole is only required when the caller
  # explicitly passes a role ARN as an API parameter, not when the role
  # is embedded in the document's own default. See docs/plan-phase2.md
  # §3.1 for the source this was checked against.
  ssm_statements = length(var.automation_document_arns) > 0 ? [
    {
      Sid      = "InvokeRemediationAutomations"
      Effect   = "Allow"
      Action   = "ssm:StartAutomationExecution"
      Resource = var.automation_document_arns
    },
  ] : []

  orchestrator_permissions_policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid      = "SecurityHubUpdateFindings"
          Effect   = "Allow"
          Action   = "securityhub:BatchUpdateFindings"
          Resource = "*"
        },
        # The log group is created by this module (see
        # aws_cloudwatch_log_group below), so the role only needs to
        # write to it, not create it.
        {
          Sid      = "WriteOwnLogGroup"
          Effect   = "Allow"
          Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
          Resource = "${aws_cloudwatch_log_group.orchestrator.arn}:*"
        },
      ],
      local.ssm_statements
    )
  })
}

resource "aws_iam_role" "orchestrator" {
  name               = "${local.name_prefix}-orchestrator"
  assume_role_policy = local.orchestrator_assume_role_policy
  tags               = local.common_tags
}

resource "aws_iam_role_policy" "orchestrator" {
  name   = "${local.name_prefix}-orchestrator"
  role   = aws_iam_role.orchestrator.id
  policy = local.orchestrator_permissions_policy
}

resource "aws_cloudwatch_log_group" "orchestrator" {
  name              = "/aws/lambda/${local.name_prefix}-orchestrator"
  retention_in_days = var.lambda_log_retention_days
  tags              = local.common_tags
}

resource "aws_lambda_function" "orchestrator" {
  function_name = "${local.name_prefix}-orchestrator"
  description   = "KILLICE orchestrator: logs (detect) or invokes (contain) remediation for Security Hub findings (S3.8, EC2.2)."
  role          = aws_iam_role.orchestrator.arn
  handler       = "handler.lambda_handler"
  runtime       = "python3.12"
  timeout       = var.lambda_timeout_seconds
  memory_size   = var.lambda_memory_size_mb

  filename         = data.archive_file.orchestrator_source.output_path
  source_code_hash = data.archive_file.orchestrator_source.output_base64sha256

  environment {
    variables = {
      REMEDIATION_MODE     = var.remediation_mode
      LOG_LEVEL            = var.log_level
      AUTOMATION_DOCUMENTS = jsonencode(var.automation_documents)
    }
  }

  tags = local.common_tags

  depends_on = [
    aws_cloudwatch_log_group.orchestrator,
    aws_iam_role_policy.orchestrator,
  ]
}
