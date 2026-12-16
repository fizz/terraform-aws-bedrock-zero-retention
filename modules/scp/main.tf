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

  # One statement per endpoint, as in the SCP AWS publishes under "Control
  # access to ZDR" in
  # https://docs.aws.amazon.com/bedrock/latest/userguide/openai-zdr.html
  # Each endpoint has its own service prefix and its own DataRetentionMode
  # condition key. The Null check limits the deny to requests that set a mode,
  # so project renames still work. A CreateProject request always sets a mode,
  # inherit when none is given, so with the project actions included a project
  # must be created with the target mode.
  # StringNotEquals and aws:PrincipalAccount share an operator, so they are
  # merged into one block.
  # Service prefix of each endpoint: bedrock-runtime is authorized under
  # bedrock, bedrock-mantle under bedrock-mantle.
  services = [
    { prefix = "bedrock", sid = "DenyBedrockRuntimeDataRetentionChange" },
    { prefix = "bedrock-mantle", sid = "DenyBedrockMantleDataRetentionChange" },
  ]

  statements = [
    for service in local.services : {
      Sid    = service.sid
      Effect = "Deny"
      Action = concat(
        ["${service.prefix}:PutAccountDataRetention"],
        var.include_project_actions ? ["${service.prefix}:CreateProject", "${service.prefix}:UpdateProject"] : [],
      )
      Resource = "*"
      Condition = merge(
        local.exempt_conditions,
        {
          StringNotEquals = merge(
            lookup(local.exempt_conditions, "StringNotEquals", {}),
            { "${service.prefix}:DataRetentionMode" = var.mode },
          )
          Null = { "${service.prefix}:DataRetentionMode" = "false" }
        },
      )
    }
  ]

  policy = {
    Version   = "2012-10-17"
    Statement = local.statements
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
