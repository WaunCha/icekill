output "lambda_function_arn" {
  description = "ARN of the orchestrator Lambda function. Consumed by modules/detection as the EventBridge target."
  value       = aws_lambda_function.orchestrator.arn
}

output "lambda_function_name" {
  description = "Name of the orchestrator Lambda function."
  value       = aws_lambda_function.orchestrator.function_name
}

output "iam_role_arn" {
  description = "ARN of the orchestrator's Lambda execution role."
  value       = aws_iam_role.orchestrator.arn
}

output "log_group_name" {
  description = "Name of the CloudWatch Logs group the orchestrator writes to."
  value       = aws_cloudwatch_log_group.orchestrator.name
}
