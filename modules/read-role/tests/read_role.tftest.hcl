mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }
}

variables {
  trusted_principal_arns = [
    "arn:aws:iam::111111111111:role/ci-plan",
    "arn:aws:iam::222222222222:role/aws-reserved/sso.amazonaws.com/*AdministratorAccess*",
    "arn:aws:iam::111111111111:role/operator",
  ]
}

run "read_policy_has_only_read_actions" {
  command = plan

  assert {
    condition     = length(jsondecode(aws_iam_role_policy.read.policy).Statement) == 1
    error_message = "One statement."
  }
  assert {
    condition = jsonencode(jsondecode(aws_iam_role_policy.read.policy).Statement[0].Action) == jsonencode([
      "bedrock:GetAccountDataRetention",
      "bedrock-mantle:GetAccountDataRetention",
      "bedrock:GetTrustedAccessProgram",
    ])
    error_message = "Got ${aws_iam_role_policy.read.policy}"
  }
  assert {
    condition     = jsondecode(aws_iam_role_policy.read.policy).Statement[0].Resource == "*" && jsondecode(aws_iam_role_policy.read.policy).Statement[0].Effect == "Allow"
    error_message = "Got ${aws_iam_role_policy.read.policy}"
  }
  assert {
    condition     = aws_iam_role.this.name == "BedrockRetentionRead"
    error_message = "Default name."
  }
}

run "trust_lists_principals_by_condition" {
  command = plan

  assert {
    condition = jsonencode(jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition.ArnLike["aws:PrincipalArn"]) == jsonencode([
      "arn:aws:iam::111111111111:role/ci-plan",
      "arn:aws:iam::222222222222:role/aws-reserved/sso.amazonaws.com/*AdministratorAccess*",
      "arn:aws:iam::111111111111:role/operator",
    ])
    error_message = "Got ${aws_iam_role.this.assume_role_policy}"
  }
  assert {
    condition = jsonencode(jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Principal.AWS) == jsonencode([
      "arn:aws:iam::111111111111:root",
      "arn:aws:iam::222222222222:root",
    ])
    error_message = "The Principal is each distinct account root. Got ${aws_iam_role.this.assume_role_policy}"
  }
  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Action == "sts:AssumeRole"
    error_message = "Got ${aws_iam_role.this.assume_role_policy}"
  }
}

run "custom_name" {
  command = plan
  variables {
    role_name = "RetentionReader"
  }

  assert {
    condition     = aws_iam_role.this.name == "RetentionReader"
    error_message = "Got ${aws_iam_role.this.name}"
  }
}

run "rejects_empty_principals" {
  command = plan
  variables {
    trusted_principal_arns = []
  }
  expect_failures = [var.trusted_principal_arns]
}

run "rejects_cross_partition_principal" {
  command = plan
  variables {
    trusted_principal_arns = ["arn:aws-us-gov:iam::111111111111:role/ci-plan"]
  }
  expect_failures = [aws_iam_role.this]
}
