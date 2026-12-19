# 3. The platform

The platform is what makes the mesh **self-serve**: domains create and
publish data products without asking a central team, and the result is
compliant by construction.

The platform team owns `platform/`. It ships four things:

| Component | Type | For whom | What it gives |
|---|---|---|---|
| [`bootstrap`](#1-bootstrap-the-foundations) | Terraform stack | Everyone, once | Terraform state bucket, base IAM roles |
| [`catalog`](#2-catalog-the-shared-catalog-and-query-engine) | Terraform stack | Consumers | Glue database, Athena workgroup |
| [`data-product-bucket`](#3-the-data-product-bucket-module) | Terraform module | Producers | A compliant S3 output port in ~10 lines |
| [`datamesh_sdk`](#4-the-python-sdk) | Python package | Producers and consumers | Contract-checked publishing; catalog-based reading |

It also defines [platform profiles](#platform-profiles), so that the same
code runs on AWS and on LocalStack.

![What the platform builds in AWS](images/platform-overview.png)

---

## 1. `bootstrap`: the foundations

File: [`platform/bootstrap/main.tf`](../platform/bootstrap/main.tf).

The bootstrap creates what every other stack needs before it can run. It
keeps its own state in a local file, because it creates the bucket that
everyone else stores state in (the "chicken and egg" problem). The Makefile
keeps one file per target, `terraform.localstack.tfstate` and
`terraform.aws.tfstate`, so a LocalStack run never touches the state of real
resources (see [Running on AWS](07-aws.md#terraform-state)).

### The Terraform state bucket

`dev-platform-tfstate` (on AWS `dev-platform-tfstate-<account>-<region>-an`,
in the account regional namespace): versioned, KMS-encrypted, public access
blocked.
Every other stack stores its state there, under its own key (see
[Code architecture](02-code-architecture.md#terraform-stacks-and-their-state)).

### The base IAM roles

For each team in `var.domains` (`sales`, `logistics`, `finance`,
`cross-domain-analytics`), two roles:

![Producer and analyst IAM roles and what they can reach](images/iam-roles.png)

| Role | Used by | Can write | Can read |
|---|---|---|---|
| `<domain>-data-producer` | The domain's jobs | Its own domain's buckets (`dev-<domain>-*-dp`, on AWS with the `-<account>-<region>-an` suffix) only | Its own buckets, plus products it subscribed to |
| `<domain>-analyst` | People and notebooks | Athena query results only | Catalog and Athena; data of products it subscribed to, through their access points |

On AWS the SDK assumes these roles: jobs run with `DATA_MESH_ROLE=<domain>-data-producer`
and queries with `DATA_MESH_ROLE=<team>-analyst` (the Makefile sets them).

The IAM policies are **one half** of access. The other half is on the
producer's side: the access point policy (or bucket policy) only lets in the
roles that subscribed. A read succeeds only when **both** sides allow it.

Both roles trust the account root, so any principal in the account that is
allowed `sts:AssumeRole` can use them. In production you would restrict trust
to an SSO permission set or a CI identity.

### Backend configuration files

`backend.localstack.hcl` and `backend.aws.hcl` hold the shared part of the S3
backend settings: locking, encryption and, for LocalStack, the endpoint. The
Makefile picks one from `TARGET` and adds the state bucket name and the
Region (`-backend-config=bucket=… -backend-config=region=…`), so the same
files work for any account and Region.

---

## 2. `catalog`: the shared catalog and query engine

Files: [`platform/catalog/glue.tf`](../platform/catalog/glue.tf),
[`platform/catalog/backend.tf`](../platform/catalog/backend.tf).

| Resource | Name | Purpose |
|---|---|---|
| Glue database | `data_mesh_<env>` | Holds one table per data product model. Empty at creation: the module fills it. |
| S3 bucket | `<env>-platform-athena-results` | Athena query results; KMS-encrypted, public access blocked, expires after 7 days |
| Athena workgroup | `data-mesh-<env>` | Forces the results location and its encryption for every query |

The platform **does not list the products**. It creates an empty database,
and each data product registers its own tables in it when its domain
applies. Adding a domain never requires a change in `platform/`.

On LocalStack community (no Glue or Athena), `make catalog` does nothing and
consumers use the SDK's catalog instead
(see [the SDK catalog](#catalog-and-read_table-for-consumers)).

---

## 3. The `data-product-bucket` module

Files: [`platform/modules/data-product-bucket/`](../platform/modules/data-product-bucket).
This is the heart of the self-serve platform.

### Inputs and outputs

```mermaid
flowchart LR
    subgraph IN["Inputs (from the domain)"]
        I1["domain = sales"]
        I2["data_product = orders"]
        I3["environment = dev"]
        I4["owner = sales-data-team@..."]
        I5["cost_center = CC-1042"]
        I6["contract_file = orders-v1.yaml"]
        I7["partition_keys = {orders = [order_date]}"]
        I8["platform_profile"]
    end

    subgraph IMPLICIT["Read by the module itself"]
        J1["every subscriptions/*.yaml<br/>in the repository"]
        J2["account id, region, partition"]
    end

    M["data-product-bucket"]

    subgraph OUT["Outputs"]
        O1["bucket_name, bucket_arn"]
        O2["curated_uri"]
        O3["curated_access_point"]
        O4["read_principals"]
        O5["catalog_tables"]
    end

    IN --> M
    IMPLICIT --> M
    M --> OUT
```

Every input is validated: `domain` must be lowercase letters, `data_product`
lowercase letters and hyphens, `owner` an email, `cost_center` like
`CC-1234`, `environment` either `dev` or `prod`. A bad value fails at
`terraform plan`, before governance even runs.

There is **no input to turn off** encryption, versioning, the public access
block or TLS. This is deliberate: what a domain cannot configure, it cannot
get wrong.

### What it creates

For `domain = "sales"` and `data_product = "orders"`:

![Resources created by the data-product-bucket module](images/module-resources.png)

| Resource | Setting | Why |
|---|---|---|
| `aws_s3_bucket` | Name `<env>-<domain>-<product>-dp` | Predictable, governed name; the `-dp` suffix marks data product buckets |
| | Tags `data-mesh:domain`, `data-product`, `environment`, `owner`, `cost-center`, `managed-by` | Ownership, cost allocation, discovery |
| `aws_s3_bucket_versioning` | `Enabled` | Recover from a bad publish: earlier versions stay readable |
| `aws_s3_bucket_server_side_encryption_configuration` | `aws:kms`, bucket key on | Encryption at rest with KMS; the bucket key cuts KMS request costs |
| `aws_s3_bucket_public_access_block` | All four flags `true` | No public ACL or public policy can ever expose the data |
| `aws_s3_bucket_ownership_controls` | `BucketOwnerEnforced` | ACLs disabled: access is only through policies |
| `aws_s3_bucket_lifecycle_configuration` | `raw/` expires after 30 days; noncurrent versions after 90 days | Staging data does not pile up; versioning does not grow forever |
| `aws_s3_bucket_policy` | Deny any request without TLS, then delegation or grants (see below) | Encryption in transit; access control |
| `aws_s3_access_point` | `<logical bucket name>-curated`, public access blocked | One entry point per output port, with its own policy |
| `aws_glue_catalog_table` | One per contract model | Makes the port queryable by name in Athena |

### How access works

The bucket policy and the access point policy split the work between them.

![Consumer read path with and without access points](images/access-paths.png)

With access points (`aws`, `localstack-pro`):

1. The **bucket policy** has a `DelegateToAccessPoints` statement: it allows
   any request that comes **through an access point of this account**
   (`s3:DataAccessPointAccount` = account id). It does not name consumers.
2. The **access point policy** names the consumers: `s3:GetObject` on
   `curated/*` and `s3:ListBucket` limited to the `curated/` prefix, for the
   subscribed roles only.

The bucket stays simple and stable. Each output port has its own access
rules, which can change without touching the bucket.

The Glue tables point at the **access point alias** (`s3://<alias>/curated/<model>/`),
not at the bucket. Athena reads with the caller's credentials, so a query
by a role that did not subscribe is refused by the access point policy.

Without access points (`localstack`), the module puts the same grant
(`s3:GetObject` on `curated/*` for subscribed roles) directly in the bucket
policy.

In both cases the `DenyInsecureTransport` statement refuses any request made
without TLS.

### Consumer grants: subscriptions

The module does not ask the domain for a list of consumers. It finds them:

![Subscriptions in consumer folders become read grants on the producer bucket](images/subscriptions.png)

In the module's `locals`:

1. `subscription_files`: every YAML file in `domains/*/subscriptions/` and
   `consumers/*/subscriptions/`.
2. `matching_subscriptions`: those whose `spec.dataProduct` equals
   `<domain>/<data_product>`.
3. `subscriber_principals`: role names turned into ARNs with the current
   account id.
4. `read_principals`: these, plus any extra ARNs from `var.read_principals`,
   without duplicates.

So when logistics merges a subscription in its own folder, the grant appears
the next time sales runs `terraform apply`, **without a single change in
sales' folder**. Whether logistics was allowed to subscribe at all is checked
by governance before the merge (see [Governance](05-governance.md#subscription-rules)).

### Contract to catalog table

When the profile has a catalog, each model of the contract becomes a Glue
table. The contract is the **only** source of the schema.

```mermaid
flowchart LR
    subgraph CONTRACT["contracts/orders-v1.yaml"]
        M["models.orders.fields"]
        F1["order_id: string"]
        F2["customer_id: string"]
        F3["order_date: date"]
        F4["total_amount: decimal 18,2"]
        F5["status: string"]
    end

    subgraph GLUE["Glue table data_mesh_dev.sales_orders"]
        C1["column order_id string"]
        C2["column customer_id string"]
        C4["column total_amount decimal(18,2)"]
        C5["column status string"]
        PK["partition key order_date date"]
        PR["parameters:<br/>projection.enabled = true<br/>projection.order_date.type = date<br/>storage.location.template =<br/>s3://.../curated/orders/order_date=${order_date}<br/>data-mesh:contract-id = sales-orders-v1"]
    end

    F1 --> C1
    F2 --> C2
    F3 -->|"in partition_keys"| PK
    F4 --> C4
    F5 --> C5
```

| Contract type | Glue / Athena type |
|---|---|
| `string`, `text` | `string` |
| `date` | `date` |
| `timestamp` | `timestamp` |
| `boolean` | `boolean` |
| `integer`, `int` | `int` |
| `long`, `bigint` | `bigint` |
| `double` | `double` |
| `float` | `float` |
| `decimal` + `precision`, `scale` | `decimal(precision,scale)` |

- **Table name:** `<domain>_<model>`, hyphens replaced by underscores.
- **Location:** `s3://<bucket>/curated/<model>/`.
- **Columns:** every field not listed in `partition_keys`, with the field's
  `description` as the column comment.
- **Partition keys:** the fields listed in `partition_keys[model]`, with
  their contract type.
- **Partition projection:** Athena computes the partition paths from the
  `storage.location.template` and a date range (`2020-01-01,NOW`, daily). No
  Glue crawler and no `MSCK REPAIR TABLE` are needed: a partition is
  queryable as soon as its files are written.
- **Lineage parameters:** `data-mesh:contract-id`, `contract-version` and
  `owner` let anyone browsing the catalog find the contract and the owner.

### Tests

[`tests/defaults.tftest.hcl`](../platform/modules/data-product-bucket/tests/defaults.tftest.hcl)
runs `terraform test` with `mock_provider "aws"`, so no AWS account is
needed. It checks:

| Test | Asserts |
|---|---|
| `bucket_follows_naming_convention` | Name is `dev-demo-widgets-dp` |
| `mandatory_tags_are_set` | The four mandatory tags exist |
| `kms_encryption_and_public_block` | `aws:kms` and public access blocked |
| `subscriptions_become_read_principals` | A fixture subscription becomes a role ARN |
| `contract_models_become_glue_tables` | The fixture contract gives table `demo_widgets` with one partition key |
| `localstack_profile_drops_pro_features` | No access point and no Glue table with `localstack` |
| `rejects_bad_names` | `Widgets_V2` fails input validation |

The tests use a fixture repository root
(`tests/fixture-repo/`) through the `repo_root` input, so they do not depend
on the real domains' subscriptions.

---

## 4. The Python SDK

Folder: [`platform/sdk/datamesh_sdk/`](../platform/sdk/datamesh_sdk).

The Terraform module builds the output port; the SDK puts data in it and
gets data out of it. Both are driven by the same descriptor and contract.

### `publish()` for producers

```python
from datamesh_sdk import publish
publish(df, domain_dir, port="orders-curated")
```

```mermaid
flowchart TB
    A["publish(df, domain_dir, port)"] --> B["DataProduct.load(domain_dir)<br/>read data-product.yaml + contracts"]
    B --> C["port = product.ports[port]<br/>model = contract.models[last segment of location]"]
    C --> D{"validate(df, model)"}
    D -->|"violations"| X["raise ContractViolation<br/>nothing is written"]
    D -->|"ok"| E["schema = arrow_schema(model,<br/>exclude = partition columns)"]
    E --> F["group rows by partition columns"]
    F --> G["for each group:<br/>to_arrow(group, schema)<br/>write Parquet in memory"]
    G --> H["put_object<br/>curated/orders/order_date=2024-11-20/part-0000.parquet<br/>metadata: contract id + version"]
```

What `validate()` checks, field by field:

| Contract attribute | Check |
|---|---|
| (all fields) | No column missing, no column outside the contract |
| `required: true` | No null value |
| `unique: true` | No duplicate value |
| `enum: [...]` | Every value is in the list |
| `minimum: n` | No value below `n` |

If any check fails, `ContractViolation` lists every problem and **nothing is
written**: a consumer never sees data that breaks the contract.

Then `to_arrow()` casts each column to the contract's type. Decimals are
rounded half-up to the contract's scale and stored as true Parquet decimals
(`decimal128(18,2)`), not floats, so Athena reads them as `decimal(18,2)`.

Each object carries S3 metadata `data-mesh-contract-id` and
`data-mesh-contract-version`, so you can tell from any file which contract
it was written against.

Writing a partition replaces `part-0000.parquet` in place. Re-running a job
is therefore idempotent, and bucket versioning keeps the previous version.

### `catalog()` and `read_table()` for consumers

```python
from datamesh_sdk import catalog, read_table
catalog()                      # {"sales_orders": Table(...), "logistics_shipments": ..., ...}
df = read_table("sales_orders")
```

`catalog()` builds the same view as the Glue database, from the descriptors
and contracts of `domains/*/data-product.yaml`: one `Table` per output port
model, named `<domain>_<model>`. It is what consumers use when Glue is not
available (LocalStack community).

`read_table(name)`:

1. Finds the table's location in `catalog()`.
2. Lists every `.parquet` object under it.
3. Reads each file, and adds the partition columns parsed from the key
   (`order_date=2024-11-20` → `order_date`).
4. Casts date partition columns back to dates.

The consumer knows only the table name. It does not know the bucket, the
prefix layout, or the producing domain's code.

### `s3_client()`

Returns a boto3 S3 client. When `AWS_ENDPOINT_URL` is set (LocalStack), it
uses that endpoint and path-style addressing (`http://localhost:4566/bucket/key`).
Otherwise it uses the normal AWS credential chain and endpoints.

---

## Platform profiles

LocalStack community does not include Glue, Athena or S3 Access Points. The
`platform_profile` input switches those features off without changing any
domain code.

```mermaid
flowchart LR
    PP{"platform_profile"}
    PP -->|"aws"| A["access points: yes<br/>Glue tables: yes"]
    PP -->|"localstack-pro"| B["access points: yes<br/>Glue tables: yes"]
    PP -->|"localstack"| C["access points: no<br/>Glue tables: no"]
    C --> C1["grants in the bucket policy"]
    C --> C2["consumers use SDK catalog + DuckDB"]
    A --> A1["consumers use Glue + Athena"]
    B --> A1
```

| | `aws` | `localstack-pro` | `localstack` |
|---|---|---|---|
| Bucket, tags, KMS, versioning, lifecycle, TLS policy | ✓ | ✓ | ✓ |
| Access point per port | ✓ | ✓ | – |
| Consumer grants | access point policy | access point policy | bucket policy |
| Glue tables | ✓ | ✓ | – |
| `make catalog` | applies | applies | skipped |
| `make query` | `run_athena.py` | `run_athena.py` | `run_local.py` (DuckDB) |

In the module this is a single local:

```hcl
features = {
  access_points    = var.platform_profile != "localstack"
  catalog          = var.platform_profile != "localstack"
  account_regional = var.platform_profile == "aws"
}
```

`account_regional` is only for real AWS, where bucket names are global: the
bucket is created with `bucket_namespace = "account-regional"` and named
`<env>-<domain>-<product>-dp-<account>-<region>-an`. LocalStack keeps the
logical name.

Each optional resource uses `count` or `for_each` on these flags.

## Evolving the platform

| Change | How |
|---|---|
| New control for every product (e.g. object lock) | Add it to the module, release a new version, domains bump `?ref=` |
| New field type in contracts | Add it to the type maps in `main.tf` (`glue_type`) and `contract.py` (`arrow_type`), and to the contract schema's `enum` |
| New team | Add it to `var.domains` in bootstrap to get its two IAM roles |
| New environment | `ENV=prod`: bucket names, catalog database and workgroup all follow |
