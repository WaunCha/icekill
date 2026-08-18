variable "region" {
  description = "AWS region to deploy this spoke's remediation resources into. No default: forces an explicit choice. Should match the hub's region, since Security Hub finding aggregation and SSM documents are region-scoped."
  type        = string

  validation {
    condition     = can(regex("^[a-z]{2}-[a-z]+-[0-9]$", var.region))
    error_message = "region must look like a valid AWS region, e.g. us-east-1."
  }
}

variable "environment" {
  description = "Deployment environment name, used in resource naming and tags. Must match the value used for the hub stack: the hub's orchestrator derives this spoke's expected role ARN from that same value at runtime."
  type        = string
  default     = "dev"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.environment))
    error_message = "environment must be a non-empty string of lowercase letters, numbers, and hyphens."
  }
}

variable "hub_orchestrator_role_arn" {
  description = "ARN of the hub account's orchestrator IAM role (the orchestrator_role_arn output of examples/multi-account/hub, applied in the hub account). The only principal trusted to assume this account's spoke role."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-zA-Z-]*:iam::[0-9]{12}:role/", var.hub_orchestrator_role_arn))
    error_message = "hub_orchestrator_role_arn must be an IAM role ARN (arn:aws:iam::<account-id>:role/...)."
  }
}
