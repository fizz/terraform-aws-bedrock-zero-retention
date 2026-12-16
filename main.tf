locals {
  # The plan-time read uses the read role when one is given, else the apply role.
  read_role_arn = var.read_role_arn != null ? var.read_role_arn : var.assume_role_arn

  script = "${path.module}/scripts/bedrock-retention.sh"

  # One entry per Region and endpoint, keyed "<region>/<endpoint>",
  # for example "us-east-1/bedrock-mantle".
  targets = {
    for pair in setproduct(var.regions, var.endpoints) : "${pair[0]}/${pair[1]}" => {
      region   = pair[0]
      endpoint = pair[1]
    }
  }

  # Regions the plan-time read checks. A target in a Region outside this list
  # has no live mode and counts as in sync.
  read_regions = var.read_regions != null ? var.read_regions : var.regions

  live_modes        = jsondecode(data.external.live.result.modes)
  drifted_endpoints = sort([for key, target in local.targets : key if contains(local.read_regions, target.region) && lookup(local.live_modes, key, "") != var.mode])
  drifted_regions   = sort(distinct([for key in local.drifted_endpoints : local.targets[key].region]))

  openai_zdr_status = var.check_openai_zdr ? data.external.live.result.openai_zdr_status : null
  openai_zdr_error  = var.check_openai_zdr ? data.external.live.result.openai_zdr_error : ""
}

# Reads the live mode for every Region in read_regions and every endpoint at plan time, so drift
# shows in the plan. Also reads the openai-zdr enrollment status once.
data "external" "live" {
  program = [local.script, "read"]

  query = {
    regions          = join(",", local.read_regions)
    endpoints        = join(",", var.endpoints)
    check_openai_zdr = tostring(var.check_openai_zdr)
    role_arn         = local.read_role_arn == null ? "" : local.read_role_arn
    profile          = var.profile == null ? "" : var.profile
    session_name     = var.session_name
  }

  lifecycle {
    precondition {
      condition     = alltrue([for region in local.read_regions : contains(var.regions, region)])
      error_message = "Each Region in read_regions must also be in regions."
    }
  }
}

# One setter per Region and endpoint.
#
# When a target is in sync, the trigger is the target mode, a known value.
# When it has drifted, the trigger is the target mode with an empty substring
# of timestamp() appended. timestamp() is unknown during plan, so the plan
# shows a replacement, and it is known at apply, so the stored trigger becomes
# the plain target mode. The plan after a correction is therefore clean, and
# the setter does not run a second time.
resource "terraform_data" "mode" {
  for_each = local.targets

  triggers_replace = contains(local.drifted_endpoints, each.key) ? "${var.mode}${substr(timestamp(), 0, 0)}" : var.mode

  provisioner "local-exec" {
    command = "${local.script} set"

    environment = {
      BEDROCK_RETENTION_REGION       = each.value.region
      BEDROCK_RETENTION_ENDPOINT     = each.value.endpoint
      BEDROCK_RETENTION_MODE         = var.mode
      BEDROCK_RETENTION_ROLE_ARN     = var.assume_role_arn == null ? "" : var.assume_role_arn
      BEDROCK_RETENTION_PROFILE      = var.profile == null ? "" : var.profile
      BEDROCK_RETENTION_SESSION_NAME = var.session_name
    }
  }
}

# Under mode none, an account that is not enrolled in openai-zdr cannot use
# OpenAI models: Bedrock blocks the requests. It also blocks any model that
# requires data retention, from any provider. Source:
# https://docs.aws.amazon.com/bedrock/latest/userguide/openai-zdr.html
check "openai_zdr_enrollment" {
  assert {
    condition     = var.mode != "none" || !var.check_openai_zdr || local.openai_zdr_status == "enabled"
    error_message = "The target mode is none, but the openai-zdr trusted access program status is ${coalesce(local.openai_zdr_status, "unknown")}${local.openai_zdr_error == "" ? "" : " (${local.openai_zdr_error})"}, not enabled. Under none, Bedrock blocks requests to OpenAI models, and to any model that requires data retention. Enroll in openai-zdr before you set none if you need those models. See https://docs.aws.amazon.com/bedrock/latest/userguide/openai-zdr.html"
  }
}
