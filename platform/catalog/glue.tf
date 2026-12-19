# Shared catalog: one Glue database per environment. Each data product
# registers its own tables in it (see the data-product-bucket module), so the
# platform never has to know which products exist.
# Also an Athena workgroup for cross-domain consumers.

resource "aws_glue_catalog_database" "data_mesh" {
  name        = "data_mesh_${var.environment}"
  description = "Data mesh catalog: one table per data product model, named <domain>_<model>."
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  # Real AWS: account regional namespace, as for every bucket of the mesh.
  on_aws        = var.aws_endpoint == null
  bucket_suffix = local.on_aws ? "-${data.aws_caller_identity.current.account_id}-${data.aws_region.current.region}-an" : ""
}

resource "aws_s3_bucket" "athena_results" {
  bucket           = "${var.environment}-platform-athena-results${local.bucket_suffix}"
  bucket_namespace = local.on_aws ? "account-regional" : null
  force_destroy    = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "athena_results" {
  bucket = aws_s3_bucket.athena_results.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "athena_results" {
  bucket                  = aws_s3_bucket.athena_results.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "athena_results" {
  bucket = aws_s3_bucket.athena_results.id
  rule {
    id     = "expire-results"
    status = "Enabled"
    filter {}
    expiration {
      days = 7
    }
  }
}

resource "aws_athena_workgroup" "data_mesh" {
  name          = "data-mesh-${var.environment}"
  force_destroy = true

  configuration {
    enforce_workgroup_configuration = true
    result_configuration {
      output_location = "s3://${aws_s3_bucket.athena_results.bucket}/results/"
      # SSE_KMS would need a customer managed key (Athena requires KmsKey).
      # The results bucket still encrypts with SSE-KMS by default.
      encryption_configuration {
        encryption_option = "SSE_S3"
      }
    }
  }
}

output "catalog_database" {
  value = aws_glue_catalog_database.data_mesh.name
}

output "athena_results_bucket" {
  value = aws_s3_bucket.athena_results.bucket
}

output "athena_workgroup" {
  value = aws_athena_workgroup.data_mesh.name
}
