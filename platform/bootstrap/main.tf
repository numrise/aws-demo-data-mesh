# Bootstrap, applied once by the platform team.
# - the S3 bucket that holds every other stack's Terraform state
# - the base IAM roles: one producer role and one analyst role per domain
# Its own state stays local: it is the chicken-and-egg stack.

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "aws_endpoint" {
  description = "Set to http://localhost:4566 for LocalStack. Leave null for AWS."
  type        = string
  default     = null
}

variable "domains" {
  description = "Domains and consumer teams that get IAM roles."
  type        = list(string)
  default     = ["sales", "logistics", "finance", "cross-domain-analytics"]
}

provider "aws" {
  region                      = var.aws_region
  s3_use_path_style           = var.aws_endpoint != null
  skip_credentials_validation = var.aws_endpoint != null
  skip_requesting_account_id  = var.aws_endpoint != null
  skip_metadata_api_check     = var.aws_endpoint != null

  endpoints {
    s3  = var.aws_endpoint
    iam = var.aws_endpoint
    sts = var.aws_endpoint
  }

  default_tags {
    tags = {
      "data-mesh:managed-by" = "terraform"
      "data-mesh:owner"      = "platform-team@example.com"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
}

# Terraform state
resource "aws_s3_bucket" "tfstate" {
  bucket = "${var.environment}-platform-tfstate"
}

resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket                  = aws_s3_bucket.tfstate.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Base IAM roles
data "aws_iam_policy_document" "trust_account" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = ["arn:${local.partition}:iam::${local.account_id}:root"]
    }
  }
}

# Producer: writes only to its own domain's data product buckets.
resource "aws_iam_role" "producer" {
  for_each           = toset(var.domains)
  name               = "${each.key}-data-producer"
  assume_role_policy = data.aws_iam_policy_document.trust_account.json
  tags               = { "data-mesh:domain" = each.key }
}

data "aws_iam_policy_document" "producer" {
  for_each = toset(var.domains)

  statement {
    sid     = "WriteOwnDataProducts"
    actions = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject", "s3:ListBucket"]
    resources = [
      "arn:${local.partition}:s3:::${var.environment}-${each.key}-*-dp",
      "arn:${local.partition}:s3:::${var.environment}-${each.key}-*-dp/*",
    ]
  }

  statement {
    sid       = "UseS3ManagedKms"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = ["*"]
    condition {
      test     = "StringLike"
      variable = "kms:ViaService"
      values   = ["s3.*.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "producer" {
  for_each = toset(var.domains)
  name     = "write-own-data-products"
  role     = aws_iam_role.producer[each.key].id
  policy   = data.aws_iam_policy_document.producer[each.key].json
}

# Analyst: reads the catalog and runs Athena. Data access itself is granted
# by each producer's access point, through subscriptions.
resource "aws_iam_role" "analyst" {
  for_each           = toset(var.domains)
  name               = "${each.key}-analyst"
  assume_role_policy = data.aws_iam_policy_document.trust_account.json
  tags               = { "data-mesh:domain" = each.key }
}

data "aws_iam_policy_document" "analyst" {
  statement {
    sid = "ReadCatalogAndQuery"
    actions = [
      "glue:GetDatabase", "glue:GetDatabases", "glue:GetTable", "glue:GetTables",
      "glue:GetPartition", "glue:GetPartitions",
      "athena:StartQueryExecution", "athena:GetQueryExecution", "athena:GetQueryResults",
      "athena:GetWorkGroup",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "ReadThroughAccessPoints"
    actions   = ["s3:GetObject", "s3:ListBucket"]
    resources = ["arn:${local.partition}:s3:*:${local.account_id}:accesspoint/*"]
  }

  statement {
    sid       = "UseS3ManagedKms"
    actions   = ["kms:Decrypt"]
    resources = ["*"]
    condition {
      test     = "StringLike"
      variable = "kms:ViaService"
      values   = ["s3.*.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "analyst" {
  for_each = toset(var.domains)
  name     = "query-data-products"
  role     = aws_iam_role.analyst[each.key].id
  policy   = data.aws_iam_policy_document.analyst.json
}

output "tfstate_bucket" {
  value = aws_s3_bucket.tfstate.bucket
}

output "producer_roles" {
  value = { for k, r in aws_iam_role.producer : k => r.arn }
}

output "analyst_roles" {
  value = { for k, r in aws_iam_role.analyst : k => r.arn }
}
