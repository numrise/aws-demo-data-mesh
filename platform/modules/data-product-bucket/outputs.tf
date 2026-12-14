output "bucket_name" {
  value = aws_s3_bucket.dp.bucket
}

output "bucket_arn" {
  value = aws_s3_bucket.dp.arn
}

output "curated_uri" {
  value = "s3://${aws_s3_bucket.dp.bucket}/curated/"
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
