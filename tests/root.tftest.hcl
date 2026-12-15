# The root module with the external read mocked. No AWS calls, no scripts run.

mock_provider "external" {
  override_data {
    target = data.external.live
    values = {
      result = {
        "us-east-1" = "none"
        "us-west-2" = "inherit"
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
    condition     = output.live_modes["us-east-1"] == "none" && output.live_modes["us-west-2"] == "inherit"
    error_message = "Got ${jsonencode(output.live_modes)}"
  }
  assert {
    condition     = jsonencode(output.drifted_regions) == jsonencode(["us-west-2"])
    error_message = "Got ${jsonencode(output.drifted_regions)}"
  }
  assert {
    condition     = terraform_data.mode["us-east-1"].triggers_replace == "none"
    error_message = "An in-sync Region keeps the plain target mode as its trigger."
  }
  assert {
    condition     = length(terraform_data.mode) == 2
    error_message = "One setter per Region."
  }
  assert {
    condition     = data.external.live.query.regions == "us-east-1,us-west-2"
    error_message = "Got ${data.external.live.query.regions}"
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
    condition     = jsonencode(output.drifted_regions) == jsonencode(["us-east-1"])
    error_message = "Got ${jsonencode(output.drifted_regions)}"
  }
  assert {
    condition     = terraform_data.mode["us-west-2"].triggers_replace == "inherit"
    error_message = "Got ${jsonencode(terraform_data.mode["us-west-2"].triggers_replace)}"
  }
}

run "rejects_unknown_mode" {
  command = plan
  variables {
    mode = "zero"
  }
  expect_failures = [var.mode]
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
