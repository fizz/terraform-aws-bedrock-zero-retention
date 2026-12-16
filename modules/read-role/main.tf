data "aws_partition" "current" {}

locals {
  # Trust goes to each principal's account root, narrowed by aws:PrincipalArn.
  # Naming the role ARN itself as the Principal would turn into a unique ID
  # inside IAM, and the trust would break silently if that role were deleted
  # and recreated. The account root plus a PrincipalArn condition survives that.
  trusted_accounts     = distinct([for arn in var.trusted_principal_arns : split(":", arn)[4]])
  principal_partitions = distinct([for arn in var.trusted_principal_arns : split(":", arn)[1]])

  trust_policy = {
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "TrustNamedPrincipals"
        Effect = "Allow"
        Action = "sts:AssumeRole"
        Principal = {
          AWS = [for account in local.trusted_accounts : "arn:${data.aws_partition.current.partition}:iam::${account}:root"]
        }
        Condition = {
          ArnLike = {
            "aws:PrincipalArn" = var.trusted_principal_arns
          }
        }
      },
    ]
  }

  # The account data retention setting on both endpoints, and the openai-zdr
  # trusted access program status. bedrock-mantle is the service prefix of the
  # mantle endpoint, as in AWS's published ZDR SCP.
  read_policy = {
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "ReadBedrockDataRetention"
        Effect = "Allow"
        Action = [
          "bedrock:GetAccountDataRetention",
          "bedrock-mantle:GetAccountDataRetention",
          "bedrock:GetTrustedAccessProgram",
        ]
        Resource = "*"
      },
    ]
  }
}

resource "aws_iam_role" "this" {
  name                 = var.role_name
  path                 = var.role_path
  description          = "Reads the Bedrock account data retention modes and the openai-zdr program status. No other permission."
  assume_role_policy   = jsonencode(local.trust_policy)
  max_session_duration = var.max_session_duration
  permissions_boundary = var.permissions_boundary_arn
  tags                 = var.tags

  lifecycle {
    precondition {
      condition     = length(local.principal_partitions) == 1 && local.principal_partitions[0] == data.aws_partition.current.partition
      error_message = "Every trusted principal ARN must be in this account's partition (${data.aws_partition.current.partition}). IAM trust does not cross partitions."
    }
  }
}

resource "aws_iam_role_policy" "read" {
  name   = "bedrock-data-retention-read"
  role   = aws_iam_role.this.id
  policy = jsonencode(local.read_policy)
}
