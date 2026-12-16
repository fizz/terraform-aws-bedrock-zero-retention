output "live_modes" {
  description = "Map of \"<region>/<endpoint>\" (for example us-east-1/bedrock-mantle) to the data retention mode read at plan time."
  value       = local.live_modes
}

output "drifted_regions" {
  description = "Regions in which at least one managed endpoint's mode, as read at plan time, differed from the target mode. The apply corrects them."
  value       = local.drifted_regions
}

output "drifted_endpoints" {
  description = "Keys of the form \"<region>/<endpoint>\" whose mode, as read at plan time, differed from the target mode. The apply corrects them."
  value       = local.drifted_endpoints
}

output "openai_zdr_status" {
  description = "Status of the openai-zdr trusted access program read at plan time: eligible, requestable, enabled, disabled, or unavailable when the read failed (for example in GovCloud). Null when check_openai_zdr is false."
  value       = local.openai_zdr_status
}

output "read_role_arn" {
  description = "Role the plan-time read assumes, after the fallback to assume_role_arn. Null means the caller's own credentials."
  value       = local.read_role_arn
}
