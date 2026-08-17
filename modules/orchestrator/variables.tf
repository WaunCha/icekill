variable "environment" {
  description = "Deployment environment name, used in resource naming and tags (e.g. dev, prod)."
  type        = string
  default     = "dev"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.environment))
    error_message = "environment must be a non-empty string of lowercase letters, numbers, and hyphens."
  }
}

variable "remediation_mode" {
  description = "Controls whether the orchestrator acts on findings. detect: log only, never mutate or invoke SSM. contain: invokes the matching SSM Automation document for real. auto: reserved for a later phase; still logs \"not implemented\" and performs no mutation."
  type        = string
  default     = "detect"

  validation {
    condition     = contains(["detect", "contain", "auto"], var.remediation_mode)
    error_message = "remediation_mode must be one of: detect, contain, auto."
  }
}

variable "automation_documents" {
  description = "Map of Security Hub control ID (e.g. \"S3.8\") to the SSM Automation document name that remediates it. Used at runtime, when remediation_mode is contain, to look up which document to invoke for a given finding. Required (non-empty) whenever remediation_mode is not detect."
  type        = map(string)
  default     = {}

  validation {
    condition     = var.remediation_mode == "detect" || length(var.automation_documents) > 0
    error_message = "automation_documents must be non-empty when remediation_mode is contain or auto."
  }
}

variable "automation_document_arns" {
  description = "ARNs of the SSM Automation documents named in automation_documents. Used only to scope the ssm:StartAutomationExecution IAM permission; not read at runtime. Kept as a separate input rather than derived from automation_documents' values, since the real ARN is a module output, not something to reconstruct from a name."
  type        = list(string)
  default     = []
}

variable "log_level" {
  description = "Python logging level for the orchestrator Lambda."
  type        = string
  default     = "INFO"

  validation {
    condition     = contains(["DEBUG", "INFO", "WARNING", "ERROR"], var.log_level)
    error_message = "log_level must be one of: DEBUG, INFO, WARNING, ERROR."
  }
}

variable "lambda_log_retention_days" {
  description = "CloudWatch Logs retention period for the orchestrator's log group, in days. Must be a value accepted by the aws_cloudwatch_log_group retention_in_days argument."
  type        = number
  default     = 30

  validation {
    condition = contains(
      [1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653, 0],
      var.lambda_log_retention_days
    )
    error_message = "lambda_log_retention_days must be a value accepted by CloudWatch Logs (e.g. 1, 7, 14, 30, 90, 365, or 0 for never expire)."
  }
}

variable "lambda_timeout_seconds" {
  description = "Lambda function timeout in seconds. Still stays low: the orchestrator only logs, calls BatchUpdateFindings, and (contain mode) starts an SSM Automation execution without waiting for it to finish."
  type        = number
  default     = 30

  validation {
    condition     = var.lambda_timeout_seconds > 0 && var.lambda_timeout_seconds <= 900
    error_message = "lambda_timeout_seconds must be between 1 and 900."
  }
}

variable "lambda_memory_size_mb" {
  description = "Lambda function memory allocation in MB."
  type        = number
  default     = 128

  validation {
    condition     = var.lambda_memory_size_mb >= 128 && var.lambda_memory_size_mb <= 10240
    error_message = "lambda_memory_size_mb must be between 128 and 10240."
  }
}
