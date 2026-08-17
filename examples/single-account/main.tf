# Composition: wires all four modules together for one AWS account. See
# docs/plan-phase1.md, docs/plan-phase2.md, and CLAUDE.md in the repo
# root for the contract each module implements.

# Declared before module.orchestrator since it needs their outputs.
# Neither depends on orchestrator or detection.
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

  # Wired in regardless of remediation_mode: harmless when detect (the
  # handler never reads AUTOMATION_DOCUMENTS in that mode), and means
  # switching to contain later is just a remediation_mode change, not a
  # rewiring.
  automation_documents = {
    "S3.8"  = module.remediation_s3_public_access.automation_document_name
    "EC2.2" = module.remediation_ec2_default_sg.automation_document_name
  }

  automation_document_arns = [
    module.remediation_s3_public_access.automation_document_arn,
    module.remediation_ec2_default_sg.automation_document_arn,
  ]
}

module "detection" {
  source = "../../modules/detection"

  environment              = var.environment
  orchestrator_lambda_arn  = module.orchestrator.lambda_function_arn
  orchestrator_lambda_name = module.orchestrator.lambda_function_name
}
