# Data mesh on AWS S3

This demo shows how S3 can underpin a data mesh, and how the four data mesh
principles become versioned code:

| Principle | In this repo |
|---|---|
| **Domain ownership** | Each domain (`sales`, `logistics`, `finance`) owns its folder under `domains/`: Terraform, contracts, jobs. [`CODEOWNERS`](.github/CODEOWNERS) enforces it. |
| **Data as a product** | Each domain publishes a data product: a descriptor ([`data-product.yaml`](domains/sales/data-product.yaml)), a contract ([`contracts/orders-v1.yaml`](domains/sales/contracts/orders-v1.yaml)) and an S3 output port (`s3://<bucket>/curated/<model>/`). |
| **Self-serve data platform** | The platform team ships a Terraform module, [`data-product-bucket`](platform/modules/data-product-bucket), and a Python SDK, [`datamesh_sdk`](platform/sdk/datamesh_sdk). A domain gets a compliant output port in about ten lines. |
| **Federated governance** | Rules are Rego policies and a JSON Schema under [`governance/`](governance), checked in CI on every pull request from every domain. |

S3 stores the data products' output ports. It is not a central data lake.
The Glue Data Catalog, S3 Access Points and IAM complete the setup.

## Documentation

Detailed documentation with diagrams is in [`doc/`](doc/README.md):
[concepts](doc/01-concepts.md), [code architecture](doc/02-code-architecture.md),
[the platform](doc/03-platform.md), [the data lake](doc/04-data-lake.md),
[governance](doc/05-governance.md) and the [end-to-end flow](doc/06-end-to-end.md).

## Repository layout

```
.
├── Makefile                     # the demo scenario, step by step
├── docker-compose.yaml          # LocalStack (S3, IAM, STS, KMS; + Glue, Athena with Pro)
├── platform/                    # ── PLATFORM TEAM ──
│   ├── modules/data-product-bucket/   # the platform's product: Terraform module + tests
│   ├── sdk/datamesh_sdk/              # publish() for producers, catalog()/read_table() for consumers
│   ├── catalog/glue.tf                # shared Glue database + Athena workgroup
│   └── bootstrap/main.tf              # Terraform state bucket, base IAM roles
├── governance/                  # ── FEDERATED GOVERNANCE ──
│   ├── standards/               # naming convention, security baseline, contract schema
│   ├── policies/*.rego          # rules checked in CI (with unit tests *_test.rego)
│   └── tools/validate_contracts.py
├── domains/                     # ── DOMAIN TEAMS ──
│   ├── sales/                   # publishes sales/orders
│   ├── logistics/               # publishes logistics/shipments, consumes sales/orders
│   └── finance/                 # publishes finance/revenue (confidential), consumes both
│       ├── data-product.yaml    #   descriptor: ports, SLOs, classification, access mode
│       ├── contracts/           #   data contracts (Data Contract Specification)
│       ├── subscriptions/       #   data products this domain consumes
│       ├── terraform/           #   ~10-line call to the platform module
│       └── jobs/                #   producer job
├── consumers/
│   └── cross-domain-analytics/  # ── CROSS-DOMAIN CONSUMER ── SQL queries, no data product of its own
├── examples/rogue-domain/       # a non-compliant "marketing" PR, for the governance step
└── .github/
    ├── CODEOWNERS
    └── workflows/               # platform-ci, domain-ci, governance-checks
```

**Golden rule:** a domain changes only `domains/<its-domain>/`. The platform
team changes only `platform/`, the governance guild only `governance/`.

## Prerequisites

