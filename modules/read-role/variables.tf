variable "role_name" {
  description = "Name of the read role."
  type        = string
  default     = "BedrockRetentionRead"
}

variable "role_path" {
  description = "IAM path of the read role."
  type        = string
  default     = "/"
}

variable "trusted_principal_arns" {
  description = "IAM principal ARNs allowed to assume the read role, for example a CI plan role. Wildcards are allowed, since they are matched with ArnLike on aws:PrincipalArn."
  type        = list(string)

  validation {
    condition     = length(var.trusted_principal_arns) > 0
    error_message = "Give at least one trusted principal ARN."
  }
  validation {
    condition     = alltrue([for arn in var.trusted_principal_arns : can(regex("^arn:aws(-us-gov)?:(iam|sts)::[0-9]{12}:.+$", arn))])
    error_message = "Each trusted principal must be an IAM or STS ARN with a 12-digit account ID, in the aws or aws-us-gov partition."
  }
}

variable "max_session_duration" {
  description = "Maximum session duration of the read role, in seconds."
  type        = number
  default     = 3600
}

variable "permissions_boundary_arn" {
  description = "Optional permissions boundary for the read role."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags for the read role."
  type        = map(string)
  default     = {}
}
