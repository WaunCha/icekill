# Hub account composition: detection + orchestrator only. No local
# remediation modules here on purpose: a dedicated security-tooling hub
# account is assumed not to run the kind of workloads S3.8/EC2.2 apply
# to. If it does, deploy examples/multi-account/spoke into it too,
# trusting this same orchestrator role (see that example's README).
# See docs/plan-phase3.md.

module "orchestrator" {
  source = "../../../modules/orchestrator"

  environment               = var.environment
  remediation_mode          = var.remediation_mode
  lambda_log_retention_days = var.lambda_log_retention_days
}

module "detection" {
  source = "../../../modules/detection"

  environment              = var.environment
  remediation_mode         = var.remediation_mode
  orchestrator_lambda_arn  = module.orchestrator.lambda_function_arn
  orchestrator_lambda_name = module.orchestrator.lambda_function_name
}
