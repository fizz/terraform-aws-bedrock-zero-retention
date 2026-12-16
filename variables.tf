variable "regions" {
  description = "Regions in which to set the Bedrock account data retention mode. All Regions must be in one partition."
  type        = list(string)

  validation {
    condition     = length(var.regions) > 0
    error_message = "Give at least one Region."
  }
  validation {
    condition     = alltrue([for region in var.regions : can(regex("^[a-z]{2}(-gov)?-[a-z]+-[0-9]$", region))])
    error_message = "Each Region must look like us-east-1 or us-gov-west-1."
  }
  validation {
    condition     = length(distinct([for region in var.regions : startswith(region, "us-gov-")])) == 1
    error_message = "Do not mix commercial and GovCloud Regions. Use one module instance per partition."
  }
}

variable "read_regions" {
  description = "Regions the plan-time read checks. Each must also be in regions. Null reads every Region in regions. Give a subset where a service control policy denies the read role the other Regions, for example a Control Tower Region deny. The apply still sets every Region in regions. A Region that is not read is never reported as drifted, so its setter runs only when it is created."
  type        = list(string)
  default     = null

  validation {
    condition     = var.read_regions == null || length(coalesce(var.read_regions, [])) > 0
    error_message = "read_regions must be null or name at least one Region."
  }
}

variable "mode" {
  description = "Target data retention mode. One of default, none, aws_review, provider_data_share, inherit. none is zero data retention."
  type        = string
  default     = "none"

  validation {
    condition     = contains(["default", "none", "aws_review", "provider_data_share", "inherit"], var.mode)
    error_message = "mode must be one of default, none, aws_review, provider_data_share, inherit."
  }
}

variable "endpoints" {
  description = "Bedrock endpoints whose account data retention setting to manage. Each endpoint keeps its own setting per Region. One or both of bedrock-runtime, bedrock-mantle."
  type        = list(string)
  default     = ["bedrock-runtime", "bedrock-mantle"]

  validation {
    condition     = length(var.endpoints) > 0
    error_message = "Give at least one endpoint."
  }
  validation {
    condition     = alltrue([for endpoint in var.endpoints : contains(["bedrock-runtime", "bedrock-mantle"], endpoint)])
    error_message = "Each endpoint must be bedrock-runtime or bedrock-mantle."
  }
  validation {
    condition     = length(distinct(var.endpoints)) == length(var.endpoints)
    error_message = "List each endpoint once."
  }
}

variable "check_openai_zdr" {
  description = "Read the account's openai-zdr trusted access program status at plan time, and warn when mode is none and the status is not enabled. Set false to skip the read."
  type        = bool
  default     = true
}

variable "assume_role_arn" {
  description = "Role the apply assumes to set the mode, for example an administrator role in a member account. Null uses the caller's own credentials."
  type        = string
  default     = null

  validation {
    condition     = var.assume_role_arn == null || can(regex("^arn:aws(-us-gov)?:iam::[0-9]{12}:role/.+$", var.assume_role_arn))
    error_message = "assume_role_arn must be an IAM role ARN in the aws or aws-us-gov partition."
  }
}

variable "read_role_arn" {
  description = "Role the plan-time read assumes to get the live mode. Null falls back to assume_role_arn. See modules/read-role."
  type        = string
  default     = null

  validation {
    condition     = var.read_role_arn == null || can(regex("^arn:aws(-us-gov)?:iam::[0-9]{12}:role/.+$", var.read_role_arn))
    error_message = "read_role_arn must be an IAM role ARN in the aws or aws-us-gov partition."
  }
}

variable "profile" {
  description = "AWS CLI profile the scripts start from. Null uses the environment's default credential chain."
  type        = string
  default     = null
}

variable "session_name" {
  description = "Role session name used when the scripts assume a role. Shows in CloudTrail."
  type        = string
  default     = "bedrock-zero-retention"

  validation {
    condition     = can(regex("^[A-Za-z0-9+=,.@_-]{2,64}$", var.session_name))
    error_message = "session_name must be 2 to 64 characters from A-Z a-z 0-9 and +=,.@_-"
  }
}
