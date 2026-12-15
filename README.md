# terraform-aws-bedrock-zero-retention

Sets the Amazon Bedrock account data retention mode in a list of Regions, shows drift in `terraform plan`, and corrects it on apply. The default target is `none`, which is zero data retention.

## What it does

Bedrock has an account-wide data retention setting in each Region. The API calls are `GetAccountDataRetention` and `PutAccountDataRetention` (CLI: `aws bedrock get-account-data-retention` and `aws bedrock put-account-data-retention --mode <mode>`). The modes are:

| Mode | Meaning, from the API reference |
|---|---|
| `default` | The standard data handling for the model applies. |
| `none` | Zero data retention. |
| `aws_review` | AWS may review the request data. The data is not shared with the model provider. A model must support this mode to be invoked under it. |
| `provider_data_share` | Data may be shared with the model provider. |
| `inherit` | No data retention mode is set at this scope. An account that has never set a mode reads `inherit`. |

The module:

1. Reads the live mode in every Region at plan time with a `data "external"` program, so `live_modes` and `drifted_regions` show the real state in every plan.
2. Sets the mode with one `terraform_data` resource and a `local-exec` provisioner per Region. A Region that has drifted is planned for replacement, so the apply runs the setter there. The setter reads the mode back and fails if it did not take.
3. After a correction, the next plan is clean. The trigger of a drifted Region includes an empty slice of `timestamp()`, which is unknown during plan and known at apply, so the stored trigger is the plain target mode.

## Why the provider cannot do this

The AWS provider has no resource for the account data retention mode. `terraform_data` plus the AWS CLI fills the gap until it does. When a provider resource ships, move to it and remove this module from state.

## Requirements

- Terraform >= 1.7
- AWS CLI v2 recent enough to have `aws bedrock get-account-data-retention`
- jq
- bash

The plan-time read and the apply-time setter run on the machine that runs Terraform.

## IAM

| Who | Needs |
|---|---|
| The plan-time read | `bedrock:GetAccountDataRetention` |
| The apply-time setter | `bedrock:PutAccountDataRetention` and `bedrock:GetAccountDataRetention` |

The service authorization reference lists the condition key `bedrock:DataRetentionMode` (String) on `bedrock:PutAccountDataRetention`. `modules/scp` uses it.

## Usage: one account

```hcl
module "bedrock_zero_retention" {
  source = "github.com/fizz/terraform-aws-bedrock-zero-retention"

  regions = ["us-east-1", "us-west-2"]
}
```

The scripts use the environment's credentials, or `profile` if you set it.

## Usage: an organization

Run from the management account. The setter assumes an administrator role in the member account at apply time. The plan-time read assumes a separate read role whose only permission is `bedrock:GetAccountDataRetention`.

```hcl
module "read_role" {
  source    = "github.com/fizz/terraform-aws-bedrock-zero-retention//modules/read-role"
  providers = { aws = aws.member }

  trusted_principal_arns = [
    "arn:aws:iam::<management-account-id>:role/ci-plan",
  ]
}

module "bedrock_zero_retention" {
  source = "github.com/fizz/terraform-aws-bedrock-zero-retention"

  regions         = ["us-east-1", "us-west-2"]
  assume_role_arn = "arn:aws:iam::<member-account-id>:role/OrganizationAccountAccessRole"
  read_role_arn   = "arn:aws:iam::<member-account-id>:role/BedrockRetentionRead"
}
```

`read_role_arn` falls back to `assume_role_arn` when it is null. Keep the read role and the CI plan role in a separate root that an operator applies, because creating the read role needs the member's administrator role. `examples/organization` shows the full layout, with that split into `bootstrap/`.

The read role trusts each principal's account root and narrows it with an `aws:PrincipalArn` condition. Naming a role ARN directly as the Principal binds the trust to that role's unique ID, and the trust breaks if the role is recreated. The condition form survives that and allows wildcards, for example an SSO role pattern.

### CI threat model

A pull request plan runs the pull request's code, and that includes `data "external"` programs, which can run any command with the plan role's credentials. A plan role that can assume an administrator role in a member account therefore gives every pull request author that administrator access. Give the CI plan role only the read role, and run applies, which need the administrator role, outside CI.

### Locking the mode with an SCP

`modules/scp` denies `bedrock:PutAccountDataRetention` when `bedrock:DataRetentionMode` is not the target mode. Exempt the principal that runs the setter with `exempt_role_names`, `exempt_principal_arns` or `exempt_account_ids`. SCPs never apply to the management account.

Bedrock projects can carry their own data retention mode, and the condition key is also listed on `bedrock:CreateProject` and `bedrock:UpdateProject`. Set `include_project_actions = true` to deny project requests that set a mode other than the target mode or `inherit`. Requests that do not name a mode are allowed. This statement is off by default because the project request shape was not tested against a live account.

## GovCloud

- Use one module instance per partition. The `regions` variable rejects a mix of commercial and GovCloud Regions.
- ARNs in `modules/read-role` and `modules/scp` use the partition of the provider (`aws` or `aws-us-gov`). The read role refuses trusted principals from another partition, since IAM trust does not cross partitions.
- The scripts call STS and Bedrock with `--region` and with both `AWS_REGION` and `AWS_DEFAULT_REGION` set to the target Region, so GovCloud calls go to GovCloud endpoints.
- Check that Bedrock offers this API in your GovCloud Region before you rely on it.

## Behavior to know

- Removing a Region from `regions` destroys its `terraform_data` resource and leaves the live mode as it is. Destroying the module does the same.
- A Region where the read fails, for example with access denied, fails the plan with the AWS error text.
- `live_modes` and `drifted_regions` are values read at plan time. After an apply, run another plan to see the corrected state.

## Inputs

| Name | Default | Description |
|---|---|---|
| `regions` | | Regions to manage. One partition. |
| `mode` | `"none"` | Target mode. |
| `assume_role_arn` | `null` | Role the apply assumes to set the mode. |
| `read_role_arn` | `null` | Role the plan-time read assumes. Null falls back to `assume_role_arn`. |
| `profile` | `null` | AWS CLI profile the scripts start from. |
| `session_name` | `"bedrock-zero-retention"` | Role session name. |

## Outputs

| Name | Description |
|---|---|
| `live_modes` | Map of Region to mode, read at plan time. |
| `drifted_regions` | Regions that differed from the target at plan time. |
| `read_role_arn` | Role the read used, after the fallback. |

## Tests

```sh
terraform -chdir=. test
terraform -chdir=modules/read-role test
terraform -chdir=modules/scp test
python -I tests/test_script.py -v
```

The Terraform tests use mock providers and make no AWS calls. The script tests use a stub `aws` command.

## License

MIT
