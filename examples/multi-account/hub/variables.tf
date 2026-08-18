variable "region" {
  description = "AWS region to deploy the hub stack into. No default: forces an explicit choice."
  type        = string

  validation {
    condition     = can(regex("^[a-z]{2}-[a-z]+-[0-9]$", var.region))
    error_message = "region must look like a valid AWS region, e.g. us-east-1."
  }
}

variable "environment" {
  description = "Deployment environment name, used in resource naming and tags. Must match the value used for every spoke deployment: the orchestrator derives each spoke role's expected ARN from this same value at runtime."
  type        = string
  default     = "dev"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.environment))
    error_message = "environment must be a non-empty string of lowercase letters, numbers, and hyphens."
  }
}

variable "remediation_mode" {
  description = "Controls whether the orchestrator acts on findings. Must stay detect until every spoke you expect to remediate has its spoke-remediation-role deployed; see CLAUDE.md."
  type        = string
  default     = "detect"

  validation {
    condition     = contains(["detect", "contain", "auto"], var.remediation_mode)
    error_message = "remediation_mode must be one of: detect, contain, auto."
  }
}

variable "lambda_log_retention_days" {
  description = "CloudWatch Logs retention period for the orchestrator's log group, in days."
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
