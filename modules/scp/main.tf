data "aws_partition" "current" {}

locals {
  exempt_role_patterns = [
    for name in var.exempt_role_names : "arn:${data.aws_partition.current.partition}:iam::*:role/${name}"
  ]
  exempt_principal_arns = concat(var.exempt_principal_arns, local.exempt_role_patterns)

  # Conditions in one statement are ANDed: the deny applies only when the
  # principal is not exempt, the account is not exempt, and the mode differs.
  exempt_conditions = merge(
    length(local.exempt_principal_arns) > 0 ? {
      ArnNotLike = { "aws:PrincipalArn" = local.exempt_principal_arns }
    } : {},
    length(var.exempt_account_ids) > 0 ? {
      StringNotEquals = { "aws:PrincipalAccount" = var.exempt_account_ids }
    } : {},
  )

  # bedrock:DataRetentionMode is the condition key the service authorization
  # reference lists for bedrock:PutAccountDataRetention. StringNotEquals and
  # aws:PrincipalAccount share an operator, so they are merged into one block.
  account_statement = {
    Sid      = "DenyAccountDataRetentionChange"
    Effect   = "Deny"
    Action   = ["bedrock:PutAccountDataRetention"]
    Resource = "*"
    Condition = merge(
      local.exempt_conditions,
      {
        StringNotEquals = merge(
          lookup(local.exempt_conditions, "StringNotEquals", {}),
          { "bedrock:DataRetentionMode" = var.mode },
        )
      },
    )
  }

  # Projects can carry their own data retention mode. A project left at
  # inherit follows the account. The Null check skips requests that do not
  # name a mode, so plain project creation still works.
  project_statement = {
    Sid      = "DenyProjectDataRetentionChange"
    Effect   = "Deny"
    Action   = ["bedrock:CreateProject", "bedrock:UpdateProject"]
    Resource = "*"
    Condition = merge(
      local.exempt_conditions,
      {
        Null = { "bedrock:DataRetentionMode" = "false" }
        StringNotEquals = merge(
          lookup(local.exempt_conditions, "StringNotEquals", {}),
          { "bedrock:DataRetentionMode" = distinct([var.mode, "inherit"]) },
        )
      },
    )
  }

  policy = {
    Version   = "2012-10-17"
    Statement = concat([local.account_statement], var.include_project_actions ? [local.project_statement] : [])
  }
  policy_json = jsonencode(local.policy)
}

resource "aws_organizations_policy" "this" {
  name        = var.name
  description = var.description
  type        = "SERVICE_CONTROL_POLICY"
  content     = local.policy_json
  tags        = var.tags
}

resource "aws_organizations_policy_attachment" "this" {
  for_each = toset(var.target_ids)

  policy_id = aws_organizations_policy.this.id
  target_id = each.value
}
