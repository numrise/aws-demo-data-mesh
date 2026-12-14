package datamesh.public_access

import data.datamesh.lib
import rego.v1

flags := ["block_public_acls", "block_public_policy", "ignore_public_acls", "restrict_public_buckets"]

fully_blocked(bucket) if {
	some pab in lib.attached("aws_s3_bucket_public_access_block", bucket)
	every f in flags {
		pab.change.after[f] == true
	}
}

deny contains msg if {
	some r in lib.managed_buckets
	not fully_blocked(r)
	msg := sprintf(
		"[public-access] %s: bucket %q must have an aws_s3_bucket_public_access_block with all four flags true",
		[r.address, lib.bucket_name(r)],
	)
}
