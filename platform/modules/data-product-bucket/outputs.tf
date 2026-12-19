output "bucket_name" {
  value = aws_s3_bucket.dp.bucket
}

output "bucket_arn" {
  value = aws_s3_bucket.dp.arn
}

output "curated_uri" {
  value = "s3://${aws_s3_bucket.dp.bucket}/curated/"
}

output "logical_bucket_name" {
  description = "Name used in descriptors and contracts. Equals bucket_name except on AWS, where bucket_name adds -<account>-<region>-an."
  value       = local.base_name
}

output "curated_access_point_alias" {
  description = "Alias of the curated access point (usable wherever a bucket name is), or null without access points."
  value       = try(aws_s3_access_point.curated[0].alias, null)
}

output "curated_access_point" {
  description = "ARN of the curated access point, or null when the profile has no access points."
  value       = try(aws_s3_access_point.curated[0].arn, null)
}

output "read_principals" {
  description = "Roles allowed to read curated/, from subscriptions and read_principals."
  value       = local.read_principals
}

output "catalog_tables" {
  value = [for t in aws_glue_catalog_table.model : "${t.database_name}.${t.name}"]
}
