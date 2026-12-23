locals {
  name_prefix = "icekill-${var.environment}"

  common_tags = {
    Project     = "icekill"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

# Plain jsonencode() rather than the aws_iam_policy_document data source
# on purpose: that data source is pure local computation (no real AWS
# API call), but terraform test's mock_provider intercepts it like any
# other data source and returns a placeholder that is not valid JSON,
# which breaks any resource depending on it. jsonencode() is a built-in
# function, so it always computes for real regardless of provider
# mocking. Found by actually running `terraform test`, not by review.
locals {
  automation_assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "sts:AssumeRole"
        Principal = { Service = "ssm.amazonaws.com" }
      },
    ]
  })

  # Bucket name is a document parameter supplied at invocation time, not
  # known at deploy time, so this scopes to the S3 service and the two
  # actions the document actually calls, not to a specific bucket ARN.
  s3_public_access_automation_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "S3PublicAccessBlockReadWrite"
        Effect = "Allow"
        Action = [
          "s3:GetBucketPublicAccessBlock",
          "s3:PutBucketPublicAccessBlock",
        ]
        Resource = "arn:aws:s3:::*"
      },
    ]
  })
}

resource "aws_iam_role" "s3_public_access_automation" {
  name               = "${local.name_prefix}-remediate-s3-8"
  assume_role_policy = local.automation_assume_role_policy
  tags               = local.common_tags
}

resource "aws_iam_role_policy" "s3_public_access_automation" {
  name   = "${local.name_prefix}-remediate-s3-8"
  role   = aws_iam_role.s3_public_access_automation.id
  policy = local.s3_public_access_automation_policy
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
