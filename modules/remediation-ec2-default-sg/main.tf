data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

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

resource "aws_iam_role" "ec2_default_sg_automation" {
  name               = "${local.name_prefix}-remediate-ec2-2"
  assume_role_policy = data.aws_iam_policy_document.automation_assume_role.json
  tags               = local.common_tags
}

data "aws_iam_policy_document" "ec2_default_sg_automation" {
  # DescribeSecurityGroups does not support resource-level scoping.
  statement {
    sid       = "DescribeSecurityGroups"
    effect    = "Allow"
    actions   = ["ec2:DescribeSecurityGroups"]
    resources = ["*"]
  }

  # Revoke* does support resource-level scoping to the security-group
  # resource type; scoped to this account/region rather than "*" since
  # the document only ever needs to touch security groups.
  statement {
    sid    = "RevokeSecurityGroupRules"
    effect = "Allow"
    actions = [
      "ec2:RevokeSecurityGroupIngress",
      "ec2:RevokeSecurityGroupEgress",
    ]
    resources = [
      "arn:aws:ec2:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:security-group/*",
    ]
  }
}

resource "aws_iam_role_policy" "ec2_default_sg_automation" {
  name   = "${local.name_prefix}-remediate-ec2-2"
  role   = aws_iam_role.ec2_default_sg_automation.id
  policy = data.aws_iam_policy_document.ec2_default_sg_automation.json
}

resource "aws_ssm_document" "ec2_default_sg" {
  name            = "${local.name_prefix}-remediate-ec2-2"
  document_type   = "Automation"
  document_format = "YAML"

  content = templatefile("${path.module}/documents/ec2-default-sg.yaml.tpl", {
    automation_role_arn = aws_iam_role.ec2_default_sg_automation.arn
  })

  tags = local.common_tags
}
