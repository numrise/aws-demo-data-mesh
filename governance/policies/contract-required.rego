# Checks data product descriptors against their contracts.
# Input: `conftest test --combine` over every data-product.yaml and contract,
# so input is a list of {path, contents}.
package datamesh.contract

import rego.v1

norm(p) := trim_prefix(p, "./")

products contains f if {
	some f in input
	f.contents.kind == "DataProduct"
}

file(path) := f.contents if {
	some f in input
	norm(f.path) == path
}

ports contains [p, port] if {
	some p in products
	some port in p.contents.spec.outputPorts
}

contract_path(p, port) := sprintf("domains/%s/%s", [p.contents.metadata.domain, port.contract])

# Descriptor lives in its own domain's folder
deny contains msg if {
	some p in products
	expected := sprintf("domains/%s/data-product.yaml", [p.contents.metadata.domain])
	norm(p.path) != expected
	msg := sprintf("[ownership] %s declares domain %q but should live at %s", [p.path, p.contents.metadata.domain, expected])
}

# Mandatory descriptor fields
required_fields := [
	["metadata", "owner"],
	["spec", "description"],
	["spec", "slo"],
	["spec", "classifications"],
	["spec", "access", "mode"],
]

deny contains msg if {
	some p in products
	some field in required_fields
	object.get(p.contents, field, null) == null
	msg := sprintf("[descriptor] %s: missing %s", [p.path, concat(".", field)])
}

# Every output port has a contract
deny contains msg if {
	some [p, port] in ports
	not port.contract
	msg := sprintf("[contract] %s: output port %q has no contract", [p.path, port.name])
}

deny contains msg if {
	some [p, port] in ports
	port.contract
	not file(contract_path(p, port))
	msg := sprintf("[contract] %s: output port %q references %s, which does not exist", [p.path, port.name, contract_path(p, port)])
}

# The contract belongs to this domain and product
deny contains msg if {
	some [p, port] in ports
	c := file(contract_path(p, port))
	prefix := sprintf("%s-%s-v", [p.contents.metadata.domain, p.contents.metadata.name])
	not startswith(c.id, prefix)
	msg := sprintf("[contract] %s: contract id %q should start with %q", [contract_path(p, port), c.id, prefix])
}

deny contains msg if {
	some [p, port] in ports
	c := file(contract_path(p, port))
	c.info.owner != p.contents.metadata.owner
	msg := sprintf("[contract] %s: contract owner %q differs from data product owner %q", [contract_path(p, port), c.info.owner, p.contents.metadata.owner])
}

# The contract describes this port's location
deny contains msg if {
	some [p, port] in ports
	c := file(contract_path(p, port))
	locations := {s.location | some s in c.servers}
	not port.location in locations
	msg := sprintf("[contract] %s: port %q location %s is not a server of the contract", [p.path, port.name, port.location])
}

# The port location ends with curated/<model>/ and that model is in the contract
port_model(port) := m if {
	parts := split(trim_suffix(port.location, "/"), "/")
	m := parts[count(parts) - 1]
}

deny contains msg if {
	some [p, port] in ports
	not regex.match(`^s3://[a-z0-9-]+/curated/[a-z_-]+/$`, port.location)
	msg := sprintf("[contract] %s: port %q location must be s3://<bucket>/curated/<model>/", [p.path, port.name])
}

deny contains msg if {
	some [p, port] in ports
	c := file(contract_path(p, port))
	not c.models[port_model(port)]
	msg := sprintf("[contract] %s: no model %q in %s", [p.path, port_model(port), contract_path(p, port)])
}

deny contains msg if {
	some [p, port] in ports
	c := file(contract_path(p, port))
	some key in object.get(port, "partitionBy", [])
	not c.models[port_model(port)].fields[key]
	msg := sprintf("[contract] %s: partition key %q is not a field of model %q", [p.path, key, port_model(port)])
}

# Confidential data needs explicit approval of each consumer
deny contains msg if {
	some p in products
	"confidential" in p.contents.spec.classifications
	p.contents.spec.access.mode != "approval-required"
	msg := sprintf("[access] %s: confidential data products must use access.mode: approval-required", [p.path])
}
