# Bootstrap for examples/organization. An operator applies this by hand, from
# the management account, with credentials that can assume the member
# account's administrator role. CI never plans this root, because doing so
# would put the member administrator role inside a pull request plan.
#
# - module.read_role: a read-only role in the member account.
# - aws_iam_role.ci_plan: the role pull request plans of the parent root run
#   as. It may assume the read role and nothing else in the member account.

provider "aws" {
  region = var.region
}

provider "aws" {
  alias  = "member"
  region = var.region

  assume_role {
    role_arn = "arn:${data.aws_partition.current.partition}:iam::${var.member_account_id}:role/${var.member_admin_role_name}"
  }
}

data "aws_partition" "current" {}

locals {
  read_role_arn = "arn:${data.aws_partition.current.partition}:iam::${var.member_account_id}:role/${var.read_role_name}"
}

resource "aws_iam_role" "ci_plan" {
  name = var.ci_plan_role_name

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "sts:AssumeRoleWithWebIdentity"
        Principal = { Federated = var.github_oidc_provider_arn }
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            "token.actions.githubusercontent.com:sub" = "repo:${var.github_repository}:pull_request"
          }
        }
      },
    ]
  })
}

# The plan role may assume the member's read role, and read the one SCP the
# parent root manages. It has no path to the member's administrator role.
# Add your state backend permissions here as well.
resource "aws_iam_role_policy" "ci_plan" {
  name = "bedrock-retention-plan"
  role = aws_iam_role.ci_plan.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "AssumeReadRole"
        Effect   = "Allow"
        Action   = "sts:AssumeRole"
        Resource = local.read_role_arn
      },
      {
        Sid    = "RefreshScp"
        Effect = "Allow"
        Action = [
          "organizations:DescribePolicy",
          "organizations:ListTargetsForPolicy",
          "organizations:ListTagsForResource",
        ]
        Resource = "*"
      },
    ]
  })
}

module "read_role" {
  source = "../../../modules/read-role"
  providers = {
    aws = aws.member
  }

  role_name = var.read_role_name
  trusted_principal_arns = concat(
    [aws_iam_role.ci_plan.arn],
    var.operator_principal_arns,
  )
}