- Docker
- Terraform ≥ 1.10
- [Conftest](https://www.conftest.dev/install/) ≥ 0.56
- Python ≥ 3.10

```bash
make install   # creates .venv with boto3, pandas, pyarrow, duckdb, jsonschema
make help      # lists every target
```

## Run it

```bash
make demo           # LocalStack → bootstrap → governance → deploy → publish → query
make demo-violation # a non-compliant PR that governance rejects
make down           # stop LocalStack (make clean also deletes local state)
```

No AWS account and no cost: everything runs on
[LocalStack](https://www.localstack.cloud/) 3.8 community.

### Platform profiles

LocalStack community has no Glue, Athena or S3 Access Points. The platform
module adapts through `PLATFORM_PROFILE`:

| | `localstack` (default) | `localstack-pro` | `aws` |
|---|---|---|---|
| Buckets, encryption, tags, lifecycle, policies | ✓ | ✓ | ✓ |
| Consumer grants | bucket policy on `curated/*` | access point | access point |
| Glue tables + Athena | – (DuckDB reads the ports instead) | ✓ | ✓ |
| Command | `make demo` | `LOCALSTACK_AUTH_TOKEN=… make demo PLATFORM_PROFILE=localstack-pro` | `make demo TARGET=aws` |

For a real account, set your AWS credentials, change `bucket` and `region` in
[`platform/bootstrap/backend.aws.hcl`](platform/bootstrap/backend.aws.hcl), then run
`make bootstrap catalog deploy-domains demo-data query TARGET=aws`.
Bucket names are global: change the `-dp` names if they are taken.

## Demo script

### 1. The platform publishes its module

Show [`platform/modules/data-product-bucket`](platform/modules/data-product-bucket/main.tf):
naming, tags, SSE-KMS, versioning, public access block, TLS only, lifecycle,
one access point per output port, one Glue table per contract model. None of
it can be turned off from the module's inputs.

```bash
make module-test   # 7 unit tests, AWS mocked
make up bootstrap  # LocalStack, state bucket, IAM roles
```

In a real setup the module is released with a git tag and domains pin
`?ref=module-v1.0.0`.

### 2. Sales opens a pull request

Three files in `domains/sales/`, nothing else:

- [`terraform/main.tf`](domains/sales/terraform/main.tf): the module call
- [`data-product.yaml`](domains/sales/data-product.yaml): ports, SLOs, classification, access mode
- [`contracts/orders-v1.yaml`](domains/sales/contracts/orders-v1.yaml): the schema and terms consumers rely on

```hcl
module "orders_dp" {
  source = "../../../platform/modules/data-product-bucket"

  domain         = "sales"
  data_product   = "orders"
  environment    = var.environment
  owner          = "sales-data-team@example.com"
  cost_center    = "CC-1042"
  contract_file  = "${path.module}/../contracts/orders-v1.yaml"
  partition_keys = { orders = ["order_date"] }

  platform_profile = var.platform_profile
}
```

### 3. CI checks it: all green

```bash
make govern
```

- `contracts`: every contract passes [`data-contract-schema.json`](governance/standards/data-contract-schema.json)
- `products`: descriptors, contracts and subscriptions agree with each other
- `plans`: each domain's Terraform plan passes the Rego policies

### 4. Merge and apply

```bash
make deploy-domains
aws --endpoint-url http://localhost:4566 s3api get-bucket-tagging    --bucket dev-sales-orders-dp
aws --endpoint-url http://localhost:4566 s3api get-bucket-encryption --bucket dev-sales-orders-dp
aws --endpoint-url http://localhost:4566 s3api get-bucket-policy     --bucket dev-sales-orders-dp
```

### 5. Sales publishes data

```bash
make demo-data
```

[`publish_orders.py`](domains/sales/jobs/publish_orders.py) calls the SDK's
`publish()`. It checks the data against the contract (required, unique,
enum, minimum), writes Parquet with the contract's types (`decimal(18,2)`,
`date`), and partitions by `order_date`. Data that breaks the contract is never
written.

### 6. Logistics consumes, without touching sales' folder

Logistics adds [`domains/logistics/subscriptions/sales-orders.yaml`](domains/logistics/subscriptions/sales-orders.yaml)
**in its own folder**. On its next apply, sales' module finds the subscription and grants
`logistics-data-producer` and `logistics-analyst` read access to `curated/`.
Sales' code does not change.

Governance checks that the subscription:

- targets an existing product and port
- comes from the consumer's own folder
- names only the consumer's own roles
- is approved, when the product is `approval-required` (see finance:
  confidential, only `cross-domain-analytics` is approved)

### 7. An analyst answers the business question

```bash
make query       # did free shipping raise the average basket?
make query-net   # did the offer pay for itself? (confidential finance data)
```

[`free_shipping_impact.sql`](consumers/cross-domain-analytics/athena_queries/free_shipping_impact.sql)
joins `sales_orders` and `logistics_shipments` by catalog name only. On AWS it runs on Athena
over the Glue tables the module registered. On LocalStack community the same
SQL runs on DuckDB, over the same output ports.

### 8. Governance says no

```bash
make demo-violation
```

[`examples/rogue-domain`](examples/rogue-domain) creates a raw
`aws_s3_bucket` named `marketing-campaign-exports`: no tags, AES256, no public
access block, a port without a contract, and a subscription to confidential
finance data using another team's role. Each problem is reported by name.
In CI, the pull request cannot be merged.

This is the clearest illustration of federated governance: the rules are
decided together, and enforced by code on everyone.

## Talking points

- **Autonomy:** a domain creates an S3 data product in ~10 lines, without a
  ticket to a central data team.
- **Standards by the platform:** encryption, versioning, public access block,
  tags, lifecycle are inherited, not configured case by case.
- **The contract is the interface:** consumers code against `orders-v1.yaml`,
  not against the bucket. The same contract drives the Glue schema, the
  Parquet types and the validation at publish time.
- **Executable governance:** rules are versioned code, reviewed in pull
  requests, and applied automatically.
- **S3 as output port:** one access point per port, IAM per consumer, Glue as
  the shared catalog.
- **Decoupling:** `cross-domain-analytics` depends on no domain's code. It
  combines data products.
- **Pull-based access:** consumers ask for access in their own folder;
  producers keep control through their access mode.

## Tests

| Command | What it checks |
|---|---|
| `make policy-test` | Rego policies: compliant and non-compliant fixtures |
| `make module-test` | Platform module: naming, tags, encryption, subscriptions, Glue tables, profiles |
| `make govern` | The whole repo, as CI does |
