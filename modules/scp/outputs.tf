output "policy_id" {
  description = "ID of the service control policy."
  value       = aws_organizations_policy.this.id
}

output "policy_json" {
  description = "The rendered policy document."
  value       = local.policy_json
}
