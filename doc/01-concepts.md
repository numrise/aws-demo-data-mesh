# 1. Concepts

This page defines every concept the repository relies on, from the data mesh
principles down to the S3 objects that carry them.

- [Why a data mesh?](#why-a-data-mesh)
- [The four principles](#the-four-principles)
- [Glossary](#glossary)
- [How the concepts relate](#how-the-concepts-relate)

## Why a data mesh?

In a classic data lake, one central data team ingests data from every
business area, cleans it, and serves it. As the company grows, that team
becomes a bottleneck: it does not know the business meaning of the data as
well as the teams that produce it, and every new need becomes a ticket in its
backlog.

A **data mesh** moves responsibility back to the business areas, called
**domains**. Each domain publishes its data as a **product** for the rest of
the company. A **platform team** makes this easy, and a **federated
governance** makes sure every product follows the same rules.

```mermaid
flowchart LR
    subgraph CENTRAL["Centralised data lake"]
        direction TB
        S1[Sales] --> CT[Central data team]
        S2[Logistics] --> CT
        S3[Finance] --> CT
        CT --> LAKE[(One big lake)]
        LAKE --> U1[Consumers]
    end

    subgraph MESH["Data mesh"]
        direction TB
        D1[Sales] --> P1[(orders product)]
        D2[Logistics] --> P2[(shipments product)]
        D3[Finance] --> P3[(revenue product)]
        P1 --> U2[Consumers]
        P2 --> U2
        P3 --> U2
        PL[Platform] -. tooling .-> D1 & D2 & D3
        GV[Governance] -. rules .-> D1 & D2 & D3
    end
```

The data still lands in S3 in both cases. What changes is **who owns what**
and **how the rules are applied**.

## The four principles

### 1. Domain ownership

The team that creates the data owns it, end to end: infrastructure, quality,
documentation, and support for its consumers.

**In this repo:** each domain has a folder, `domains/<domain>/`, holding its
Terraform, descriptor, contracts, subscriptions and jobs. The
[`CODEOWNERS`](../.github/CODEOWNERS) file makes GitHub require that team's
approval for any change in its folder.

### 2. Data as a product

A dataset is not a by-product of an application: it is a product with users.
Like any product, it has:

- a **clear interface**: the data contract
- **documentation**: the descriptor and the contract's field descriptions
- **quality commitments**: SLOs (freshness, availability)
- an **owner** to contact
- a way to **get access**: subscriptions

**In this repo:** `data-product.yaml` + `contracts/*.yaml` + an S3 bucket
(see [The data lake](04-data-lake.md)).

### 3. Self-serve data platform

Domains should not each have to become experts in S3 encryption, IAM
policies, Glue tables and Parquet types. A platform team packages this
knowledge into tools that domains use on their own, without a ticket.

**In this repo:** the Terraform module
[`data-product-bucket`](../platform/modules/data-product-bucket) and the
Python SDK [`datamesh_sdk`](../platform/sdk/datamesh_sdk) (see
[The platform](03-platform.md)).

### 4. Federated governance

Some rules must hold everywhere: naming, security, documentation. They are
decided together, by representatives of each domain (the "governance guild"),
and enforced automatically, not by a manual review.

**In this repo:** Rego policies and a JSON Schema under
[`governance/`](../governance), run in CI on every pull request (see
[Governance](05-governance.md)).

## Glossary

| Term | Definition | Where in the repo |
|---|---|---|
| **Domain** | A business area that owns data: `sales`, `logistics`, `finance`. | `domains/<domain>/` |
| **Data product** | A dataset published by a domain for others, with an owner, a contract, SLOs and access rules. Named `<domain>/<product>`, e.g. `sales/orders`. | `domains/<domain>/data-product.yaml` |
| **Descriptor** | The YAML file describing a data product: owner, description, output ports, SLOs, classifications, access mode. | `data-product.yaml` |
| **Output port** | The place where consumers read the product. Here, an S3 prefix: `s3://<bucket>/curated/<model>/`. A product can have several ports. | `spec.outputPorts` in the descriptor |
| **Data contract** | The formal interface of an output port: models (tables), fields, types, constraints, usage terms, service levels. Written in the [Data Contract Specification](https://datacontract.com) format. | `domains/<domain>/contracts/<product>-v<major>.yaml` |
| **Model** | A table described in a contract, e.g. `orders`. Becomes a folder `curated/<model>/` in S3 and a catalog table `<domain>_<model>`. | `models:` in the contract |
| **Subscription** | A consumer's request to read an output port, filed in the consumer's own folder. It grants read access to IAM roles. | `<domains or consumers>/<team>/subscriptions/*.yaml` |
| **Access mode** | Who may subscribe: `self-service` (any team) or `approval-required` (only teams in `approvedConsumers`). | `spec.access` in the descriptor |
| **Classification** | Sensitivity of the data: `public`, `internal`, `confidential`, `pii-pseudonymized`. | `spec.classifications`, and per field in contracts |
| **SLO** | Service level objective: how fresh and how available the product is promised to be. | `spec.slo` |
| **Producer** | A domain that publishes a data product. Its job writes with the `<domain>-data-producer` IAM role. | `domains/<domain>/jobs/` |
| **Consumer** | A team that reads data products. A domain can be both a producer and a consumer (logistics, finance). | `subscriptions/` |
| **Platform** | The tools offered to every domain: Terraform module, SDK, catalog, base IAM roles. | `platform/` |
| **Platform profile** | Which AWS features the platform uses: `aws`, `localstack-pro`, or `localstack` (no Glue, no access points). | `platform_profile` variable |
| **Catalog** | The list of every table in the mesh, with its schema and location. On AWS: the Glue database `data_mesh_<env>`. | `platform/catalog/`, module's Glue tables |
| **Access point** | An S3 entry point with its own access policy, attached to a bucket. Here, one per output port: `<bucket>-curated`. | `aws_s3_access_point.curated` |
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
  `dev-sales-orders-dp`.
- The model is registered in the catalog as the **table** `sales_orders`.
- **Logistics**, **finance** and **cross-domain-analytics** each file a
  **subscription** to `orders-curated`, which grants read access to their
  **IAM roles**.
