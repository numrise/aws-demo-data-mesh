package datamesh.plan_test

import data.datamesh.encryption
import data.datamesh.naming
import data.datamesh.platform_module
import data.datamesh.public_access
import data.datamesh.tagging
import rego.v1

# A plan as the platform module produces it.
good_tags := {
	"data-mesh:domain": "sales",
	"data-mesh:data-product": "orders",
	"data-mesh:owner": "sales-data-team@example.com",
	"data-mesh:cost-center": "CC-1042",
}

ref(r) := {"bucket": {"references": [sprintf("aws_s3_bucket.%s.id", [r]), sprintf("aws_s3_bucket.%s", [r])]}}

compliant := {
	"resource_changes": [
		{
			"address": "module.orders_dp.aws_s3_bucket.dp", "module_address": "module.orders_dp",
			"type": "aws_s3_bucket", "name": "dp",
			"change": {"actions": ["create"], "after": {"bucket": "dev-sales-orders-dp", "tags": good_tags}},
		},
		{
			"address": "module.orders_dp.aws_s3_bucket_server_side_encryption_configuration.dp",
			"module_address": "module.orders_dp",
			"type": "aws_s3_bucket_server_side_encryption_configuration", "name": "dp",
			"change": {"actions": ["create"], "after": {"rule": [{"apply_server_side_encryption_by_default": [{"sse_algorithm": "aws:kms"}]}]}},
		},
		{
			"address": "module.orders_dp.aws_s3_bucket_public_access_block.dp",
			"module_address": "module.orders_dp",
			"type": "aws_s3_bucket_public_access_block", "name": "dp",
			"change": {"actions": ["create"], "after": {
				"block_public_acls": true, "block_public_policy": true,
				"ignore_public_acls": true, "restrict_public_buckets": true,
			}},
		},
	],
	"configuration": {"root_module": {"module_calls": {"orders_dp": {
		"source": "../../../platform/modules/data-product-bucket",
		"module": {"resources": [
			{"address": "aws_s3_bucket.dp"},
			{"address": "aws_s3_bucket_server_side_encryption_configuration.dp", "expressions": ref("dp")},
			{"address": "aws_s3_bucket_public_access_block.dp", "expressions": ref("dp")},
		]},
	}}}},
}

# A raw bucket at the root: bad name, no tags, AES256, no public access block.
rogue := {
	"resource_changes": [
		{
			"address": "aws_s3_bucket.exports", "type": "aws_s3_bucket", "name": "exports",
			"change": {"actions": ["create"], "after": {"bucket": "marketing-campaign-exports", "tags": null}},
		},
		{
			"address": "aws_s3_bucket_server_side_encryption_configuration.exports",
			"type": "aws_s3_bucket_server_side_encryption_configuration", "name": "exports",
			"change": {"actions": ["create"], "after": {"rule": [{"apply_server_side_encryption_by_default": [{"sse_algorithm": "AES256"}]}]}},
		},
	],
	"configuration": {"root_module": {"resources": [
		{"address": "aws_s3_bucket.exports"},
		{"address": "aws_s3_bucket_server_side_encryption_configuration.exports", "expressions": ref("exports")},
	]}},
}

test_compliant_plan_passes if {
	count(naming.deny) == 0 with input as compliant
	count(tagging.deny) == 0 with input as compliant
	count(encryption.deny) == 0 with input as compliant
	count(public_access.deny) == 0 with input as compliant
	count(platform_module.deny) == 0 with input as compliant
}

test_rogue_bucket_name_denied if {
	count(naming.deny) == 1 with input as rogue
}

test_rogue_missing_tags_denied if {
	some msg in tagging.deny with input as rogue
	contains(msg, "data-mesh:owner")
}

test_rogue_aes256_denied if {
	count(encryption.deny) == 1 with input as rogue
}

test_rogue_no_public_access_block_denied if {
	count(public_access.deny) == 1 with input as rogue
}

test_rogue_raw_bucket_denied if {
	count(platform_module.deny) == 1 with input as rogue
}

test_owner_tag_must_be_email if {
	bad := json.patch(compliant, [{
		"op": "replace",
		"path": "/resource_changes/0/change/after/tags/data-mesh:owner",
		"value": "bob",
	}])
	count(tagging.deny) == 1 with input as bad
}

test_tags_from_default_tags_count if {
	via_default := json.patch(compliant, [
		{"op": "replace", "path": "/resource_changes/0/change/after/tags", "value": {}},
		{"op": "add", "path": "/resource_changes/0/change/after/tags_all", "value": good_tags},
	])
	count(tagging.deny) == 0 with input as via_default
}

test_deleted_buckets_ignored if {
	deleting := json.patch(rogue, [{"op": "replace", "path": "/resource_changes/0/change/actions", "value": ["delete"]}])
	count(naming.deny) == 0 with input as deleting
}

# On real AWS the module adds the account regional namespace suffix.
test_naming_accepts_account_regional_suffix if {
	aws_plan := json.patch(compliant, [{
		"op": "replace", "path": "/resource_changes/0/change/after/bucket",
		"value": "dev-sales-orders-dp-111122223333-eu-west-1-an",
	}])
	count(naming.deny) == 0 with input as aws_plan
}

test_naming_rejects_a_foreign_suffix if {
	bad := json.patch(compliant, [{
		"op": "replace", "path": "/resource_changes/0/change/after/bucket",
		"value": "dev-sales-orders-dp-copy",
	}])
	count(naming.deny) == 1 with input as bad
}
