output "read_role_arn" {
  description = "Read role in the member account. Pass it to the parent root as read_role_arn."
  value       = module.read_role.role_arn
}

output "ci_plan_role_arn" {
  description = "Role pull request plans of the parent root run as."
  value       = aws_iam_role.ci_plan.arn
}
