variable "region" {
  description = "Region for the AWS provider. Organizations is global, so this only picks the endpoint."
  type        = string
  default     = "us-east-1"
}

variable "bedrock_regions" {
  description = "Regions in which the member account uses Bedrock."
  type        = list(string)
  default     = ["us-east-1", "us-west-2"]
}

variable "member_account_id" {
  description = "Member account to cover."
  type        = string
}

variable "member_admin_role_name" {
  description = "Administrator role in the member account. The setter assumes it at apply time only."
  type        = string
  default     = "OrganizationAccountAccessRole"
}

variable "read_role_name" {
  description = "Read role that ./bootstrap created in the member account."
  type        = string
  default     = "BedrockRetentionRead"
}
