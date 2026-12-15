mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws-us-gov"
    }
  }
}

variables {
  trusted_principal_arns = ["arn:aws-us-gov:iam::111111111111:role/ci-plan"]
}

run "govcloud_root_principal" {
  command = plan

  assert {
    condition     = jsonencode(jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Principal.AWS) == jsonencode(["arn:aws-us-gov:iam::111111111111:root"])
    error_message = "Got ${aws_iam_role.this.assume_role_policy}"
  }
}
