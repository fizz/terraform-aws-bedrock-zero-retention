output "live_modes" {
  description = "Member account data retention mode per Region, as read at plan time."
  value       = module.zero_retention.live_modes
}

output "drifted_regions" {
  description = "Member account Regions that were not at the target mode at plan time."
  value       = module.zero_retention.drifted_regions
}

output "scp_id" {
  description = "ID of the SCP that locks the mode."
  value       = module.scp.policy_id
}
