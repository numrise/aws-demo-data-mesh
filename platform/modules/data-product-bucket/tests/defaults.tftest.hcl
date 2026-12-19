# Unit tests for the platform module. No AWS account: the provider is mocked.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-1" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::dev-demo-widgets-dp" }
  }
}

variables {
  domain         = "demo"
  data_product   = "widgets"
  owner          = "demo-team@example.com"
  cost_center    = "CC-0001"
  contract_file  = "./tests/fixtures-contract.yaml"
  partition_keys = { widgets = ["made_on"] }
  repo_root      = "./tests/fixture-repo"
}

run "bucket_follows_naming_convention" {
  command = plan
  assert {
    condition     = aws_s3_bucket.dp.bucket == "dev-demo-widgets-dp-111122223333-eu-west-1-an"
    error_message = "On AWS the bucket name must be <env>-<domain>-<product>-dp-<account>-<region>-an."
  }
  assert {
    condition     = aws_s3_bucket.dp.bucket_namespace == "account-regional"
    error_message = "On AWS the bucket must be created in the account regional namespace."
  }
  assert {
    condition     = output.logical_bucket_name == "dev-demo-widgets-dp"
    error_message = "The logical name must stay <env>-<domain>-<product>-dp."
  }
  assert {
    condition     = aws_s3_bucket.dp.force_destroy == false
    error_message = "force_destroy must be off by default."
  }
}

run "mandatory_tags_are_set" {
  command = plan
  assert {
    condition = alltrue([
      for k in ["data-mesh:domain", "data-mesh:data-product", "data-mesh:owner", "data-mesh:cost-center"] :
      contains(keys(aws_s3_bucket.dp.tags), k)
    ])
    error_message = "Mandatory data-mesh tags are missing."
  }
}

run "kms_encryption_and_public_block" {
  command = plan
  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.dp.rule).apply_server_side_encryption_by_default).sse_algorithm == "aws:kms"
    error_message = "SSE-KMS must be on."
  }
  assert {
    condition     = aws_s3_bucket_public_access_block.dp.restrict_public_buckets && aws_s3_bucket_public_access_block.dp.block_public_policy
    error_message = "Public access must be blocked."
  }
}

run "subscriptions_become_read_principals" {
  command = plan
  assert {
    condition     = tolist(output.read_principals) == tolist(["arn:aws:iam::111122223333:role/someone-analyst"])
    error_message = "The subscription in the fixture repo must grant someone-analyst."
  }
}

run "contract_models_become_glue_tables" {
  command = plan
  assert {
    condition     = aws_glue_catalog_table.model["widgets"].name == "demo_widgets"
    error_message = "Each contract model must become a <domain>_<model> table."
  }
  assert {
    condition     = length(aws_glue_catalog_table.model["widgets"].partition_keys) == 1
    error_message = "made_on must be a partition key."
  }
}

run "localstack_profile_drops_pro_features" {
  command = plan
  variables {
    platform_profile = "localstack"
  }
  assert {
    condition     = length(aws_s3_access_point.curated) == 0 && length(aws_glue_catalog_table.model) == 0
    error_message = "The localstack profile must not create access points or Glue tables."
  }
  assert {
    condition     = aws_s3_bucket.dp.bucket == "dev-demo-widgets-dp"
    error_message = "On LocalStack the bucket keeps its logical name, in the global namespace."
  }
}

run "rejects_bad_names" {
  command = plan
  variables {
    data_product = "Widgets_V2"
  }
  expect_failures = [var.data_product]
}
