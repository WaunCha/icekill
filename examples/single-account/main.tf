# Phase 1 composition: wires all four modules together for one AWS
# account. See docs/plan-phase1.md and CLAUDE.md in the repo root for the
# contract each module implements and what is deliberately not wired up
# yet (the two remediation modules are deployed but not invoked).

module "orchestrator" {
  source = "../../modules/orchestrator"

  environment               = var.environment
  remediation_mode          = var.remediation_mode
  lambda_log_retention_days = var.lambda_log_retention_days
}

module "detection" {
  source = "../../modules/detection"

  environment               = var.environment
  orchestrator_lambda_arn   = module.orchestrator.lambda_function_arn
  orchestrator_lambda_name  = module.orchestrator.lambda_function_name
}

# Deployed standalone, invocable manually for testing. Not called by
# module.orchestrator or module.detection: wiring the orchestrator to
# invoke these is a Phase 2 (contain/auto mode) change.
module "remediation_s3_public_access" {
  source = "../../modules/remediation-s3-public-access"

  environment = var.environment
}

module "remediation_ec2_default_sg" {
  source = "../../modules/remediation-ec2-default-sg"

  environment = var.environment
}
