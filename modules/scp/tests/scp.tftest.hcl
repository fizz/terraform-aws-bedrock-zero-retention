mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }
}

run "renders_default" {
  command = plan

  assert {
    condition     = aws_organizations_policy.this.type == "SERVICE_CONTROL_POLICY"
    error_message = "Got ${aws_organizations_policy.this.type}"
  }
  assert {
    condition     = length(jsondecode(output.policy_json).Statement) == 2
    error_message = "One statement per endpoint. Got ${output.policy_json}"
  }
  assert {
    condition     = jsonencode(jsondecode(output.policy_json).Statement[0].Action) == jsonencode(["bedrock:PutAccountDataRetention"])
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition     = jsonencode(jsondecode(output.policy_json).Statement[1].Action) == jsonencode(["bedrock-mantle:PutAccountDataRetention"])
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition     = alltrue([for statement in jsondecode(output.policy_json).Statement : statement.Effect == "Deny" && statement.Resource == "*"])
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition = jsonencode(jsondecode(output.policy_json).Statement[0].Condition) == jsonencode({
      StringNotEquals = { "bedrock:DataRetentionMode" = "none" }
      Null            = { "bedrock:DataRetentionMode" = "false" }
    })
    error_message = "With no exemptions the only conditions are the mode and its Null check. Got ${output.policy_json}"
  }
  assert {
    condition = jsonencode(jsondecode(output.policy_json).Statement[1].Condition) == jsonencode({
      StringNotEquals = { "bedrock-mantle:DataRetentionMode" = "none" }
      Null            = { "bedrock-mantle:DataRetentionMode" = "false" }
    })
    error_message = "The mantle statement uses the mantle condition key. Got ${output.policy_json}"
  }
  assert {
    condition     = length(aws_organizations_policy_attachment.this) == 0
    error_message = "No targets, no attachments."
  }
  assert {
    condition     = output.policy_json == aws_organizations_policy.this.content
    error_message = "The output is the policy content."
  }
}

# With the project actions and no exemptions, the statements are the ones AWS
# publishes under "Control access to ZDR" in
# https://docs.aws.amazon.com/bedrock/latest/userguide/openai-zdr.html
# The Sids differ, because the target mode is a variable here.
run "matches_aws_published_scp" {
  command = plan
  variables {
    include_project_actions = true
  }

  assert {
    condition = jsonencode([for statement in jsondecode(output.policy_json).Statement : { for key, value in statement : key => value if key != "Sid" }]) == jsonencode([
      {
        Effect   = "Deny"
        Action   = ["bedrock:PutAccountDataRetention", "bedrock:CreateProject", "bedrock:UpdateProject"]
        Resource = "*"
        Condition = {
          StringNotEquals = { "bedrock:DataRetentionMode" = "none" }
          Null            = { "bedrock:DataRetentionMode" = "false" }
        }
      },
      {
        Effect   = "Deny"
        Action   = ["bedrock-mantle:PutAccountDataRetention", "bedrock-mantle:CreateProject", "bedrock-mantle:UpdateProject"]
        Resource = "*"
        Condition = {
          StringNotEquals = { "bedrock-mantle:DataRetentionMode" = "none" }
          Null            = { "bedrock-mantle:DataRetentionMode" = "false" }
        }
      },
    ])
    error_message = "Got ${output.policy_json}"
  }
}

run "exemptions" {
  command = plan
  variables {
    exempt_account_ids    = ["111111111111"]
    exempt_principal_arns = ["arn:aws:iam::222222222222:role/break-glass"]
    exempt_role_names     = ["RetentionAdmin"]
    target_ids            = ["ou-abcd-11111111", "333333333333"]
  }

  assert {
    condition = alltrue([for statement in jsondecode(output.policy_json).Statement : jsonencode(statement.Condition.ArnNotLike["aws:PrincipalArn"]) == jsonencode([
      "arn:aws:iam::222222222222:role/break-glass",
      "arn:aws:iam::*:role/RetentionAdmin",
    ])])
    error_message = "Both statements carry the principal exemptions. Got ${output.policy_json}"
  }
  assert {
    condition = jsonencode(jsondecode(output.policy_json).Statement[0].Condition.StringNotEquals) == jsonencode({
      "aws:PrincipalAccount"      = ["111111111111"]
      "bedrock:DataRetentionMode" = "none"
    })
    error_message = "The account exemption and the mode share one StringNotEquals block. Got ${output.policy_json}"
  }
  assert {
    condition = jsonencode(jsondecode(output.policy_json).Statement[1].Condition.StringNotEquals) == jsonencode({
      "aws:PrincipalAccount"             = ["111111111111"]
      "bedrock-mantle:DataRetentionMode" = "none"
    })
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition     = length(aws_organizations_policy_attachment.this) == 2
    error_message = "One attachment per target."
  }
}

run "project_actions_other_mode" {
  command = plan
  variables {
    include_project_actions = true
    mode                    = "aws_review"
    exempt_account_ids      = ["111111111111"]
    exempt_role_names       = ["RetentionAdmin"]
  }

  assert {
    condition     = length(jsondecode(output.policy_json).Statement) == 2
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition     = jsonencode(jsondecode(output.policy_json).Statement[1].Action) == jsonencode(["bedrock-mantle:PutAccountDataRetention", "bedrock-mantle:CreateProject", "bedrock-mantle:UpdateProject"])
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition     = jsondecode(output.policy_json).Statement[0].Condition.StringNotEquals["bedrock:DataRetentionMode"] == "aws_review"
    error_message = "Only the target mode is allowed, inherit included. Got ${output.policy_json}"
  }
  assert {
    condition     = jsondecode(output.policy_json).Statement[1].Condition.StringNotEquals["bedrock-mantle:DataRetentionMode"] == "aws_review"
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition     = length(output.policy_json) <= 5120
    error_message = "SCPs are limited to 5120 characters."
  }
}

run "rejects_unknown_mode" {
  command = plan
  variables {
    mode = "off"
  }
  expect_failures = [var.mode]
}
