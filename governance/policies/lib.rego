# Shared helpers for policies that read a Terraform plan
# (`terraform show -json tfplan`).
package datamesh.lib

import rego.v1

# S3 buckets this plan creates or changes.
managed_buckets contains r if {
	some r in input.resource_changes
	r.type == "aws_s3_bucket"
	some action in r.change.actions
	action in {"create", "update"}
}

module_of(rc) := object.get(rc, "module_address", "")

# Resources declared in the configuration of the module holding rc
# (root module, or one level of module call).
module_config_resources("") := object.get(input.configuration.root_module, "resources", [])

module_config_resources(mod) := resources if {
	startswith(mod, "module.")
	call := substring(mod, count("module."), -1)
	resources := object.get(input.configuration.root_module.module_calls[call].module, "resources", [])
}

config_of(rc) := c if {
	some c in module_config_resources(module_of(rc))
	c.address == sprintf("%s.%s", [rc.type, rc.name])
}

# True if resource change `rc` targets bucket change `bucket`
# through its `bucket = aws_s3_bucket.<name>.id` argument.
targets_bucket(rc, bucket) if {
	module_of(rc) == module_of(bucket)
	some ref in config_of(rc).expressions.bucket.references
	ref == sprintf("%s.%s", [bucket.type, bucket.name])
}

# Resources of type `t` in the plan that configure `bucket`.
attached(t, bucket) := [rc |
	some rc in input.resource_changes
	rc.type == t
	not "delete" in rc.change.actions
	targets_bucket(rc, bucket)
]

bucket_name(rc) := name if {
	name := rc.change.after.bucket
	is_string(name)
} else := "<unknown at plan time>"
