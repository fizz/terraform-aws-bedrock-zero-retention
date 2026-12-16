# terraform-aws-bedrock-zero-retention

Sets the Amazon Bedrock account data retention mode in a list of Regions, on both Bedrock endpoints, shows drift in `terraform plan`, and corrects it on apply. The default target is `none`, which is zero data retention. It also reads the account's OpenAI zero data retention (ZDR) enrollment and warns when `none` would block models you may be using.

## What it does

Bedrock has an account-wide data retention setting in each Region, and it keeps a separate one for each of its two endpoints. Setting one does not change the other.

| Endpoint | Read | Set |
|---|---|---|
| `bedrock-runtime` | `GetAccountDataRetention` (CLI: `aws bedrock get-account-data-retention`) | `PutAccountDataRetention` (CLI: `aws bedrock put-account-data-retention --mode <mode>`) |
| `bedrock-mantle` | `GET https://bedrock-mantle.<region>.api.aws/v1/data_retention` | `PUT https://bedrock-mantle.<region>.api.aws/v1/data_retention` with the body `{"mode": "<mode>"}` |

The AWS CLI has no command for the `bedrock-mantle` setting. The module calls it with curl and signs the request with SigV4 for the service name `bedrock-mantle`. The response body has the same `mode` field as the runtime call.

The modes are:

| Mode | Meaning, from the API reference |
|---|---|
| `default` | The standard data handling for the model applies. |
| `none` | Zero data retention. |
| `aws_review` | AWS may review the request data. The data is not shared with the model provider. A model must support this mode to be invoked under it. |
| `provider_data_share` | Data may be shared with the model provider. |
| `inherit` | No data retention mode is set at this scope. An account that has never set a mode reads `inherit`. |

The module:

1. Reads the live mode for every Region and endpoint at plan time with a `data "external"` program, so `live_modes` and `drifted_endpoints` show the real state in every plan. The same read gets the status of the `openai-zdr` trusted access program once.
2. Sets the mode with one `terraform_data` resource and a `local-exec` provisioner per Region and endpoint. A target that has drifted is planned for replacement, so the apply runs the setter there. The setter reads the mode back and fails if it did not take.
3. After a correction, the next plan is clean. The trigger of a drifted target includes an empty slice of `timestamp()`, which is unknown during plan and known at apply, so the stored trigger is the plain target mode.
4. Warns, through a Terraform `check` block, when the target mode is `none` and the account is not enrolled in OpenAI ZDR.

Each target is keyed `"<region>/<endpoint>"`, for example `us-east-1/bedrock-mantle`. The keys appear in `live_modes`, `drifted_endpoints` and the `terraform_data.mode` resource addresses.

## What `none` blocks

