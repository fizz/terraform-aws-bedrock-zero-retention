output "role_arn" {
  description = "ARN of the read role. Pass it to the root module as read_role_arn."
  value       = aws_iam_role.this.arn
}

output "role_name" {
  description = "Name of the read role."
  value       = aws_iam_role.this.name
}
