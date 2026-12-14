package datamesh.naming

import data.datamesh.lib
import rego.v1

bucket_pattern := `^(dev|prod)-[a-z]+-[a-z][a-z-]*-dp$`

deny contains msg if {
	some r in lib.managed_buckets
	name := lib.bucket_name(r)
	not regex.match(bucket_pattern, name)
	msg := sprintf(
		"[naming] %s: bucket name %q does not follow <env>-<domain>-<product>-dp (see governance/standards/naming-convention.md)",
		[r.address, name],
	)
}
