# The root module with the external read mocked. No AWS calls, no scripts run.

mock_provider "external" {
  override_data {
    target = data.external.live
    values = {
      result = {
        modes             = "{\"us-east-1/bedrock-runtime\":\"none\",\"us-east-1/bedrock-mantle\":\"inherit\",\"us-west-2/bedrock-runtime\":\"inherit\",\"us-west-2/bedrock-mantle\":\"none\"}"
        openai_zdr_status = "enabled"
        openai_zdr_error  = ""
      }
    }
  }
}

variables {
  regions = ["us-east-1", "us-west-2"]
}

run "defaults_report_drift" {
  command = plan

  assert {
    condition     = output.live_modes["us-east-1/bedrock-runtime"] == "none" && output.live_modes["us-east-1/bedrock-mantle"] == "inherit"
    error_message = "Got ${jsonencode(output.live_modes)}"
  }
  assert {
    condition     = jsonencode(output.drifted_endpoints) == jsonencode(["us-east-1/bedrock-mantle", "us-west-2/bedrock-runtime"])
    error_message = "Got ${jsonencode(output.drifted_endpoints)}"
  }
  assert {
    condition     = jsonencode(output.drifted_regions) == jsonencode(["us-east-1", "us-west-2"])
    error_message = "Got ${jsonencode(output.drifted_regions)}"
  }
  assert {
    condition     = terraform_data.mode["us-east-1/bedrock-runtime"].triggers_replace == "none"
    error_message = "An in-sync target keeps the plain target mode as its trigger."
  }
  assert {
    condition     = terraform_data.mode["us-west-2/bedrock-mantle"].triggers_replace == "none"
    error_message = "An in-sync target keeps the plain target mode as its trigger."
  }
  assert {
    condition     = length(terraform_data.mode) == 4
    error_message = "One setter per Region and endpoint."
  }
  assert {
    condition     = data.external.live.query.regions == "us-east-1,us-west-2"
    error_message = "Got ${data.external.live.query.regions}"
  }
  assert {
    condition     = data.external.live.query.endpoints == "bedrock-runtime,bedrock-mantle"
    error_message = "Got ${data.external.live.query.endpoints}"
  }
  assert {
    condition     = data.external.live.query.check_openai_zdr == "true"
    error_message = "Got ${data.external.live.query.check_openai_zdr}"
  }
  assert {
    condition     = output.openai_zdr_status == "enabled"
    error_message = "Got ${jsonencode(output.openai_zdr_status)}"
  }
}

run "runtime_only" {
  command = plan
  variables {
    endpoints = ["bedrock-runtime"]
  }

  assert {
    condition     = jsonencode(keys(terraform_data.mode)) == jsonencode(["us-east-1/bedrock-runtime", "us-west-2/bedrock-runtime"])
    error_message = "Got ${jsonencode(keys(terraform_data.mode))}"
  }
  assert {
    condition     = jsonencode(output.drifted_endpoints) == jsonencode(["us-west-2/bedrock-runtime"])
    error_message = "A drifted endpoint that is not managed is not reported. Got ${jsonencode(output.drifted_endpoints)}"
  }
  assert {
    condition     = jsonencode(output.drifted_regions) == jsonencode(["us-west-2"])
    error_message = "Got ${jsonencode(output.drifted_regions)}"
  }
  assert {
    condition     = data.external.live.query.endpoints == "bedrock-runtime"
    error_message = "Got ${data.external.live.query.endpoints}"
  }
}

run "no_roles_means_caller_credentials" {
  command = plan

  assert {
    condition     = data.external.live.query.role_arn == "" && output.read_role_arn == null
    error_message = "With no roles, the read uses the caller's credentials."
  }
}

run "read_falls_back_to_assume_role" {
  command = plan
  variables {
    assume_role_arn = "arn:aws:iam::111111111111:role/Admin"
  }

  assert {
    condition     = data.external.live.query.role_arn == "arn:aws:iam::111111111111:role/Admin"
    error_message = "Got ${data.external.live.query.role_arn}"
  }
  assert {
    condition     = output.read_role_arn == "arn:aws:iam::111111111111:role/Admin"
    error_message = "Got ${jsonencode(output.read_role_arn)}"
  }
}

run "read_role_wins_over_assume_role" {
  command = plan
  variables {
    assume_role_arn = "arn:aws:iam::111111111111:role/Admin"
    read_role_arn   = "arn:aws:iam::111111111111:role/BedrockRetentionRead"
    profile         = "ops"
  }

  assert {
    condition     = data.external.live.query.role_arn == "arn:aws:iam::111111111111:role/BedrockRetentionRead"
    error_message = "Got ${data.external.live.query.role_arn}"
  }
  assert {
    condition     = data.external.live.query.profile == "ops"
    error_message = "Got ${data.external.live.query.profile}"
  }
}

run "other_target_mode" {
  command = plan
  variables {
    mode = "inherit"
  }

  assert {
    condition     = jsonencode(output.drifted_endpoints) == jsonencode(["us-east-1/bedrock-runtime", "us-west-2/bedrock-mantle"])
    error_message = "Got ${jsonencode(output.drifted_endpoints)}"
  }
  assert {
    condition     = terraform_data.mode["us-west-2/bedrock-runtime"].triggers_replace == "inherit"
    error_message = "Got ${jsonencode(terraform_data.mode["us-west-2/bedrock-runtime"].triggers_replace)}"
  }
}

