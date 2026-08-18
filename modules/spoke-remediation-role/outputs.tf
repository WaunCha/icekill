output "spoke_role_arn" {
  description = "ARN of the spoke remediation role. Matches the ARN modules/orchestrator's handler.py derives at runtime from AwsAccountId + environment; not consumed directly by any Terraform wiring."
  value       = aws_iam_role.spoke_remediation.arn
}

output "spoke_role_name" {
  description = "Name of the spoke remediation role."
  value       = aws_iam_role.spoke_remediation.name
}
