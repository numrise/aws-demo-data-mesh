# Domains create data product buckets through the platform module only.
# A raw aws_s3_bucket in a domain's Terraform skips the platform's guarantees.
package datamesh.platform_module

import data.datamesh.lib
import rego.v1

module_source_pattern := `(^|/)platform/modules/data-product-bucket(\?ref=[^/]+)?$`

from_platform_module(r) if {
	mod := lib.module_of(r)
	startswith(mod, "module.")
	call := substring(mod, count("module."), -1)
	source := input.configuration.root_module.module_calls[call].source
	regex.match(module_source_pattern, source)
}

deny contains msg if {
	some r in lib.managed_buckets
	not from_platform_module(r)
	msg := sprintf(
		"[platform-module] %s: data product buckets must be created with platform/modules/data-product-bucket, not a raw aws_s3_bucket",
		[r.address],
	)
}
