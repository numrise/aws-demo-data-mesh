# Partial S3 backend configuration for a real AWS account.
# Each stack sets its own `key`. The Makefile adds the bucket (the bootstrap
# output `tfstate_bucket`, <env>-platform-tfstate-<account>-<region>-an) and
# the region (AWS_REGION):
#   terraform init -backend-config=backend.aws.hcl \
#     -backend-config=bucket=... -backend-config=region=...
use_lockfile = true
encrypt      = true
