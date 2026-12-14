# Checks consumer subscriptions.
# Input: `conftest test --combine` over descriptors and subscriptions.
package datamesh.subscription

import rego.v1

norm(p) := trim_prefix(p, "./")

subscriptions contains f if {
	some f in input
	f.contents.kind == "Subscription"
}

product(ref) := f.contents if {
	some f in input
	f.contents.kind == "DataProduct"
	sprintf("%s/%s", [f.contents.metadata.domain, f.contents.metadata.name]) == ref
}

# A team subscribes from its own folder
deny contains msg if {
	some s in subscriptions
	consumer := s.contents.metadata.consumer
	not regex.match(sprintf(`^(domains|consumers)/%s/subscriptions/[^/]+\.yaml$`, [consumer]), norm(s.path))
	msg := sprintf("[subscription] %s: consumer %q must subscribe from its own folder", [s.path, consumer])
}

deny contains msg if {
	some s in subscriptions
	count(trim_space(object.get(s.contents.spec, "purpose", ""))) == 0
	msg := sprintf("[subscription] %s: a purpose is required", [s.path])
}

deny contains msg if {
	some s in subscriptions
	not product(s.contents.spec.dataProduct)
	msg := sprintf("[subscription] %s: data product %q does not exist", [s.path, s.contents.spec.dataProduct])
}

deny contains msg if {
	some s in subscriptions
	p := product(s.contents.spec.dataProduct)
	names := {port.name | some port in p.spec.outputPorts}
	not s.contents.spec.outputPort in names
	msg := sprintf("[subscription] %s: %q has no output port %q", [s.path, s.contents.spec.dataProduct, s.contents.spec.outputPort])
}

# A team can only grant access to its own roles
deny contains msg if {
	some s in subscriptions
	consumer := s.contents.metadata.consumer
	some role in s.contents.spec.principals
	not regex.match(sprintf(`^%s-(data-producer|analyst)$`, [consumer]), role)
	msg := sprintf("[subscription] %s: role %q is not one of %s's roles (%s-data-producer, %s-analyst)", [s.path, role, consumer, consumer, consumer])
}

# Products that need approval list their approved consumers
deny contains msg if {
	some s in subscriptions
	p := product(s.contents.spec.dataProduct)
	p.spec.access.mode == "approval-required"
	not s.contents.metadata.consumer in object.get(p.spec.access, "approvedConsumers", [])
	msg := sprintf(
		"[subscription] %s: %q needs approval; ask %s to add %q to access.approvedConsumers",
		[s.path, s.contents.spec.dataProduct, p.metadata.owner, s.contents.metadata.consumer],
	)
}
