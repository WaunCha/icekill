output "event_rule_arn" {
  description = "ARN of the EventBridge rule matching S3.8 and EC2.2 finding-import events."
  value       = aws_cloudwatch_event_rule.security_hub_findings.arn
}

output "event_rule_name" {
  description = "Name of the EventBridge rule matching S3.8 and EC2.2 finding-import events."
  value       = aws_cloudwatch_event_rule.security_hub_findings.name
}
