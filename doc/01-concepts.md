# 1. Concepts on AWS

This page maps the data mesh concepts to the AWS resources and files of this
repository, and defines every term the other pages use.

The theory (why a data mesh, the four principles, data products, platform
planes, federated governance, data contracts) is kept apart, in the
[data mesh page of the Dev Knowledge Base](https://gitlab.com/mtartar/dev/-/blob/main/data-tools/data-mesh.md).
This repository is only about applying it on AWS.

- [The four principles on AWS](#the-four-principles-on-aws)
- [Glossary](#glossary)
- [How the concepts relate](#how-the-concepts-relate)

## The four principles on AWS

| Principle | AWS building blocks | In this repo |
|---|---|---|
| **Domain ownership** | One S3 bucket per data product, one IAM producer role per domain, one Terraform state per domain | `domains/<domain>/` (Terraform, descriptor, contracts, subscriptions, jobs); [`CODEOWNERS`](../.github/CODEOWNERS) requires the domain team's approval for its folder |
| **Data as a product** | S3 prefix `curated/<model>/` as output port, Parquet with Hive partitions, Glue table per contract model, S3 access point per port | `data-product.yaml` + `contracts/*.yaml` (see [The data lake](04-data-lake.md)) |
| **Self-serve data platform** | Terraform module that creates a compliant bucket, access point and Glue tables; Python SDK over boto3 | [`data-product-bucket`](../platform/modules/data-product-bucket), [`datamesh_sdk`](../platform/sdk/datamesh_sdk) (see [The platform](03-platform.md)) |
| **Federated governance** | Rules checked on the Terraform plan before anything reaches AWS; IAM, access point and bucket policies enforced by AWS at run time | Rego policies and a JSON Schema under [`governance/`](../governance), run in CI on every pull request (see [Governance](05-governance.md)) |

The data lands in S3 either way. What the mesh changes is who owns each
bucket and how the rules are applied: S3 holds the products' output ports,
not a central lake owned by one team.

## Glossary

| Term | Definition | Where in the repo |
|---|---|---|
| **Domain** | A business area that owns data: `sales`, `logistics`, `finance`. | `domains/<domain>/` |
| **Data product** | A dataset published by a domain for others, with an owner, a contract, SLOs and access rules. Named `<domain>/<product>`, e.g. `sales/orders`. | `domains/<domain>/data-product.yaml` |
| **Descriptor** | The YAML file describing a data product: owner, description, output ports, SLOs, classifications, access mode. | `data-product.yaml` |
| **Output port** | The place where consumers read the product. Here, an S3 prefix: `s3://<bucket>/curated/<model>/`. A product can have several ports. | `spec.outputPorts` in the descriptor |
| **Data contract** | The formal interface of an output port: models (tables), fields, types, constraints, usage terms, service levels. Written in the [Data Contract Specification](https://github.com/datacontract/datacontract-specification) format. | `domains/<domain>/contracts/<product>-v<major>.yaml` |
| **Model** | A table described in a contract, e.g. `orders`. Becomes a folder `curated/<model>/` in S3 and a catalog table `<domain>_<model>`. | `models:` in the contract |
| **Subscription** | A consumer's request to read an output port, filed in the consumer's own folder. It grants read access to IAM roles. | `<domains or consumers>/<team>/subscriptions/*.yaml` |
| **Access mode** | Who may subscribe: `self-service` (any team) or `approval-required` (only teams in `approvedConsumers`). | `spec.access` in the descriptor |
| **Classification** | Sensitivity of the data: `public`, `internal`, `confidential`, `pii-pseudonymized`. | `spec.classifications`, and per field in contracts |
| **SLO** | Service level objective: how fresh and how available the product is promised to be. | `spec.slo` |
| **Producer** | A domain that publishes a data product. Its job writes with the `<domain>-data-producer` IAM role (assumed by the SDK on AWS). | `domains/<domain>/jobs/` |
| **Consumer** | A team that reads data products. A domain can be both a producer and a consumer (logistics, finance). | `subscriptions/` |
| **Platform** | The tools offered to every domain: Terraform module, SDK, catalog, base IAM roles. | `platform/` |
| **Target** | Where the Makefile deploys: `localstack` (Docker, no account) or `aws` (a real account, see [Running on AWS](07-aws.md)). | `TARGET` variable |
| **Platform profile** | Which AWS features the platform uses: `aws`, `localstack-pro`, or `localstack` (no Glue, no access points). | `platform_profile` variable |
| **Logical / physical bucket name** | Descriptors use the logical name `dev-sales-orders-dp`. On AWS the bucket is created in the S3 account regional namespace as `dev-sales-orders-dp-<account>-<region>-an`. | module `bucket_name`, SDK `physical_bucket()` |
| **Catalog** | The list of every table in the mesh, with its schema and location. On AWS: the Glue database `data_mesh_<env>`. | `platform/catalog/`, module's Glue tables |
| **Access point** | An S3 entry point with its own access policy, attached to a bucket. Here, one per output port: `<logical bucket name>-curated`. Glue tables point at its alias, so Athena reads go through its policy. | `aws_s3_access_point.curated` |
| **Policy (Rego)** | A rule written in the [Rego](https://www.openpolicyagent.org/docs/latest/policy-language/) language, run by [Conftest](https://www.conftest.dev/) against Terraform plans or YAML files. | `governance/policies/*.rego` |
| **Terraform plan** | The list of changes Terraform would make, exported as JSON. Policies read it *before* anything is created. | `.build/plan-<domain>.json` |
| **LocalStack** | An emulator of AWS services running in Docker, used to run the demo without an AWS account. | `docker-compose.yaml` |

## How the concepts relate

```mermaid
erDiagram
    DOMAIN ||--o{ DATA_PRODUCT : owns
    DOMAIN ||--o{ SUBSCRIPTION : files
    DATA_PRODUCT ||--|{ OUTPUT_PORT : exposes
    DATA_PRODUCT ||--|| DESCRIPTOR : "is described by"
    OUTPUT_PORT ||--|| DATA_CONTRACT : "is specified by"
    DATA_CONTRACT ||--|{ MODEL : defines
    MODEL ||--|{ FIELD : has
    OUTPUT_PORT ||--|| S3_PREFIX : "is stored at"
    OUTPUT_PORT ||--|| ACCESS_POINT : "is read through"
    S3_PREFIX }|--|| S3_BUCKET : "lives in"
    MODEL ||--|| CATALOG_TABLE : "is registered as"
    SUBSCRIPTION }o--|| OUTPUT_PORT : targets
    SUBSCRIPTION ||--|{ IAM_ROLE : "grants read to"
```

Reading the diagram for `sales/orders`:

- The **sales** domain owns the **orders** data product.
- Its **descriptor** (`domains/sales/data-product.yaml`) declares one
  **output port**, `orders-curated`.
- The port is specified by the **contract** `sales-orders-v1`, which defines
  one **model**, `orders`, with five **fields**.
- The port is stored at the **S3 prefix** `curated/orders/` of the **bucket**
  `dev-sales-orders-dp` (on AWS: `dev-sales-orders-dp-<account>-<region>-an`),
  and read through the **access point** `dev-sales-orders-dp-curated`.
- The model is registered in the catalog as the **table** `sales_orders`.
- **Logistics**, **finance** and **cross-domain-analytics** each file a
  **subscription** to `orders-curated`, which grants read access to their
  **IAM roles**.
