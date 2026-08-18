output "s3_remediation_document_name" {
  description = "Name of the SSM Automation document that fixes S3.8 in this account."
  value       = module.remediation_s3_public_access.automation_document_name
}

output "ec2_remediation_document_name" {
  description = "Name of the SSM Automation document that fixes EC2.2 in this account."
  value       = module.remediation_ec2_default_sg.automation_document_name
}

output "spoke_remediation_role_arn" {
  description = "ARN of this account's spoke remediation role. Matches what the hub orchestrator derives at runtime; exposed for visibility/debugging, not consumed by any Terraform wiring."
  value       = module.spoke_remediation_role.spoke_role_arn
}
