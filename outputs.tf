output "live_modes" {
  description = "Map of Region to the data retention mode read at plan time."
  value       = local.live_modes
}

output "drifted_regions" {
  description = "Regions whose mode, as read at plan time, differed from the target mode. The apply corrects them."
  value       = local.drifted_regions
}

output "read_role_arn" {
  description = "Role the plan-time read assumes, after the fallback to assume_role_arn. Null means the caller's own credentials."
  value       = local.read_role_arn
}
