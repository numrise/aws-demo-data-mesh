# Partial S3 backend configuration for LocalStack.
# Each stack sets its own `key`; the Makefile passes this file to
# `terraform init -backend-config=...`.
bucket                      = "dev-platform-tfstate"
region                      = "us-east-1"
use_lockfile                = true
use_path_style              = true
skip_credentials_validation = true
skip_requesting_account_id  = true
skip_metadata_api_check     = true
skip_region_validation      = true
endpoints = {
  s3 = "http://localhost:4566"
}
