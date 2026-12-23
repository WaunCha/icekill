data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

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

  ec2_default_sg_automation_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      # DescribeSecurityGroups does not support resource-level scoping.
      {
        Sid      = "DescribeSecurityGroups"
        Effect   = "Allow"
        Action   = "ec2:DescribeSecurityGroups"
        Resource = "*"
      },
      # Revoke* does support resource-level scoping to the
      # security-group resource type; scoped to this account/region
      # rather than "*" since the document only ever needs to touch
      # security groups.
      {
        Sid    = "RevokeSecurityGroupRules"
        Effect = "Allow"
        Action = [
          "ec2:RevokeSecurityGroupIngress",
          "ec2:RevokeSecurityGroupEgress",
        ]
        Resource = "arn:aws:ec2:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:security-group/*"
      },
    ]
  })
}

resource "aws_iam_role" "ec2_default_sg_automation" {
  name               = "${local.name_prefix}-remediate-ec2-2"
  assume_role_policy = local.automation_assume_role_policy
  tags               = local.common_tags
}

resource "aws_iam_role_policy" "ec2_default_sg_automation" {
  name   = "${local.name_prefix}-remediate-ec2-2"
  role   = aws_iam_role.ec2_default_sg_automation.id
  policy = local.ec2_default_sg_automation_policy
}

resource "aws_ssm_document" "ec2_default_sg" {
  name            = "${local.name_prefix}-remediate-ec2-2"
  document_type   = "Automation"
  document_format = "YAML"

  content = templatefile("${path.module}/documents/ec2-default-sg.yaml.tpl", {
    automation_role_arn = aws_iam_role.ec2_default_sg_automation.arn
    verify_script       = file("${path.module}/scripts/verify_no_rules.py")
  })

  tags = local.common_tags
}
