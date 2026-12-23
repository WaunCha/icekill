output "automation_document_name" {
  description = "Name of the SSM Automation document implementing the EC2.2 fix. Invocable manually (aws ssm start-automation-execution) for testing."
  value       = aws_ssm_document.ec2_default_sg.name
}

output "automation_document_arn" {
  description = "ARN of the SSM Automation document."
  value       = aws_ssm_document.ec2_default_sg.arn
}

output "automation_role_arn" {
  description = "ARN of the IAM role the automation assumes. Pass to modules/spoke-remediation-role as part of automation_role_arns."
  value       = aws_iam_role.ec2_default_sg_automation.arn
}