`none` is not only a retention setting. It also decides which models you can call. The AWS page [Zero data retention (ZDR) for OpenAI models](https://docs.aws.amazon.com/bedrock/latest/userguide/openai-zdr.html) (in preview when this was written) says some OpenAI models on Bedrock require data retention for abuse detection, and gives this table for those models:

| Your setup | Can you use the model? | What Bedrock retains |
|---|---|---|
| Not enrolled in ZDR, mode `default` or higher | Yes | Inputs and outputs that automated classifiers flag, for up to 30 days, for automated abuse detection |
| Not enrolled in ZDR, mode `none` | No. Bedrock blocks the request and returns an error. | Nothing |
| Enrolled in ZDR, mode `none` | Yes | No inputs or outputs, except content that automated systems flag as potential CSAM |
| Enrolled in ZDR, mode `default` or higher | Yes | No inputs or outputs for abuse detection, except potential CSAM. The Responses API stores responses when `store` is `true`, the default. |

The same page says that under `none`:

- the Responses API does not store responses, `store=true` is rejected, and background mode is not available;
- Bedrock blocks any model that requires data retention and that ZDR does not support, from any provider, instead of retaining your content.

For the modes and how Bedrock applies them, see [Data retention](https://docs.aws.amazon.com/bedrock/latest/userguide/data-retention.html).

### Enroll before you set `none`

If you use OpenAI models, enroll in ZDR first, confirm that the status is `enabled`, and only then apply `none`. In the other order, every request to those models fails from the apply until the enrollment takes effect. The AWS page says an opt-in can take several minutes to reach every Region, and that after an opt-out with the mode still `none`, Bedrock blocks requests to the supported models.

An account or organization opt-in covers both endpoints in every Region where trusted access programs are available; a project opt-in applies only in the project's Region. The mode is different: it is set per Region and per endpoint, which is what this module manages.

The module reads the status with `aws bedrock get-trusted-access-program --program-identifier openai-zdr` in the first Region of `regions`. The statuses, per the AWS page:

| Status | Meaning |
|---|---|
| `eligible` | Approved, not opted in. Opt in with `aws bedrock put-trusted-access-program-account-enrollment --program-identifier openai-zdr --opt-in enabled`. |
| `requestable` | Does not meet the requirements. Contact your AWS account team. |
| `disabled` | Approved, but someone opted out. Opt in again. |
| `enabled` | ZDR is on. |

If the read fails, for example because the program is not offered in the Region or the caller lacks permission, the module records `unavailable` instead of failing the plan. When the target mode is `none` and the status is anything but `enabled`, the `openai_zdr_enrollment` check prints a warning in the plan and the apply. It does not stop the apply: if you do not use OpenAI models, or any model that requires retention, `none` without enrollment is what you want. Set `check_openai_zdr = false` to skip the read and the warning.

The module does not enroll the account. Enrollment is an approval-gated program decision, made once per account or organization, and it belongs to whoever owns that decision.

## Why the provider cannot do this

The AWS provider has no resource for the account data retention mode on either endpoint. `terraform_data` plus the AWS CLI and curl fills the gap until it does. When a provider resource ships, move to it and remove this module from state.

## Requirements

- Terraform >= 1.7
- AWS CLI v2 recent enough to have `aws bedrock get-account-data-retention`, `aws bedrock get-trusted-access-program` and `aws configure export-credentials`. The AWS ZDR page says its CLI examples need version 2.42.0 or later.
- curl 7.75 or later, for `--aws-sigv4`. Only needed when `endpoints` includes `bedrock-mantle`.
- jq
- bash

The plan-time read and the apply-time setter run on the machine that runs Terraform.

The curl calls use the same credentials as the CLI calls. With a role, they use the role's temporary credentials. Without one, the script gets the credentials with `aws configure export-credentials --format process`, which follows the usual credential chain and `profile`. curl receives the credentials on its standard input, not on the command line, so they do not show in the process list.

## IAM

| Who | Needs |
|---|---|
| The plan-time read | `bedrock:GetAccountDataRetention`, `bedrock-mantle:GetAccountDataRetention`, and `bedrock:GetTrustedAccessProgram` (unless `check_openai_zdr = false`) |
| The apply-time setter | `bedrock:PutAccountDataRetention` and `bedrock:GetAccountDataRetention` for `bedrock-runtime`; `bedrock-mantle:PutAccountDataRetention` and `bedrock-mantle:GetAccountDataRetention` for `bedrock-mantle` |

`bedrock:PutAccountDataRetention` and `bedrock-mantle:PutAccountDataRetention`, with the condition keys `bedrock:DataRetentionMode` and `bedrock-mantle:DataRetentionMode`, are the names AWS uses in its published SCP. `bedrock-mantle:GetAccountDataRetention` and `bedrock:GetTrustedAccessProgram` follow the API operation names; check them against the service authorization reference before you rely on a policy that lists only these actions.

## Usage: one account

```hcl
module "bedrock_zero_retention" {
  source = "github.com/fizz/terraform-aws-bedrock-zero-retention"

  regions = ["us-east-1", "us-west-2"]
}
```

This manages `bedrock-runtime` and `bedrock-mantle` in both Regions. To manage one endpoint only:

```hcl
  endpoints = ["bedrock-runtime"]
```

The scripts use the environment's credentials, or `profile` if you set it.

## Usage: an organization

Run from the management account. The setter assumes an administrator role in the member account at apply time. The plan-time read assumes a separate read role that can only read the retention settings and the ZDR status.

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

`read_role_arn` falls back to `assume_role_arn` when it is null.

An SCP can deny the read role some Regions. Control Tower's Region deny is one: it refuses every principal except `AWSControlTowerExecution` outside the governed Regions. Set `read_regions` to the Regions the read role may use there, and `assume_role_arn` to `AWSControlTowerExecution`. The apply still sets every Region in `regions`. A Region that is not read is never reported as drifted, so its setter runs when it is created and not again.

Keep the read role and the CI plan role in a separate root that an operator applies, because creating the read role needs the member's administrator role. `examples/organization` shows the full layout, with that split into `bootstrap/`.

The read role trusts each principal's account root and narrows it with an `aws:PrincipalArn` condition. Naming a role ARN directly as the Principal binds the trust to that role's unique ID, and the trust breaks if the role is recreated. The condition form survives that and allows wildcards, for example an SSO role pattern.

### CI threat model

A pull request plan runs the pull request's code, and that includes `data "external"` programs, which can run any command with the plan role's credentials. A plan role that can assume an administrator role in a member account therefore gives every pull request author that administrator access. Give the CI plan role only the read role, and run applies, which need the administrator role, outside CI.

### Locking the mode with an SCP

`modules/scp` denies `bedrock:PutAccountDataRetention` when `bedrock:DataRetentionMode` is not the target mode, and `bedrock-mantle:PutAccountDataRetention` when `bedrock-mantle:DataRetentionMode` is not the target mode. Each statement also has a `Null` condition on its key, so it applies only to requests that set a mode. Exempt the principal that runs the setter with `exempt_role_names`, `exempt_principal_arns` or `exempt_account_ids`. SCPs never apply to the management account.

Bedrock projects carry their own data retention mode. Set `include_project_actions = true` to add `CreateProject` and `UpdateProject` on both services to the deny. With `mode = "none"`, no exemptions and the project actions on, the statements are the ones AWS publishes under "Control access to ZDR" on the [ZDR page](https://docs.aws.amazon.com/bedrock/latest/userguide/openai-zdr.html); only the statement IDs differ. Project renames still work. The AWS page says a create-project request always sets a mode, `inherit` when you do not give one, so with the project actions on, a project must be created with the target mode. That is why the option is off by default.

The AWS page also says the SCP does not change modes that are already set. Setting them is this module's job.

## GovCloud

- Use one module instance per partition. The `regions` variable rejects a mix of commercial and GovCloud Regions.
- ARNs in `modules/read-role` and `modules/scp` use the partition of the provider (`aws` or `aws-us-gov`). The read role refuses trusted principals from another partition, since IAM trust does not cross partitions.
- The scripts call STS and Bedrock with `--region` and with both `AWS_REGION` and `AWS_DEFAULT_REGION` set to the target Region, so GovCloud calls go to GovCloud endpoints. The curl call signs for the target Region.
- Check that Bedrock offers the account data retention API in your GovCloud Region before you rely on it.
- The module builds the `bedrock-mantle` URL as `https://bedrock-mantle.<region>.api.aws`. This README does not claim that `bedrock-mantle` exists in GovCloud or that it uses that hostname there. Check both yourself. Until you have, set `endpoints = ["bedrock-runtime"]` in GovCloud.
- The AWS ZDR page says OpenAI ZDR is not available in GovCloud Regions. The status read fails there and the module records `unavailable`. With `mode = "none"` the check then warns on every plan. If that is expected, set `check_openai_zdr = false`.

## Behavior to know

- Removing a Region or an endpoint destroys its `terraform_data` resource and leaves the live mode as it is. Destroying the module does the same.
- A target where the read fails, for example with access denied or an HTTP error from `bedrock-mantle`, fails the plan with the AWS error text or the HTTP status and response body. The ZDR status read is the exception: its failure is recorded as `unavailable`.
- `live_modes`, `drifted_regions`, `drifted_endpoints` and `openai_zdr_status` are values read at plan time. After an apply, run another plan to see the corrected state.

## Inputs

| Name | Default | Description |
|---|---|---|
| `regions` | | Regions to manage. One partition. |
| `endpoints` | `["bedrock-runtime", "bedrock-mantle"]` | Endpoints to manage. One or both of `bedrock-runtime`, `bedrock-mantle`. |
| `mode` | `"none"` | Target mode. |
| `check_openai_zdr` | `true` | Read the `openai-zdr` status and warn when `mode` is `none` and the status is not `enabled`. |
| `assume_role_arn` | `null` | Role the apply assumes to set the mode. |
| `read_role_arn` | `null` | Role the plan-time read assumes. Null falls back to `assume_role_arn`. |
| `read_regions` | `null` | Regions the plan-time read checks, a subset of `regions`. Null reads every Region. Regions not read count as in sync. |
| `profile` | `null` | AWS CLI profile the scripts start from. |
| `session_name` | `"bedrock-zero-retention"` | Role session name. |

## Outputs

| Name | Description |
|---|---|
| `live_modes` | Map of `"<region>/<endpoint>"` to mode, read at plan time. |
| `drifted_regions` | Regions with at least one managed endpoint that differed from the target at plan time. |
| `drifted_endpoints` | `"<region>/<endpoint>"` keys that differed from the target at plan time. |
| `openai_zdr_status` | `eligible`, `requestable`, `enabled`, `disabled`, or `unavailable` when the read failed. Null when `check_openai_zdr` is false. |
| `read_role_arn` | Role the read used, after the fallback. |

## Tests

```sh
terraform -chdir=. test
terraform -chdir=modules/read-role test
terraform -chdir=modules/scp test
python -I tests/test_script.py -v
```

The Terraform tests use mock providers and make no AWS calls. The script tests put a stub `aws` and a stub `curl` on `PATH`.

## License

MIT
