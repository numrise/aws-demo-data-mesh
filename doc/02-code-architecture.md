# 2. Code architecture

This page explains how the repository is organised, who owns each part, and
how the parts depend on each other.

- [One repository, four owners](#one-repository-four-owners)
- [Folder by folder](#folder-by-folder)
- [Dependencies between parts](#dependencies-between-parts)
- [Terraform stacks and their state](#terraform-stacks-and-their-state)
- [The Python code](#the-python-code)
- [Configuration and environment variables](#configuration-and-environment-variables)
- [Design choices](#design-choices)

## One repository, four owners

The repository is a **monorepo**: every team works in it, but each team only
changes its own folder. Ownership is visible in the folder tree and enforced
by [`.github/CODEOWNERS`](../.github/CODEOWNERS).

```mermaid
flowchart LR
    subgraph REPO["Git repository"]
        P["platform/"]
        G["governance/"]
        D1["domains/sales/"]
        D2["domains/logistics/"]
        D3["domains/finance/"]
        C["consumers/cross-domain-analytics/"]
        W[".github/"]
    end

    PT(["platform-team"]) --> P
    PT --> W
    GG(["governance-guild"]) --> G
    ST(["sales-data-team"]) --> D1
    LT(["logistics-data-team"]) --> D2
    FT(["finance-data-team"]) --> D3
    AT(["analytics-team"]) --> C
```

A pull request that touches `domains/sales/` needs approval from
`sales-data-team`. A pull request that touches `governance/` needs approval
from `governance-guild`. This is how **domain ownership** becomes concrete in
Git.

## Folder by folder

### `platform/`: the self-serve platform

| Path | Kind | Role |
|---|---|---|
| `bootstrap/main.tf` | Terraform stack | Creates the Terraform state bucket and the base IAM roles. Applied once. |
| `bootstrap/backend.<target>.hcl` | Backend config | Where every other stack stores its state (LocalStack or AWS). |
| `catalog/` | Terraform stack | Creates the shared Glue database and the Athena workgroup. |
| `modules/data-product-bucket/` | Terraform module | The platform's main product: turns a few inputs into a compliant data product bucket. |
| `modules/data-product-bucket/tests/` | Terraform tests | Unit tests of the module with a mocked AWS provider. |
| `sdk/datamesh_sdk/` | Python package | `publish()` for producers; `catalog()` and `read_table()` for consumers. |

Details in [The platform](03-platform.md).

### `governance/`: the federated rules

| Path | Kind | Role |
|---|---|---|
| `standards/naming-convention.md` | Document | Naming rules for buckets, ports, contracts, tables, roles |
| `standards/security-baseline.md` | Document | The security controls every data product must have, and the policy that checks each one |
| `standards/data-contract-schema.json` | JSON Schema | The organisation's rules for data contracts |
| `policies/*.rego` | Rego | Rules checked against Terraform plans and YAML files |
| `policies/*_test.rego` | Rego tests | Unit tests of the rules |
| `tools/validate_contracts.py` | Python | Checks contracts against the JSON Schema |

Details in [Governance](05-governance.md).

### `domains/<domain>/`: one folder per domain

Every domain folder has the same shape:

```
domains/sales/
├── data-product.yaml        # descriptor: what the product is, its ports, SLOs, access mode
├── contracts/
│   └── orders-v1.yaml       # contract: schema and terms of the port
├── subscriptions/           # (optional) products this domain consumes
├── terraform/
│   ├── main.tf              # the call to the platform module: the only infra code
│   └── backend.tf           # plumbing: state backend, provider, variables
└── jobs/
    └── publish_orders.py    # producer job: builds the data and publishes it
```

The three domains:

| Domain | Publishes | Consumes | Access mode |
|---|---|---|---|
| `sales` | `sales/orders` | nothing | `self-service` |
| `logistics` | `logistics/shipments` | `sales/orders` | `self-service` |
| `finance` | `finance/revenue` (confidential) | `sales/orders`, `logistics/shipments` | `approval-required` |

### `consumers/<team>/`: teams that only consume

`cross-domain-analytics` publishes no product. It has subscriptions, SQL
queries, and two runners: `run_local.py` (DuckDB) and `run_athena.py`
(Athena).

### `examples/rogue-domain/`

A deliberately non-compliant "marketing" domain, used to show governance
rejecting a pull request. It sits outside `domains/` so that it never breaks
the real CI.

### `.github/`

`CODEOWNERS` and three workflows: `platform-ci`, `domain-ci`,
`governance-checks`.

## Dependencies between parts

The arrows read "depends on". Dependencies only go **towards the platform
and governance**, never from one domain's code to another domain's code.

```mermaid
flowchart TB
    subgraph DOM["domains/sales"]
        TF["terraform/main.tf"]
        JOB["jobs/publish_orders.py"]
        DESC["data-product.yaml"]
        CON["contracts/orders-v1.yaml"]
    end

    subgraph LOGI["domains/logistics"]
        SUB["subscriptions/sales-orders.yaml"]
        LJOB["jobs/publish_shipments.py"]
    end

    subgraph PLAT["platform"]
        MOD["modules/data-product-bucket"]
        SDK["sdk/datamesh_sdk"]
        BOOT["bootstrap"]
    end

    subgraph GOVE["governance"]
        POL["policies/*.rego"]
        SCH["standards/data-contract-schema.json"]
    end

    TF -->|"module source"| MOD
    TF -->|"contract_file"| CON
    MOD -->|"scans subscriptions"| SUB
    MOD -->|"role ARNs exist"| BOOT
    JOB -->|"import"| SDK
    LJOB -->|"import"| SDK
    SDK -->|"reads"| DESC
    SDK -->|"reads"| CON
    DESC -->|"references"| CON
    POL -.->|"checks"| DESC
    POL -.->|"checks"| CON
    POL -.->|"checks"| SUB
    POL -.->|"checks plan of"| TF
    SCH -.->|"checks"| CON
```

Two dependencies are worth noting:

1. **The module reads files outside the calling domain.** It scans every
   `subscriptions/` folder of the repository to find who subscribed to this
   product. This is what lets logistics ask for access **without editing
   sales' folder** (see [The platform](03-platform.md#consumer-grants-subscriptions)).
2. **Logistics' job reads sales' data, not sales' code.** It calls
   `read_table("sales_orders")`, and the SDK finds the location through the
   descriptor and contract, the public interface of the product.

## Terraform stacks and their state

There are five Terraform root folders, called **stacks**. Each one has its
own state file.

![Terraform stacks and the shared state bucket](images/terraform-state.png)

| Stack | State | Applied by | Order |
|---|---|---|---|
| `platform/bootstrap` | Local file (it creates the state bucket, so it cannot store its own state there) | Platform team, once | 1 |
| `platform/catalog` | `s3://<state bucket>/platform/catalog/terraform.tfstate` | Platform team | 2 (skipped on LocalStack community) |
| `domains/<domain>/terraform` | `s3://<state bucket>/domains/<domain>/terraform.tfstate` | Each domain | 3 |

The state bucket is `dev-platform-tfstate` on LocalStack and
`dev-platform-tfstate-<account>-<region>-an` on AWS.

One state per domain means a domain's `apply` can never change another
domain's resources. It also means domains deploy independently.

Each domain's `backend.tf` only sets its state `key`. The rest (bucket,
region, endpoint, locking) comes from
`platform/bootstrap/backend.<target>.hcl`, passed by the Makefile with
`terraform init -backend-config=...`. This is called **partial backend
configuration**: the same code works on LocalStack and on AWS.

State locking uses S3 lock files (`use_lockfile = true`, Terraform ≥ 1.10),
so there is no DynamoDB table to manage.

## The Python code

```mermaid
classDiagram
    direction LR
    class DataProduct {
        +str domain
        +str name
        +str owner
        +dict ports
        +ref() str
        +load(domain_dir)$ DataProduct
    }
    class OutputPort {
        +str name
        +str location
        +list partition_by
        +dict contract
        +model_name() str
        +model() dict
    }
    class Table {
        +str name
        +str product_ref
        +str owner
        +OutputPort port
        +location() str
        +contract_id() str
    }
    class publish {
        +publish(df, domain_dir, port) list
    }
    class catalog {
        +catalog() dict
        +read_table(name) DataFrame
    }
    class contract {
        +validate(df, model, contract_id)
        +arrow_schema(model, exclude) Schema
        +to_arrow(df, schema) Table
    }
    class s3 {
        +s3_client()
        +split_s3_uri(uri) tuple
    }
    DataProduct "1" *-- "many" OutputPort
    Table --> OutputPort
    publish ..> DataProduct
    publish ..> contract
    publish ..> s3
    catalog ..> Table
    catalog ..> s3
```

| File | Responsibility |
|---|---|
| `product.py` | Loads a descriptor and its contracts into `DataProduct` and `OutputPort` objects |
| `contract.py` | Maps contract types to Arrow types, checks a DataFrame against a model, casts it |
| `publish.py` | Checks, then writes partitioned Parquet to the port's S3 location |
| `catalog.py` | Lists every table of the mesh and reads one into a DataFrame |
| `s3.py` | Creates an S3 client that works on AWS and LocalStack |

Jobs and runners are plain scripts. They add `platform/sdk` to `sys.path`
and import `datamesh_sdk`. In a real organisation, the SDK would be published
as a versioned package on an internal package index.

## Configuration and environment variables

The Makefile is the single entry point. It sets the environment once, and
Terraform and Python both read it.

```mermaid
flowchart LR
    MK["Makefile<br/>TARGET, ENV, PLATFORM_PROFILE"] --> ENV1["AWS_ENDPOINT_URL<br/>AWS_ACCESS_KEY_ID ..."]
    MK --> ENV2["TF_VAR_environment<br/>TF_VAR_platform_profile<br/>TF_VAR_aws_endpoint"]
    MK --> BC["-backend-config=<br/>backend.TARGET.hcl"]
    ENV1 --> PY["Python jobs / SDK<br/>(boto3)"]
    ENV2 --> TFS["Terraform stacks"]
    BC --> TFS
```

| Variable | Default | Effect |
|---|---|---|
| `TARGET` | `localstack` | `localstack` sets fake credentials and the endpoint `http://localhost:4566`; `aws` uses your real AWS credentials (see [Running on AWS](07-aws.md)) |
| `AWS_ACCOUNT_ID` | – | `TARGET=aws` only, required: the only account Terraform may change (`allowed_account_ids`) |
| `AWS_REGION` | `us-east-1` on LocalStack | Region of every stack and of the S3 backend; required with `TARGET=aws` |
| `AWS_PROFILE` | – | `TARGET=aws`: which credentials boto3 and Terraform use |
| `AUTO_APPROVE` | empty | `TARGET=aws`: set to `1` to skip Terraform's confirmation prompts |
| `DATA_MESH_ROLE` | – | IAM role the SDK assumes; set by the Makefile per job and query on AWS |
| `DATA_MESH_PLATFORM_PROFILE` | from `PLATFORM_PROFILE` | Tells the SDK whether bucket names carry the account regional suffix |
| `ENV` | `dev` | Environment prefix of bucket names and catalog database |
| `PLATFORM_PROFILE` | `localstack` (or `aws` when `TARGET=aws`) | Which AWS features the module uses (see [The platform](03-platform.md#platform-profiles)) |
| `AWS_ENDPOINT_URL` | `http://localhost:4566` on LocalStack | Read by boto3 and passed to Terraform as `TF_VAR_aws_endpoint` |

In Terraform, every `endpoints { ... }` entry is `var.aws_endpoint`. When it
is `null` (AWS), the provider uses the real AWS endpoints.

## Design choices

| Choice | Why |
|---|---|
| Monorepo with CODEOWNERS | Shows ownership and governance in one place for a demo. In production, each domain could have its own repository using the module through a Git tag. |
| A module, not a template to copy | Domains get platform fixes by bumping a version, and cannot drift from the baseline. |
| Few module inputs, no switches for security | What a domain cannot configure, it cannot get wrong. |
| Contracts drive Glue, Parquet and validation | One source of truth for the schema: the interface cannot drift from the implementation. |
| Subscriptions in the consumer's folder | The consumer's pull request never touches the producer's folder: ownership stays clean. |
| Policies on the Terraform **plan** | Problems are caught before anything is created, whatever Terraform code produced them. |
| Platform profiles | The same code runs on LocalStack community, LocalStack Pro and AWS. |
