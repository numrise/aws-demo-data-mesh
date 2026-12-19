# Partial S3 backend configuration for LocalStack.
# Each stack sets its own `key`. The Makefile passes this file to
# `terraform init -backend-config=...`, plus the bucket (bootstrap output
# `tfstate_bucket`) and the region.
use_lockfile                = true
use_path_style              = true
skip_credentials_validation = true
skip_requesting_account_id  = true
skip_metadata_api_check     = true
skip_region_validation      = true
endpoints = {
  s3 = "http://localhost:4566"
}
