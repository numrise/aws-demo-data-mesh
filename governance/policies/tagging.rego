package datamesh.tagging

import data.datamesh.lib
import rego.v1

required_tags := [
	"data-mesh:domain",
	"data-mesh:data-product",
	"data-mesh:owner",
	"data-mesh:cost-center",
]

tag(after, key) := v if {
	v := after.tags[key]
	v != ""
} else := v if {
	v := after.tags_all[key]
	v != ""
}

deny contains msg if {
	some r in lib.managed_buckets
	missing := [t | some t in required_tags; not tag(r.change.after, t)]
	count(missing) > 0
	msg := sprintf("[tagging] %s: S3 bucket is missing mandatory tags %v", [r.address, missing])
}

deny contains msg if {
	some r in lib.managed_buckets
	owner := tag(r.change.after, "data-mesh:owner")
	not regex.match(`^[^@\s]+@[^@\s]+$`, owner)
	msg := sprintf("[tagging] %s: data-mesh:owner must be a team email, got %q", [r.address, owner])
}
