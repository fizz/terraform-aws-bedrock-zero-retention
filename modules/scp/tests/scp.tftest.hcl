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
    condition     = length(jsondecode(output.policy_json).Statement) == 1
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition     = jsonencode(jsondecode(output.policy_json).Statement[0].Action) == jsonencode(["bedrock:PutAccountDataRetention"])
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition     = jsondecode(output.policy_json).Statement[0].Effect == "Deny"
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition     = jsonencode(jsondecode(output.policy_json).Statement[0].Condition) == jsonencode({ StringNotEquals = { "bedrock:DataRetentionMode" = "none" } })
    error_message = "With no exemptions the only condition is the mode. Got ${output.policy_json}"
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

run "exemptions" {
  command = plan
  variables {
    exempt_account_ids    = ["111111111111"]
    exempt_principal_arns = ["arn:aws:iam::222222222222:role/break-glass"]
    exempt_role_names     = ["RetentionAdmin"]
    target_ids            = ["ou-abcd-11111111", "333333333333"]
  }

  assert {
    condition = jsonencode(jsondecode(output.policy_json).Statement[0].Condition.ArnNotLike["aws:PrincipalArn"]) == jsonencode([
      "arn:aws:iam::222222222222:role/break-glass",
      "arn:aws:iam::*:role/RetentionAdmin",
    ])
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition = jsonencode(jsondecode(output.policy_json).Statement[0].Condition.StringNotEquals) == jsonencode({
      "aws:PrincipalAccount"      = ["111111111111"]
      "bedrock:DataRetentionMode" = "none"
    })
    error_message = "The account exemption and the mode share one StringNotEquals block. Got ${output.policy_json}"
  }
  assert {
    condition     = length(aws_organizations_policy_attachment.this) == 2
    error_message = "One attachment per target."
  }
}

run "project_actions" {
  command = plan
  variables {
    include_project_actions = true
    mode                    = "aws_review"
  }

  assert {
    condition     = length(jsondecode(output.policy_json).Statement) == 2
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition     = jsonencode(jsondecode(output.policy_json).Statement[1].Action) == jsonencode(["bedrock:CreateProject", "bedrock:UpdateProject"])
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition = jsonencode(jsondecode(output.policy_json).Statement[1].Condition) == jsonencode({
      Null            = { "bedrock:DataRetentionMode" = "false" }
      StringNotEquals = { "bedrock:DataRetentionMode" = ["aws_review", "inherit"] }
    })
    error_message = "Got ${output.policy_json}"
  }
  assert {
    condition     = jsondecode(output.policy_json).Statement[0].Condition.StringNotEquals["bedrock:DataRetentionMode"] == "aws_review"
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
