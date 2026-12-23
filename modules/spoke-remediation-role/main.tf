# The role name here is load-bearing: modules/orchestrator's handler.py
# derives this exact name (icekill-<environment>-spoke-remediation) at
# runtime to construct the ARN it assumes into, per the naming
# convention in docs/plan-phase3.md §4. Renaming this resource's `name`
# argument without updating handler.py's _spoke_role_arn breaks
# every cross-account remediation call at once, silently, until the
# first contain-mode invocation fails.
locals {
  name_prefix = "icekill-${var.environment}"

  common_tags = {
    Project     = "icekill"
    Environment = var.environment
    ManagedBy   = "terraform"
  }

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "sts:AssumeRole"
        Principal = { AWS = var.hub_orchestrator_role_arn }
      },
    ]
  })

  permissions_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "InvokeLocalRemediationAutomations"
        Effect   = "Allow"
        Action   = "ssm:StartAutomationExecution"
        Resource = var.automation_document_arns
      },
      # Starting an automation that runs as its own role means passing
      # that role to SSM. The condition stops this role from passing them
      # to any other service.
      {
        Sid      = "PassAutomationRolesToSsm"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = var.automation_role_arns
        Condition = {
          StringEquals = { "iam:PassedToService" = "ssm.amazonaws.com" }
        }
      },
    ]
  })
}

resource "aws_iam_role" "spoke_remediation" {
  name               = "${local.name_prefix}-spoke-remediation"
  assume_role_policy = local.assume_role_policy
  tags               = local.common_tags
}

resource "aws_iam_role_policy" "spoke_remediation" {
  name   = "${local.name_prefix}-spoke-remediation"
  role   = aws_iam_role.spoke_remediation.id
  policy = local.permissions_policy
}
