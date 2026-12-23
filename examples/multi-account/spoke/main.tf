# Spoke (member account) composition: the same two remediation modules
# examples/single-account uses, plus the IAM role that lets the hub's
# orchestrator reach in and invoke them. Applied once per member
# account, with that account's own credentials/backend, not from the
# hub's Terraform run: see docs/plan-phase3.md §6 for why this is a
# separate composition rather than one multi-provider run.

module "remediation_s3_public_access" {
  source = "../../../modules/remediation-s3-public-access"

  environment = var.environment
}

module "remediation_ec2_default_sg" {
  source = "../../../modules/remediation-ec2-default-sg"

  environment = var.environment
}

module "spoke_remediation_role" {
  source = "../../../modules/spoke-remediation-role"

  environment               = var.environment
  hub_orchestrator_role_arn = var.hub_orchestrator_role_arn

  automation_document_arns = [
    module.remediation_s3_public_access.automation_document_arn,
    module.remediation_ec2_default_sg.automation_document_arn,
  ]

  automation_role_arns = [
    module.remediation_s3_public_access.automation_role_arn,
    module.remediation_ec2_default_sg.automation_role_arn,
  ]
}
