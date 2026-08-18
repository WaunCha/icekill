output "orchestrator_lambda_function_name" {
  description = "Name of the orchestrator Lambda function. Find it in the console or tail its logs to see what it would do."
  value       = module.orchestrator.lambda_function_name
}

output "orchestrator_log_group_name" {
  description = "CloudWatch Logs group the orchestrator writes its structured decision logs to."
  value       = module.orchestrator.log_group_name
}

output "detection_event_rule_name" {
  description = "Name of the EventBridge rule matching S3.8 and EC2.2 finding-import events."
  value       = module.detection.event_rule_name
}

output "s3_remediation_document_name" {
  description = "Name of the SSM Automation document that fixes S3.8. Invoked automatically in contain mode via module.spoke_remediation_role; also runnable manually per modules/remediation-s3-public-access/README.md."
  value       = module.remediation_s3_public_access.automation_document_name
}

output "ec2_remediation_document_name" {
  description = "Name of the SSM Automation document that fixes EC2.2. Invoked automatically in contain mode via module.spoke_remediation_role; also runnable manually per modules/remediation-ec2-default-sg/README.md."
  value       = module.remediation_ec2_default_sg.automation_document_name
}

output "spoke_remediation_role_arn" {
  description = "ARN of this account's spoke remediation role, which the orchestrator assumes in contain mode. Self-trusting here: this account is acting as both hub and spoke."
  value       = module.spoke_remediation_role.spoke_role_arn
}
