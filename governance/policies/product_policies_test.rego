package datamesh.product_test

import data.datamesh.contract
import data.datamesh.subscription
import rego.v1

orders := {
	"path": "domains/sales/data-product.yaml",
	"contents": {
		"kind": "DataProduct",
		"metadata": {"name": "orders", "domain": "sales", "owner": "sales@example.com"},
		"spec": {
			"description": "Orders",
			"slo": {"freshness": "1h"},
			"classifications": ["internal"],
			"access": {"mode": "self-service"},
			"outputPorts": [{
				"name": "orders-curated",
				"location": "s3://dev-sales-orders-dp/curated/orders/",
				"partitionBy": ["order_date"],
				"contract": "contracts/orders-v1.yaml",
			}],
		},
	},
}

orders_contract := {
	"path": "domains/sales/contracts/orders-v1.yaml",
	"contents": {
		"id": "sales-orders-v1",
		"info": {"owner": "sales@example.com"},
		"servers": {"dev": {"location": "s3://dev-sales-orders-dp/curated/orders/"}},
		"models": {"orders": {"fields": {"order_id": {}, "order_date": {}}}},
	},
}

revenue := {
	"path": "domains/finance/data-product.yaml",
	"contents": {
		"kind": "DataProduct",
		"metadata": {"name": "revenue", "domain": "finance", "owner": "finance@example.com"},
		"spec": {
			"access": {"mode": "approval-required", "approvedConsumers": ["analytics"]},
			"outputPorts": [{"name": "revenue-curated"}],
		},
	},
}

sub(consumer, product, port, roles, path) := {
	"path": path,
	"contents": {
		"kind": "Subscription",
		"metadata": {"consumer": consumer},
		"spec": {"dataProduct": product, "outputPort": port, "principals": roles, "purpose": "test"},
	},
}

test_valid_product_passes if {
	count(contract.deny) == 0 with input as [orders, orders_contract]
}

test_missing_contract_file_denied if {
	some msg in contract.deny with input as [orders]
	contains(msg, "does not exist")
}

test_port_without_contract_denied if {
	no_contract := json.remove(orders, ["contents/spec/outputPorts/0/contract"])
	some msg in contract.deny with input as [no_contract]
	contains(msg, "has no contract")
}

test_descriptor_in_wrong_folder_denied if {
	moved := json.patch(orders, [{"op": "replace", "path": "/path", "value": "domains/logistics/data-product.yaml"}])
	some msg in contract.deny with input as [moved, orders_contract]
	contains(msg, "[ownership]")
}

test_location_mismatch_denied if {
	other := json.patch(orders_contract, [{"op": "replace", "path": "/contents/servers/dev/location", "value": "s3://elsewhere/curated/orders/"}])
	some msg in contract.deny with input as [orders, other]
	contains(msg, "is not a server of the contract")
}

test_unknown_partition_key_denied if {
	no_date := json.remove(orders_contract, ["contents/models/orders/fields/order_date"])
	some msg in contract.deny with input as [orders, no_date]
	contains(msg, "partition key")
}

test_confidential_needs_approval if {
	conf := json.patch(orders, [{"op": "replace", "path": "/contents/spec/classifications", "value": ["confidential"]}])
	some msg in contract.deny with input as [conf, orders_contract]
	contains(msg, "approval-required")
}

test_self_service_subscription_passes if {
	s := sub("logistics", "sales/orders", "orders-curated", ["logistics-analyst"], "domains/logistics/subscriptions/x.yaml")
	count(subscription.deny) == 0 with input as [orders, s]
}

test_unknown_product_denied if {
	s := sub("logistics", "sales/nope", "orders-curated", ["logistics-analyst"], "domains/logistics/subscriptions/x.yaml")
	some msg in subscription.deny with input as [orders, s]
	contains(msg, "does not exist")
}

test_other_teams_role_denied if {
	s := sub("logistics", "sales/orders", "orders-curated", ["sales-analyst"], "domains/logistics/subscriptions/x.yaml")
	some msg in subscription.deny with input as [orders, s]
	contains(msg, "is not one of logistics's roles")
}

test_subscription_from_other_folder_denied if {
	s := sub("logistics", "sales/orders", "orders-curated", ["logistics-analyst"], "domains/sales/subscriptions/x.yaml")
	some msg in subscription.deny with input as [orders, s]
	contains(msg, "own folder")
}

test_unapproved_consumer_denied if {
	s := sub("logistics", "finance/revenue", "revenue-curated", ["logistics-analyst"], "domains/logistics/subscriptions/x.yaml")
	some msg in subscription.deny with input as [revenue, s]
	contains(msg, "needs approval")
}

test_approved_consumer_passes if {
	s := sub("analytics", "finance/revenue", "revenue-curated", ["analytics-analyst"], "consumers/analytics/subscriptions/x.yaml")
	count(subscription.deny) == 0 with input as [revenue, s]
}

test_missing_slo_and_access_mode_denied if {
	bare := json.remove(orders, ["contents/spec/slo", "contents/spec/access"])
	denials := contract.deny with input as [bare, orders_contract]
	some m1 in denials
	contains(m1, "missing spec.slo")
	some m2 in denials
	contains(m2, "missing spec.access.mode")
}
