# A management-account root covering one member account.
#
# Apply ./bootstrap first. It creates the read role in the member account and
# the CI plan role in the management account.
#
# Pull request plans of this root run as the CI plan role. The plan reads the
# live mode through the read role and refreshes the SCP. Nothing in the plan
# can reach the member's administrator role.
#
# Applies run outside CI, as an operator. The setter assumes the member's
# administrator role only then.

provider "aws" {
  region = var.region
}

data "aws_partition" "current" {}

locals {
  partition             = data.aws_partition.current.partition
  member_admin_role_arn = "arn:${local.partition}:iam::${var.member_account_id}:role/${var.member_admin_role_name}"
  read_role_arn         = "arn:${local.partition}:iam::${var.member_account_id}:role/${var.read_role_name}"
}

module "zero_retention" {
  source = "../.."

  regions         = var.bedrock_regions
  mode            = "none"
  assume_role_arn = local.member_admin_role_arn
  read_role_arn   = local.read_role_arn
}

# Keeps the member account at none between applies. The administrator role is
# exempt so the setter above can still correct drift.
module "scp" {
  source = "../../modules/scp"

  mode              = "none"
  exempt_role_names = [var.member_admin_role_name]
  target_ids        = [var.member_account_id]
}
