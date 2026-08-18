output "orchestrator_role_arn" {
  description = "ARN of the orchestrator's IAM role. Pass this as hub_orchestrator_role_arn to every examples/multi-account/spoke deployment: it is the only principal each spoke role trusts."
  value       = module.orchestrator.iam_role_arn
}

output "orchestrator_lambda_function_name" {
  description = "Name of the orchestrator Lambda function."
  value       = module.orchestrator.lambda_function_name
}

output "orchestrator_log_group_name" {
  description = "CloudWatch Logs group the orchestrator writes its structured decision logs to."
  value       = module.orchestrator.log_group_name
}

output "detection_event_rule_name" {
  description = "Name of the EventBridge rule matching S3.8 and EC2.2 finding-import events, aggregated from every member account once Security Hub delegated administration is configured."
  value       = module.detection.event_rule_name
}
