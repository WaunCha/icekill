locals {
  name_prefix = "icekill-${var.environment}"

  common_tags = {
    Project     = "icekill"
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
  # As of Phase 3 this grants sts:AssumeRole, not a direct
  # ssm:StartAutomationExecution: the orchestrator no longer invokes SSM
  # in its own account, it assumes icekill-<environment>-spoke-remediation
  # in whichever account the finding actually came from (see
  # modules/spoke-remediation-role and docs/plan-phase3.md §4), then
  # calls StartAutomationExecution there using the assumed session. The
  # account ID segment is wildcarded on purpose: it is not knowable in
  # advance for an org-wide pipeline. The role *name* segment is not
  # wildcarded, which is the actual security boundary here. Only granted
  # when remediation_mode isn't detect, so a detect-only deployment gets
  # no cross-account capability at all, not an unused one.
  assume_role_statements = var.remediation_mode != "detect" ? [
    {
      Sid      = "AssumeSpokeRemediationRole"
      Effect   = "Allow"
      Action   = "sts:AssumeRole"
      Resource = "arn:aws:iam::*:role/${local.name_prefix}-spoke-remediation"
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
      local.assume_role_statements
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
  #checkov:skip=CKV_AWS_158:Logs hold finding IDs and ARNs, no secrets. The default CloudWatch encryption is enough.
  #checkov:skip=CKV_AWS_338:Retention is set by lambda_log_retention_days. 30 days keeps the example cheap.
  name              = "/aws/lambda/${local.name_prefix}-orchestrator"
  retention_in_days = var.lambda_log_retention_days
  tags              = local.common_tags
}

resource "aws_lambda_function" "orchestrator" {
  #checkov:skip=CKV_AWS_116:Known gap. A dead-letter queue and failure alarm are on the README roadmap.
  #checkov:skip=CKV_AWS_115:Low event volume. Reserving concurrency can fail in new accounts with a low quota.
  #checkov:skip=CKV_AWS_117:Only calls public AWS APIs, so a VPC would add a NAT gateway or endpoints for no benefit.
  #checkov:skip=CKV_AWS_173:Environment variables hold the mode, log level and environment name, no secrets.
  #checkov:skip=CKV_AWS_272:The zip is built from this repo at deploy time, there is no separate signing pipeline.
  #checkov:skip=CKV_AWS_50:One short function with structured logs, tracing would add little.
  function_name = "${local.name_prefix}-orchestrator"
  description   = "ICEKILL orchestrator: logs (detect) or invokes (contain) remediation for Security Hub findings (S3.8, EC2.2)."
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
      # Read by handler.py to construct the spoke role ARN
      # (arn:aws:iam::<AwsAccountId>:role/icekill-<ENVIRONMENT>-spoke-remediation).
      # Must match the environment used to deploy every spoke role this
      # orchestrator might need to assume; see docs/plan-phase3.md §4.
      ENVIRONMENT = var.environment
    }
  }

  tags = local.common_tags

  depends_on = [
    aws_cloudwatch_log_group.orchestrator,
    aws_iam_role_policy.orchestrator,
  ]
}
