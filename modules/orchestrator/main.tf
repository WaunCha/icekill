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

data "aws_iam_policy_document" "orchestrator_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "orchestrator" {
  name               = "${local.name_prefix}-orchestrator"
  assume_role_policy = data.aws_iam_policy_document.orchestrator_assume_role.json
  tags               = local.common_tags
}

data "aws_iam_policy_document" "orchestrator_permissions" {
  # AWS Security Hub does not support resource-level permissions for
  # BatchUpdateFindings (it isn't scoped to a hub or finding ARN in IAM),
  # so "*" here is the actual maximum precision available, not a shortcut.
  # Re-verify against the current AWS Service Authorization Reference
  # before a real deployment, since this is exactly the kind of detail
  # AWS updates over time.
  statement {
    sid       = "SecurityHubUpdateFindings"
    effect    = "Allow"
    actions   = ["securityhub:BatchUpdateFindings"]
    resources = ["*"]
  }

  # The log group is created by this module (see aws_cloudwatch_log_group
  # below), so the role only needs to write to it, not create it.
  statement {
    sid       = "WriteOwnLogGroup"
    effect    = "Allow"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.orchestrator.arn}:*"]
  }
}

resource "aws_iam_role_policy" "orchestrator" {
  name   = "${local.name_prefix}-orchestrator"
  role   = aws_iam_role.orchestrator.id
  policy = data.aws_iam_policy_document.orchestrator_permissions.json
}

resource "aws_cloudwatch_log_group" "orchestrator" {
  name              = "/aws/lambda/${local.name_prefix}-orchestrator"
  retention_in_days = var.lambda_log_retention_days
  tags              = local.common_tags
}

resource "aws_lambda_function" "orchestrator" {
  function_name = "${local.name_prefix}-orchestrator"
  description   = "KILLICE Phase 1 orchestrator: logs intended remediation for Security Hub findings (S3.8, EC2.2), performs no mutation."
  role          = aws_iam_role.orchestrator.arn
  handler       = "handler.lambda_handler"
  runtime       = "python3.12"
  timeout       = var.lambda_timeout_seconds
  memory_size   = var.lambda_memory_size_mb

  filename         = data.archive_file.orchestrator_source.output_path
  source_code_hash = data.archive_file.orchestrator_source.output_base64sha256

  environment {
    variables = {
      REMEDIATION_MODE = var.remediation_mode
      LOG_LEVEL        = var.log_level
    }
  }

  tags = local.common_tags

  depends_on = [
    aws_cloudwatch_log_group.orchestrator,
    aws_iam_role_policy.orchestrator,
  ]
}
