package datamesh.naming

import data.datamesh.lib
import rego.v1

# <env>-<domain>-<product>-dp, plus on real AWS the account regional
# namespace suffix -<account>-<region>-an added by the platform module.
bucket_pattern := `^(dev|prod)-[a-z]+-[a-z][a-z-]*-dp(-[0-9]{12}-[a-z]{2}(-[a-z]+)+-[0-9]-an)?$`

deny contains msg if {
	some r in lib.managed_buckets
	name := lib.bucket_name(r)
	not regex.match(bucket_pattern, name)
	msg := sprintf(
		"[naming] %s: bucket name %q does not follow <env>-<domain>-<product>-dp[-<account>-<region>-an] (see governance/standards/naming-convention.md)",
		[r.address, name],
	)
}
