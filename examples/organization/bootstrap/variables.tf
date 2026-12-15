variable "region" {
  description = "Region for the AWS providers. IAM is global, so this only picks the endpoint."
  type        = string
  default     = "us-east-1"
}

variable "member_account_id" {
  description = "Member account to cover."
  type        = string
}

variable "member_admin_role_name" {
  description = "Administrator role in the member account that the management account can assume."
  type        = string
  default     = "OrganizationAccountAccessRole"
}

variable "read_role_name" {
  description = "Name of the read role to create in the member account."
  type        = string
  default     = "BedrockRetentionRead"
}

variable "ci_plan_role_name" {
  description = "Name of the role pull request plans run as."
  type        = string
  default     = "ci-plan"
}

variable "github_oidc_provider_arn" {
  description = "ARN of the GitHub Actions OIDC identity provider in the management account."
  type        = string
}

variable "github_repository" {
  description = "Repository whose pull requests may assume the plan role, as owner/name."
  type        = string
}

variable "operator_principal_arns" {
  description = "Principals that run applies of the parent root by hand, for example an SSO administrator role pattern. They need the read role too, because the plan inside an apply reads through it."
  type        = list(string)
  default     = []
}
