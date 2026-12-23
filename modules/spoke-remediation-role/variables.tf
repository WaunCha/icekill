variable "environment" {
  description = "Deployment environment name, used in resource naming and tags (e.g. dev, prod). Must match the value used for the hub account's orchestrator deployment: the orchestrator derives this role's expected name and ARN from that same value at runtime."
  type        = string
  default     = "dev"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.environment))
    error_message = "environment must be a non-empty string of lowercase letters, numbers, and hyphens."
  }
}

variable "hub_orchestrator_role_arn" {
  description = "ARN of the orchestrator Lambda's IAM role in the hub account (module.orchestrator.iam_role_arn there). The only principal trusted to assume this role. For a single-account deployment, this is the same account's own orchestrator role."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-zA-Z-]*:iam::[0-9]{12}:role/", var.hub_orchestrator_role_arn))
    error_message = "hub_orchestrator_role_arn must be an IAM role ARN (arn:aws:iam::<account-id>:role/...)."
  }
}

variable "automation_document_arns" {
  description = "ARNs of this account's local SSM Automation documents (module.remediation_s3_public_access.automation_document_arn, module.remediation_ec2_default_sg.automation_document_arn) that the hub orchestrator may invoke here via this role."
  type        = list(string)

  validation {
    condition     = length(var.automation_document_arns) > 0
    error_message = "automation_document_arns must be non-empty: a spoke role with nothing to invoke is a deployment mistake, not a valid minimal configuration."
  }
}

variable "automation_role_arns" {
  description = "ARNs of the IAM roles those documents run as (the automation_role_arn output of each remediation module). Starting a document requires iam:PassRole on its role."
  type        = list(string)

  validation {
    condition = length(var.automation_role_arns) > 0 && alltrue([
      for arn in var.automation_role_arns : can(regex("^arn:aws[a-zA-Z-]*:iam::[0-9]{12}:role/[^*]+$", arn))
    ])
    error_message = "automation_role_arns must be a non-empty list of specific IAM role ARNs, no wildcards."
  }
}
