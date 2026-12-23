variable "environment" {
  description = "Deployment environment name, used in resource naming and tags (e.g. dev, prod)."
  type        = string
  default     = "dev"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.environment))
    error_message = "environment must be a non-empty string of lowercase letters, numbers, and hyphens."
  }
}

variable "orchestrator_lambda_arn" {
  description = "ARN of the orchestrator Lambda function to invoke when a matching Security Hub finding is imported. Pass in the lambda_function_arn output of modules/orchestrator; this module does not look it up itself, to avoid a dependency cycle between the two modules."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-zA-Z-]*:lambda:", var.orchestrator_lambda_arn))
    error_message = "orchestrator_lambda_arn must be a Lambda function ARN (arn:aws:lambda:...)."
  }
}

variable "orchestrator_lambda_name" {
  description = "Name of the orchestrator Lambda function, used to scope the EventBridge invoke permission. Pass in the lambda_function_name output of modules/orchestrator."
  type        = string

  validation {
    condition     = length(var.orchestrator_lambda_name) > 0
    error_message = "orchestrator_lambda_name must not be empty."
  }
}

variable "remediation_mode" {
  description = "Must match modules/orchestrator's remediation_mode. detect and auto match NEW findings only; contain also matches NOTIFIED ones, so findings logged earlier in detect mode still get fixed."
  type        = string
  default     = "detect"

  validation {
    condition     = contains(["detect", "contain", "auto"], var.remediation_mode)
    error_message = "remediation_mode must be one of: detect, contain, auto."
  }
}
