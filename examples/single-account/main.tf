# Composition: wires all five modules together for one AWS account,
# acting as its own hub and spoke (see docs/plan-phase3.md §6). See
# docs/plan-phase1.md, docs/plan-phase2.md, docs/plan-phase3.md, and
# CLAUDE.md in the repo root for the contract each module implements.

# Declared before module.orchestrator: module.spoke_remediation_role
# needs their outputs, and orchestrator's own IAM policy no longer
# depends on either directly (Phase 3: it assumes a spoke role by naming
# convention, not by explicit wiring).
module "remediation_s3_public_access" {
  source = "../../modules/remediation-s3-public-access"

  environment = var.environment
}

module "remediation_ec2_default_sg" {
  source = "../../modules/remediation-ec2-default-sg"

  environment = var.environment
}

module "orchestrator" {
  source = "../../modules/orchestrator"

  environment               = var.environment
  remediation_mode          = var.remediation_mode
  lambda_log_retention_days = var.lambda_log_retention_days
}

# This account acting as its own spoke: the orchestrator's contain mode
# always assumes icekill-<environment>-spoke-remediation in the finding's
# own account, even when that account is this one. Self-trusting (its
# hub_orchestrator_role_arn is this same deployment's orchestrator role)
# proves the hub/spoke code path works without a real second account.
module "spoke_remediation_role" {
  source = "../../modules/spoke-remediation-role"

  environment               = var.environment
  hub_orchestrator_role_arn = module.orchestrator.iam_role_arn

  automation_document_arns = [
    module.remediation_s3_public_access.automation_document_arn,
    module.remediation_ec2_default_sg.automation_document_arn,
  ]

  automation_role_arns = [
    module.remediation_s3_public_access.automation_role_arn,
    module.remediation_ec2_default_sg.automation_role_arn,
  ]
}

module "detection" {
  source = "../../modules/detection"

  environment              = var.environment
  remediation_mode         = var.remediation_mode
  orchestrator_lambda_arn  = module.orchestrator.lambda_function_arn
  orchestrator_lambda_name = module.orchestrator.lambda_function_name
}
