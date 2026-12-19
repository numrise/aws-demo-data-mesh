# data-product-bucket: the platform team's "product".
# A domain calls this module and gets an S3 output port that meets the
# security baseline by construction. Domains cannot switch the controls off.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}

locals {
  product_ref = "${var.domain}/${var.data_product}"
  account_id  = data.aws_caller_identity.current.account_id
  partition   = data.aws_partition.current.partition
  region      = data.aws_region.current.region

  features = {
    access_points = var.platform_profile != "localstack"
    catalog       = var.platform_profile != "localstack"
    # Real AWS only: S3 bucket names are global, so the bucket goes in the
    # account regional namespace. No other account can take the name.
    account_regional = var.platform_profile == "aws"
  }

  # Logical name, used in descriptors, contracts and policies.
  base_name = "${var.environment}-${var.domain}-${var.data_product}-dp"
  # Physical name: <base>-<account>-<region>-an on AWS, <base> on LocalStack.
  bucket_name = (
    local.features.account_regional
    ? "${local.base_name}-${local.account_id}-${local.region}-an"
    : local.base_name
  )
  # Access point names are per account and Region (50 characters at most).
  access_point_name = "${local.base_name}-curated"

  standard_tags = {
    "data-mesh:domain"       = var.domain
    "data-mesh:data-product" = var.data_product
    "data-mesh:environment"  = var.environment
    "data-mesh:owner"        = var.owner
    "data-mesh:cost-center"  = var.cost_center
    "data-mesh:managed-by"   = "terraform"
  }

  # Consumers ask for access with a subscription file in their own folder.
  # The producer's Terraform picks it up on the next apply, so the consumer's
  # pull request never touches the producer's folder.
  repo_root = coalesce(var.repo_root, abspath("${path.module}/../../.."))
  subscription_files = setunion(
    fileset(local.repo_root, "domains/*/subscriptions/*.yaml"),
    fileset(local.repo_root, "consumers/*/subscriptions/*.yaml"),
  )
  subscriptions = [
    for f in local.subscription_files : yamldecode(file("${local.repo_root}/${f}"))
  ]
  matching_subscriptions = [
    for s in local.subscriptions : s if try(s.spec.dataProduct, "") == local.product_ref
  ]
  subscriber_principals = distinct(flatten([
    for s in local.matching_subscriptions : [
      for role in s.spec.principals : "arn:${local.partition}:iam::${local.account_id}:role/${role}"
    ]
  ]))
  read_principals = distinct(concat(var.read_principals, local.subscriber_principals))
}

resource "aws_s3_bucket" "dp" {
  bucket           = local.bucket_name
  bucket_namespace = local.features.account_regional ? "account-regional" : null
  force_destroy    = var.force_destroy
  tags             = local.standard_tags
}

