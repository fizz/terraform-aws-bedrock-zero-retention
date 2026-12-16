mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws-us-gov"
    }
  }
}

run "govcloud_role_pattern" {
  command = plan
  variables {
    exempt_role_names = ["RetentionAdmin"]
  }

  assert {
    condition     = alltrue([for statement in jsondecode(output.policy_json).Statement : jsonencode(statement.Condition.ArnNotLike["aws:PrincipalArn"]) == jsonencode(["arn:aws-us-gov:iam::*:role/RetentionAdmin"])])
    error_message = "Got ${output.policy_json}"
  }
}