run "zdr_not_enrolled_warns_under_none" {
  command = plan

  override_data {
    target = data.external.live
    values = {
      result = {
        modes             = "{\"us-east-1/bedrock-runtime\":\"none\",\"us-east-1/bedrock-mantle\":\"none\",\"us-west-2/bedrock-runtime\":\"none\",\"us-west-2/bedrock-mantle\":\"none\"}"
        openai_zdr_status = "eligible"
        openai_zdr_error  = ""
      }
    }
  }

  expect_failures = [check.openai_zdr_enrollment]

  assert {
    condition     = output.openai_zdr_status == "eligible"
    error_message = "Got ${jsonencode(output.openai_zdr_status)}"
  }
}

run "zdr_unavailable_warns_under_none" {
  command = plan
  variables {
    regions = ["us-gov-west-1"]
  }

  override_data {
    target = data.external.live
    values = {
      result = {
        modes             = "{\"us-gov-west-1/bedrock-runtime\":\"none\",\"us-gov-west-1/bedrock-mantle\":\"none\"}"
        openai_zdr_status = "unavailable"
        openai_zdr_error  = "An error occurred (InternalServerException)"
      }
    }
  }

  expect_failures = [check.openai_zdr_enrollment]

  assert {
    condition     = output.openai_zdr_status == "unavailable"
    error_message = "Got ${jsonencode(output.openai_zdr_status)}"
  }
  assert {
    condition     = length(output.drifted_endpoints) == 0
    error_message = "Got ${jsonencode(output.drifted_endpoints)}"
  }
}

run "zdr_not_enrolled_is_fine_under_other_modes" {
  command = plan
  variables {
    mode = "default"
  }

  override_data {
    target = data.external.live
    values = {
      result = {
        modes             = "{}"
        openai_zdr_status = "requestable"
        openai_zdr_error  = ""
      }
    }
  }

  # No expect_failures: the check passes.
  assert {
    condition     = output.openai_zdr_status == "requestable"
    error_message = "Got ${jsonencode(output.openai_zdr_status)}"
  }
  assert {
    condition     = length(output.drifted_endpoints) == 4
    error_message = "A target missing from the read counts as drifted. Got ${jsonencode(output.drifted_endpoints)}"
  }
}

run "zdr_check_off" {
  command = plan
  variables {
    check_openai_zdr = false
  }

  override_data {
    target = data.external.live
    values = {
      result = {
        modes             = "{}"
        openai_zdr_status = "not_checked"
        openai_zdr_error  = ""
      }
    }
  }

  # No expect_failures: with the read off, the check does not warn.
  assert {
    condition     = output.openai_zdr_status == null
    error_message = "Got ${jsonencode(output.openai_zdr_status)}"
  }
  assert {
    condition     = data.external.live.query.check_openai_zdr == "false"
    error_message = "Got ${data.external.live.query.check_openai_zdr}"
  }
}

run "rejects_unknown_mode" {
  command = plan
  variables {
    mode = "zero"
  }
  expect_failures = [var.mode]
}

run "rejects_unknown_endpoint" {
  command = plan
  variables {
    endpoints = ["bedrock-runtime", "bedrock-agent"]
  }
  expect_failures = [var.endpoints]
}

run "rejects_duplicate_endpoint" {
  command = plan
  variables {
    endpoints = ["bedrock-mantle", "bedrock-mantle"]
  }
  expect_failures = [var.endpoints]
}

run "rejects_mixed_partitions" {
  command = plan
  variables {
    regions = ["us-east-1", "us-gov-west-1"]
  }
  expect_failures = [var.regions]
}

run "rejects_bad_role_arn" {
  command = plan
  variables {
    read_role_arn = "BedrockRetentionRead"
  }
  expect_failures = [var.read_role_arn]
}

run "read_regions_subset" {
  command = plan
  variables {
    read_regions = ["us-east-1"]
  }

  assert {
    condition     = data.external.live.query.regions == "us-east-1"
    error_message = "The read checks only read_regions. Got ${data.external.live.query.regions}"
  }
  assert {
    condition     = length(terraform_data.mode) == 4
    error_message = "The apply still sets every Region in regions."
  }
  assert {
    condition     = jsonencode(output.drifted_endpoints) == jsonencode(["us-east-1/bedrock-mantle"])
    error_message = "A Region that is not read is never drifted. Got ${jsonencode(output.drifted_endpoints)}"
  }
  assert {
    condition     = terraform_data.mode["us-west-2/bedrock-runtime"].triggers_replace == "none"
    error_message = "A target in a Region that is not read keeps the plain target mode as its trigger."
  }
}

run "rejects_read_region_outside_regions" {
  command = plan
  variables {
    read_regions = ["us-east-1", "eu-west-1"]
  }
  expect_failures = [data.external.live]
}

run "rejects_empty_read_regions" {
  command = plan
  variables {
    read_regions = []
  }
  expect_failures = [var.read_regions]
}
