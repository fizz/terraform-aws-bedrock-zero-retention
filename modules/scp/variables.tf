variable "name" {
  description = "Name of the service control policy."
  type        = string
  default     = "bedrock-data-retention-lock"
}

variable "description" {
  description = "Description of the service control policy."
  type        = string
  default     = "Denies setting a Bedrock data retention mode other than the target mode, on bedrock-runtime and bedrock-mantle."
}

variable "mode" {
  description = "The only data retention mode principals may set. One of default, none, aws_review, provider_data_share, inherit."
  type        = string
  default     = "none"

  validation {
    condition     = contains(["default", "none", "aws_review", "provider_data_share", "inherit"], var.mode)
    error_message = "mode must be one of default, none, aws_review, provider_data_share, inherit."
  }
}

variable "exempt_account_ids" {
  description = "Account IDs whose principals may set any mode. SCPs never apply to the management account, so it does not need to be listed."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for account in var.exempt_account_ids : can(regex("^[0-9]{12}$", account))])
    error_message = "Each exempt account ID must be 12 digits."
  }
}

variable "exempt_principal_arns" {
  description = "Principal ARN patterns that may set any mode, matched with ArnNotLike on aws:PrincipalArn. Wildcards are allowed."
  type        = list(string)
  default     = []
}

variable "exempt_role_names" {
  description = "Role names, or name patterns, that may set any mode in every account. Expanded to arn:<partition>:iam::*:role/<name>."
  type        = list(string)
  default     = []
}

variable "include_project_actions" {
  description = "Also deny CreateProject and UpdateProject, on both bedrock and bedrock-mantle, when they set a data retention mode other than the target mode. A CreateProject request always sets a mode (inherit when none is given), so projects must then be created with the target mode."
  type        = bool
  default     = false
}

variable "target_ids" {
  description = "Organization roots, OUs or account IDs to attach the policy to. Empty creates the policy without attaching it."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags for the policy."
  type        = map(string)
  default     = {}
}
