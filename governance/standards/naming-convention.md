# Naming convention

Owned by the governance guild. Checked in CI by
[`policies/naming.rego`](../policies/naming.rego) and
[`policies/contract-required.rego`](../policies/contract-required.rego).

| Object | Pattern | Example |
|---|---|---|
| Domain | lowercase letters | `sales` |
| Data product | lowercase letters and hyphens | `orders` |
| Data product bucket | `<env>-<domain>-<product>-dp`, where `env` is `dev` or `prod` | `dev-sales-orders-dp` |
| Data product bucket on AWS | the same, plus the account regional namespace suffix `-<account>-<region>-an` | `dev-sales-orders-dp-111122223333-eu-west-1-an` |
| Platform bucket (not a data product) | `<env>-platform-<purpose>` (plus the suffix on AWS) | `dev-platform-tfstate` |
| Output port access point | `<env>-<domain>-<product>-dp-curated` | `dev-sales-orders-dp-curated` |
| Output port | `<product>-<zone>` | `orders-curated` |
| Output port location | `s3://<bucket>/curated/<model>/`, with the logical bucket name | `s3://dev-sales-orders-dp/curated/orders/` |
| Contract file | `contracts/<product>-v<major>.yaml` | `contracts/orders-v1.yaml` |
| Contract id | `<domain>-<product>-v<major>` | `sales-orders-v1` |
| Catalog database | `data_mesh_<env>` | `data_mesh_dev` |
| Catalog table | `<domain>_<model>` | `sales_orders` |
| Producer IAM role | `<domain>-data-producer` | `sales-data-producer` |
| Analyst IAM role | `<domain>-analyst` | `logistics-analyst` |

## Bucket prefixes

| Prefix | Meaning | Retention |
|---|---|---|
| `raw/` | Staging, internal to the domain | 30 days |
| `curated/` | The output port, covered by a contract | Kept; older versions expire after 90 days |

## Contract versions

A breaking change (a column removed or renamed, a type narrowed, an enum
value removed) means a new major version: a new contract file
(`orders-v2.yaml`), a new output port, and the old one kept for a deprecation
period announced to subscribers.
