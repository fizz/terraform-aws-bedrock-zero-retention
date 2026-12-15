locals {
  # The plan-time read uses the read role when one is given, else the apply role.
  read_role_arn = var.read_role_arn != null ? var.read_role_arn : var.assume_role_arn

  script = "${path.module}/scripts/bedrock-retention.sh"

  live_modes      = data.external.live.result
  drifted_regions = sort([for region in var.regions : region if lookup(local.live_modes, region, "") != var.mode])
}

# Reads the live mode in every Region at plan time, so drift shows in the plan.
data "external" "live" {
  program = [local.script, "read"]

  query = {
    regions      = join(",", var.regions)
    role_arn     = local.read_role_arn == null ? "" : local.read_role_arn
    profile      = var.profile == null ? "" : var.profile
    session_name = var.session_name
  }
}

# One setter per Region.
#
# When a Region is in sync, the trigger is the target mode, a known value.
# When it has drifted, the trigger is the target mode with an empty substring
# of timestamp() appended. timestamp() is unknown during plan, so the plan
# shows a replacement, and it is known at apply, so the stored trigger becomes
# the plain target mode. The plan after a correction is therefore clean, and
# the setter does not run a second time.
resource "terraform_data" "mode" {
  for_each = toset(var.regions)

  triggers_replace = contains(local.drifted_regions, each.key) ? "${var.mode}${substr(timestamp(), 0, 0)}" : var.mode

  provisioner "local-exec" {
    command = "${local.script} set"

    environment = {
      BEDROCK_RETENTION_REGION       = each.key
      BEDROCK_RETENTION_MODE         = var.mode
      BEDROCK_RETENTION_ROLE_ARN     = var.assume_role_arn == null ? "" : var.assume_role_arn
      BEDROCK_RETENTION_PROFILE      = var.profile == null ? "" : var.profile
      BEDROCK_RETENTION_SESSION_NAME = var.session_name
    }
  }
}
