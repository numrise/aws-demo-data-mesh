package datamesh.encryption

import data.datamesh.lib
import rego.v1

kms_algorithms := {"aws:kms", "aws:kms:dsse"}

kms_encrypted(bucket) if {
	some sse in lib.attached("aws_s3_bucket_server_side_encryption_configuration", bucket)
	some rule in sse.change.after.rule
	some by_default in rule.apply_server_side_encryption_by_default
	by_default.sse_algorithm in kms_algorithms
}

deny contains msg if {
	some r in lib.managed_buckets
	not kms_encrypted(r)
	msg := sprintf(
		"[encryption] %s: bucket %q has no SSE-KMS configuration (aws_s3_bucket_server_side_encryption_configuration with aws:kms)",
		[r.address, lib.bucket_name(r)],
	)
}