resource "aws_s3_bucket_versioning" "dp" {
  bucket = aws_s3_bucket.dp.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "dp" {
  bucket = aws_s3_bucket.dp.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "dp" {
  bucket                  = aws_s3_bucket.dp.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "dp" {
  bucket = aws_s3_bucket.dp.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Retention: raw/ is a staging area, curated/ is the contract-backed port.
resource "aws_s3_bucket_lifecycle_configuration" "dp" {
  bucket = aws_s3_bucket.dp.id

  rule {
    id     = "expire-raw"
    status = "Enabled"
    filter {
      prefix = "raw/"
    }
    expiration {
      days = 30
    }
  }

  rule {
    id     = "expire-noncurrent-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
}

# One access point per output port, so consumer access is managed apart from
# the bucket itself.
resource "aws_s3_access_point" "curated" {
  count  = local.features.access_points ? 1 : 0
  bucket = aws_s3_bucket.dp.id
  name   = local.access_point_name
  policy = length(local.read_principals) > 0 ? data.aws_iam_policy_document.access_point.json : null

  public_access_block_configuration {
    block_public_acls       = true
    block_public_policy     = true
    ignore_public_acls      = true
    restrict_public_buckets = true
  }
}

locals {
  access_point_arn = "arn:${local.partition}:s3:${local.region}:${local.account_id}:accesspoint/${local.access_point_name}"

  # Where readers (Athena, Glue tables) find curated data. With access points,
  # the access point alias, so every read goes through the access point policy
  # that subscriptions fill. Without them, the bucket itself.
  read_root = (
    local.features.access_points
    ? "s3://${aws_s3_access_point.curated[0].alias}"
    : "s3://${aws_s3_bucket.dp.bucket}"
  )
}

data "aws_iam_policy_document" "access_point" {
  dynamic "statement" {
    for_each = length(local.read_principals) > 0 ? [1] : []
    content {
      sid       = "AllowSubscribedConsumersToReadCurated"
      effect    = "Allow"
      actions   = ["s3:GetObject"]
      resources = ["${local.access_point_arn}/object/curated/*"]
      principals {
        type        = "AWS"
        identifiers = local.read_principals
      }
    }
  }
  dynamic "statement" {
    for_each = length(local.read_principals) > 0 ? [1] : []
    content {
      sid       = "AllowSubscribedConsumersToListCurated"
      effect    = "Allow"
      actions   = ["s3:ListBucket"]
      resources = [local.access_point_arn]
      principals {
        type        = "AWS"
        identifiers = local.read_principals
      }
      condition {
        test     = "StringLike"
        variable = "s3:prefix"
        values   = ["curated/*"]
      }
    }
  }
}

# Bucket policy: TLS only. With access points, the bucket hands access
# control to the access points of this account. Without them (LocalStack
# community), consumer grants go on the bucket itself, limited to curated/.
data "aws_iam_policy_document" "bucket" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.dp.arn, "${aws_s3_bucket.dp.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }

  dynamic "statement" {
    for_each = local.features.access_points ? [1] : []
    content {
      sid       = "DelegateToAccessPoints"
      effect    = "Allow"
      actions   = ["s3:GetObject", "s3:ListBucket"]
      resources = [aws_s3_bucket.dp.arn, "${aws_s3_bucket.dp.arn}/*"]
      principals {
        type        = "AWS"
        identifiers = ["*"]
      }
      condition {
        test     = "StringEquals"
        variable = "s3:DataAccessPointAccount"
        values   = [local.account_id]
      }
    }
  }

  dynamic "statement" {
    for_each = !local.features.access_points && length(local.read_principals) > 0 ? [1] : []
    content {
      sid       = "AllowSubscribedConsumersToReadCurated"
      effect    = "Allow"
      actions   = ["s3:GetObject"]
      resources = ["${aws_s3_bucket.dp.arn}/curated/*"]
      principals {
        type        = "AWS"
        identifiers = local.read_principals
      }
    }
  }
}

resource "aws_s3_bucket_policy" "dp" {
  bucket = aws_s3_bucket.dp.id
  policy = data.aws_iam_policy_document.bucket.json

  depends_on = [aws_s3_bucket_public_access_block.dp]
}

# Catalog: every model in the contract becomes a Glue table in the shared
# database, named <domain>_<model>. The contract is the only source of the
# schema.
locals {
  contract         = var.contract_file == null ? null : yamldecode(file(var.contract_file))
  models           = local.contract == null ? {} : local.contract.models
  catalog_database = "data_mesh_${var.environment}"

  # Contract types to Glue/Athena types.
  glue_type = {
    string    = "string"
    text      = "string"
    date      = "date"
    timestamp = "timestamp"
    boolean   = "boolean"
    integer   = "int"
    int       = "int"
    long      = "bigint"
    bigint    = "bigint"
    double    = "double"
    float     = "float"
  }
}

resource "aws_glue_catalog_table" "model" {
  for_each = local.features.catalog ? local.models : {}

  name          = "${var.domain}_${replace(each.key, "-", "_")}"
  database_name = local.catalog_database
  description   = try(each.value.description, null)
  table_type    = "EXTERNAL_TABLE"

  # Partition projection: Athena works out date partitions from the S3
  # layout, so no crawler and no MSCK REPAIR are needed.
  parameters = merge(
    {
      "classification"             = "parquet"
      "EXTERNAL"                   = "TRUE"
      "data-mesh:contract-id"      = local.contract.id
      "data-mesh:contract-version" = local.contract.info.version
      "data-mesh:owner"            = var.owner
    },
    length(lookup(var.partition_keys, each.key, [])) == 0 ? {} : merge(
      {
        "projection.enabled"        = "true"
        "storage.location.template" = "${local.read_root}/curated/${each.key}/${join("/", [for k in var.partition_keys[each.key] : "${k}=$${${k}}"])}"
      },
      merge([
        for k in var.partition_keys[each.key] : {
          "projection.${k}.type"          = "date"
          "projection.${k}.format"        = "yyyy-MM-dd"
          "projection.${k}.range"         = "2020-01-01,NOW"
          "projection.${k}.interval"      = "1"
          "projection.${k}.interval.unit" = "DAYS"
        }
      ]...)
    )
  )

  dynamic "partition_keys" {
    for_each = lookup(var.partition_keys, each.key, [])
    content {
      name = partition_keys.value
      type = local.glue_type[each.value.fields[partition_keys.value].type]
    }
  }

  storage_descriptor {
    location      = "${local.read_root}/curated/${each.key}/"
    input_format  = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetOutputFormat"

    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.ql.io.parquet.serde.ParquetHiveSerDe"
    }

    dynamic "columns" {
      for_each = {
        for name, f in each.value.fields : name => f
        if !contains(lookup(var.partition_keys, each.key, []), name)
      }
      content {
        name    = columns.key
        comment = try(columns.value.description, null)
        type = (
          columns.value.type == "decimal"
          ? "decimal(${columns.value.precision},${columns.value.scale})"
          : local.glue_type[columns.value.type]
        )
      }
    }
  }
}
