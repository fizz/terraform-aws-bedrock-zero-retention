output "live_modes" {
  description = "Member account data retention mode per \"<region>/<endpoint>\", as read at plan time."
  value       = module.zero_retention.live_modes
}

output "drifted_regions" {
  description = "Member account Regions with at least one endpoint that was not at the target mode at plan time."
  value       = module.zero_retention.drifted_regions
}

output "drifted_endpoints" {
  description = "Member account \"<region>/<endpoint>\" keys that were not at the target mode at plan time."
  value       = module.zero_retention.drifted_endpoints
}

output "openai_zdr_status" {
  description = "Member account openai-zdr trusted access program status, as read at plan time."
  value       = module.zero_retention.openai_zdr_status
}

output "scp_id" {
  description = "ID of the SCP that locks the mode."
  value       = module.scp.policy_id
}
