locals {
  name_prefix = "killice-${var.environment}"

  common_tags = {
    Project     = "killice"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

data "aws_iam_policy_document" "automation_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ssm.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "s3_public_access_automation" {
  name               = "${local.name_prefix}-remediate-s3-8"
  assume_role_policy = data.aws_iam_policy_document.automation_assume_role.json
  tags               = local.common_tags
}

data "aws_iam_policy_document" "s3_public_access_automation" {
  # Bucket name is a document parameter supplied at invocation time, not
  # known at deploy time, so this scopes to the S3 service and the two
  # actions the document actually calls, not to a specific bucket ARN.
  statement {
    sid    = "S3PublicAccessBlockReadWrite"
    effect = "Allow"
    actions = [
      "s3:GetBucketPublicAccessBlock",
      "s3:PutBucketPublicAccessBlock",
    ]
    resources = ["arn:aws:s3:::*"]
  }
}

resource "aws_iam_role_policy" "s3_public_access_automation" {
  name   = "${local.name_prefix}-remediate-s3-8"
  role   = aws_iam_role.s3_public_access_automation.id
  policy = data.aws_iam_policy_document.s3_public_access_automation.json
}

resource "aws_ssm_document" "s3_public_access" {
  name            = "${local.name_prefix}-remediate-s3-8"
  document_type   = "Automation"
  document_format = "YAML"

  content = templatefile("${path.module}/documents/s3-public-access.yaml.tpl", {
    automation_role_arn = aws_iam_role.s3_public_access_automation.arn
  })

  tags = local.common_tags
}
