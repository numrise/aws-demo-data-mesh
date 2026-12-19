# 4. The data lake

This page explains how data is stored, organised, described, secured and
queried. The result works like a data lake: Parquet files on S3, a shared
catalog, SQL over everything. But it is built **from data products**, one
bucket per product and one owner per bucket, instead of one central lake.

- [A distributed lake](#a-distributed-lake)
- [Anatomy of a data product bucket](#anatomy-of-a-data-product-bucket)
- [Zones: raw and curated](#zones-raw-and-curated)
- [Object layout and partitioning](#object-layout-and-partitioning)
- [File format and types](#file-format-and-types)
- [The catalog layer](#the-catalog-layer)
- [Lineage between products](#lineage-between-products)
- [Security layers](#security-layers)
- [Retention and versioning](#retention-and-versioning)
- [Contract versions and schema changes](#contract-versions-and-schema-changes)
- [Querying the lake](#querying-the-lake)

## A distributed lake

![The distributed data lake: one bucket per product, one shared catalog](images/distributed-lake.png)

| | Central data lake | This repo |
|---|---|---|
| Storage | One big bucket, a folder per source | One bucket per data product |
| Who writes | The central data team | The owning domain only (its producer role) |
| Who decides the schema | The central team | The domain, through its contract |
| Security settings | Per bucket, set once | Per product, from the platform module, all identical |
| Catalog | Built by crawlers | Each product registers its own tables from its contract |
| Adding a source | Ticket to the central team | A domain pull request |

For a consumer, it looks like one lake: one catalog, one SQL engine, tables
named `<domain>_<model>`.

## Anatomy of a data product bucket

Example: `dev-sales-orders-dp`, after `make deploy-domains demo-data`.

```
s3://dev-sales-orders-dp/
├── raw/                                     # staging zone, private to sales, expires after 30 days
└── curated/                                 # the output port: covered by the contract
    └── orders/                              # one folder per contract model
        ├── order_date=2024-11-20/
        │   └── part-0000.parquet
        ├── order_date=2024-11-21/
        │   └── part-0000.parquet
        ├── ...
        └── order_date=2024-12-05/
            └── part-0000.parquet            # 16 partitions, 3,717 orders in total
```

Each part of the name has a meaning:

```mermaid
flowchart LR
    A["dev"] --- B["sales"] --- C["orders"] --- D["dp"]
    A -.- A1["environment<br/>dev | prod"]
    B -.- B1["owning domain"]
    C -.- C1["data product"]
    D -.- D1["marks a data product bucket<br/>(vs. platform buckets)"]
```

And each part of an object key:

```mermaid
flowchart LR
    K1["curated/"] --- K2["orders/"] --- K3["order_date=2024-11-20/"] --- K4["part-0000.parquet"]
    K1 -.- X1["zone: the output port"]
    K2 -.- X2["contract model = table"]
    K3 -.- X3["Hive-style partition<br/>column=value"]
    K4 -.- X4["data file"]
```

The three buckets of the demo:

| Bucket | Owner | Output port | Location | Partitioned by | Classification |
|---|---|---|---|---|---|
| `dev-sales-orders-dp` | sales | `orders-curated` | `curated/orders/` | `order_date` | `pii-pseudonymized`, `internal` |
| `dev-logistics-shipments-dp` | logistics | `shipments-curated` | `curated/shipments/` | `ship_date` | `internal` |
| `dev-finance-revenue-dp` | finance | `revenue-curated` | `curated/daily_revenue/` | `revenue_date` | `confidential` |

On a real AWS account each name gets the account regional namespace suffix
`-<account>-<region>-an` (see [Running on AWS](07-aws.md#bucket-names-the-account-regional-namespace)).

Platform buckets (`dev-platform-tfstate`, `dev-platform-athena-results`) are
not part of the lake: they do not end in `-dp` and hold no data products.

## Zones: raw and curated

| | `raw/` | `curated/` |
|---|---|---|
| Purpose | Staging: landing files, intermediate steps | The output port, what consumers read |
| Contract | None | Every file meets the contract |
| Who can read | The owning domain only | The domain + subscribed consumers |
| Retention | Objects expire after 30 days | Kept; old versions expire after 90 days |
| In the catalog | No | Yes, one table per model |

The split makes the product boundary visible in S3: what is under
`curated/` is a promise to consumers; what is under `raw/` is the domain's
internal business. Consumer grants (access point or bucket policy) only cover
`curated/*`, so `raw/` is never exposed.

The demo jobs write directly to `curated/` because they generate their data.
A real pipeline would land source extracts in `raw/`, then transform them
into `curated/`.

## Object layout and partitioning

### Hive-style partitions

A partition is a folder named `column=value`. All rows of one partition share
that value, and the column is **not stored in the file**: it is read from
the path.

```mermaid
flowchart TB
    DF["DataFrame: 3,717 orders<br/>order_date from 2024-11-20 to 2024-12-05"]
    DF --> G["groupby(order_date)"]
    G --> P1["2024-11-20: 133 rows"]
    G --> P2["2024-11-21: 148 rows"]
    G --> P3["..."]
    G --> P16["2024-12-05: 134 rows"]
    P1 --> F1["curated/orders/order_date=2024-11-20/part-0000.parquet<br/>columns: order_id, customer_id, total_amount, status"]
    P2 --> F2["curated/orders/order_date=2024-11-21/part-0000.parquet"]
    P16 --> F16["curated/orders/order_date=2024-12-05/part-0000.parquet"]
```

Why partition by date:

- **Pruning:** a query with `WHERE order_date BETWEEN ...` only reads the
  matching folders. Athena bills by bytes scanned, so this cuts cost directly.
- **Idempotent reloads:** re-publishing a day replaces only that day's file.
- **Freshness:** a new day is a new folder; nothing else is rewritten.

The partition columns are declared twice, and governance checks they agree:

- in the descriptor: `partitionBy: [order_date]` (used by the SDK to write)
- in Terraform: `partition_keys = { orders = ["order_date"] }` (used for
  the Glue table)

The `contract-required` policy checks that each `partitionBy` column exists
in the contract model.

### Partition projection

On AWS, the Glue table does not list partitions. Instead it carries a
**projection** rule:

```
projection.enabled              = true
projection.order_date.type      = date
projection.order_date.format    = yyyy-MM-dd
projection.order_date.range     = 2020-01-01,NOW
projection.order_date.interval  = 1 DAYS
storage.location.template       = s3://dev-sales-orders-dp/curated/orders/order_date=${order_date}
```

At query time, Athena computes which dates the `WHERE` clause needs and
builds the paths itself. A partition written a second ago is queryable at
once, with no crawler and no `MSCK REPAIR TABLE`.

## File format and types

All output ports use **Apache Parquet**:

- **Columnar:** a query that reads 2 columns out of 5 reads about 2/5 of the data.
- **Typed:** the schema is stored in the file, so decimals stay decimals and
  dates stay dates.
- **Compressed:** much smaller than CSV or JSON.
- **Standard:** read by Athena, Spark, DuckDB, pandas, Redshift Spectrum,
  Snowflake...

The contract decides every column's type. The same contract feeds three
places, so they cannot disagree:

```mermaid
flowchart LR
    C["Contract field<br/>total_amount:<br/>type decimal<br/>precision 18, scale 2"]
    C -->|"SDK arrow_type()"| P["Parquet column<br/>decimal128(18,2)"]
    C -->|"module glue_type"| G["Glue column<br/>decimal(18,2)"]
    C -->|"SDK validate()"| V["Check before write<br/>required, minimum 0"]
```

| Contract type | Parquet (Arrow) | Glue / Athena |
|---|---|---|
| `string` | `string` | `string` |
| `date` | `date32` | `date` |
| `timestamp` | `timestamp[us]` | `timestamp` |
| `boolean` | `bool` | `boolean` |
| `integer` | `int32` | `int` |
| `long` | `int64` | `bigint` |
| `double` | `float64` | `double` |
| `decimal(p,s)` | `decimal128(p,s)` | `decimal(p,s)` |

Money is always `decimal`, never `double`. A float cannot represent `0.10`
exactly; sums of floats drift. The SDK converts each value to a Python
`Decimal`, rounds it half-up to the contract's scale, and writes a true
Parquet decimal.

Every object also has S3 metadata naming the contract it was written
against:

```
x-amz-meta-data-mesh-contract-id:      sales-orders-v1
x-amz-meta-data-mesh-contract-version: 1.0.0
```

## The catalog layer

Files alone are not a lake: consumers need to **find** data and know its
**schema**. The catalog provides both.

![Catalog built from descriptors and contracts: Glue on AWS, SDK catalog locally](images/catalog-layer.png)

Both paths produce the **same table names** from the **same files**:

| Table | Location | Columns | Partition | Contract |
|---|---|---|---|---|
| `sales_orders` | `s3://dev-sales-orders-dp/curated/orders/` | `order_id`, `customer_id`, `total_amount`, `status` | `order_date` | `sales-orders-v1` |
| `logistics_shipments` | `s3://dev-logistics-shipments-dp/curated/shipments/` | `shipment_id`, `order_id`, `carrier`, `delivery_days`, `shipping_fee`, `free_shipping` | `ship_date` | `logistics-shipments-v1` |
| `finance_daily_revenue` | `s3://dev-finance-revenue-dp/curated/daily_revenue/` | `order_count`, `gross_revenue`, `shipping_fees_collected`, `shipping_cost_absorbed`, `net_revenue` | `revenue_date` | `finance-revenue-v1` |

So a SQL query written against Athena runs unchanged on DuckDB locally.

The catalog is **built by the products, not by the platform**: each domain's
`terraform apply` registers its own tables. There is no crawler guessing
schemas from files, and no central team maintaining table definitions.

## Lineage between products

Products are built from other products. Each arrow is a subscription, filed
by the consumer in its own folder.

![Lineage between data products](images/lineage.png)

| Product | Built from | Job |
|---|---|---|
| `sales/orders` | Generated (simulates the order system) | `domains/sales/jobs/publish_orders.py` |
| `logistics/shipments` | `sales/orders` | `domains/logistics/jobs/publish_shipments.py` |
| `finance/revenue` | `sales/orders` + `logistics/shipments` | `domains/finance/jobs/publish_revenue.py` |

The jobs must run in this order, which `make demo-data` does. Each job reads
its inputs with `read_table()`, by catalog name, never by reaching into
another domain's code or bucket layout.

The contract can also record lineage at field level:
`shipments.order_id` has `references: sales-orders-v1.orders.order_id`.

## Security layers

Data in the lake is protected by several independent layers. A request must
pass all of them.

```mermaid
flowchart TB
    REQ["Request: GetObject<br/>curated/orders/order_date=2024-11-20/part-0000.parquet"]
    L1{"1. TLS?<br/>bucket policy DenyInsecureTransport"}
    L2{"2. Public?<br/>public access block, ACLs disabled"}
    L3{"3. Caller's IAM policy<br/>allows it? (bootstrap roles)"}
    L4{"4. Resource policy allows<br/>this role? (subscription grant)"}
    L5{"5. Prefix is curated/?<br/>raw/ is never granted"}
    L6{"6. KMS decrypt allowed<br/>via S3?"}
    OK["Object returned, decrypted"]
    NO["Access denied"]

    REQ --> L1
    L1 -->|"no TLS"| NO
    L1 -->|"TLS"| L2 --> L3
    L3 -->|"no"| NO
    L3 -->|"yes"| L4
    L4 -->|"not subscribed"| NO
    L4 -->|"subscribed"| L5
    L5 -->|"raw/"| NO
    L5 -->|"curated/"| L6
    L6 -->|"no"| NO
    L6 -->|"yes"| OK
```

| Layer | Set by | Protects against |
|---|---|---|
| Encryption at rest, SSE-KMS | Module | Reading the disks or a stray copy of the data |
| TLS only | Module (bucket policy) | Interception on the network |
| Public access block + no ACLs | Module | Accidental public exposure |
| IAM roles | Bootstrap | Teams writing outside their own buckets |
| Access point / bucket policy grants | Module, from subscriptions | Teams reading products they did not subscribe to |
| `curated/` only | Module | Consumers seeing staging data |
| Access mode `approval-required` | Producer's descriptor, checked by governance | Unapproved access to confidential data |
| Pseudonymization | Producer's job (salted SHA-256 on `customer_id`) | Re-identification of customers |
| Classification per field | Contract (`pii: true`, `classification`) | Unlabelled personal data (the contract schema requires it) |

On LocalStack, IAM is not enforced by default: the policies are created and
can be inspected, but requests are not refused. On AWS, every layer applies.

## Retention and versioning

```mermaid
stateDiagram-v2
    [*] --> Current: put_object
    Current --> Noncurrent: same key written again
    Noncurrent --> Deleted: after 90 days
    Current --> Expired: under raw/, after 30 days
    Expired --> [*]
    Deleted --> [*]
```

| Rule | Applies to | Effect |
|---|---|---|
| `expire-raw` | `raw/` | Objects deleted 30 days after creation |
| `expire-noncurrent-versions` | Whole bucket | A replaced version is kept 90 days, then deleted |
| Versioning | Whole bucket | A bad publish can be rolled back by restoring the previous version |

`curated/` objects never expire while they are current: the port keeps its
full history unless the domain deletes it.

## Contract versions and schema changes

The contract is a promise, so changing it follows rules
([naming convention](../governance/standards/naming-convention.md#contract-versions)):

| Change | Kind | What to do |
|---|---|---|
| Add an optional column | Compatible | New minor version (`1.1.0`) of the same contract file |
| Fix a description, add an enum value | Compatible | New minor or patch version |
| Remove or rename a column, narrow a type, remove an enum value | Breaking | New major: `orders-v2.yaml`, new output port, keep v1 for a deprecation period |

```mermaid
flowchart LR
    subgraph V1["During the migration"]
        P1["port orders-curated<br/>contract sales-orders-v1<br/>curated/orders/"]
        P2["port orders-v2-curated<br/>contract sales-orders-v2<br/>curated/orders_v2/"]
    end
    OLD["Existing consumers"] --> P1
    NEW["Migrated consumers"] --> P2
```

Two ports live side by side until every subscriber has moved; subscriptions
show exactly who still reads v1.

## Querying the lake

![Athena query path through the catalog and access points](images/query-path.png)

Step by step:

```mermaid
sequenceDiagram
    autonumber
    actor A as Analyst
    participant R as run_athena.py
    participant ATH as Athena (workgroup data-mesh-dev)
    participant G as Glue (data_mesh_dev)
    participant AP as Access points
    participant S3 as S3 buckets

    A->>R: free_shipping_impact.sql
    R->>ATH: StartQueryExecution(database data_mesh_dev)
    ATH->>G: GetTable sales_orders, logistics_shipments
    G-->>ATH: columns, location, projection rules
    ATH->>ATH: compute partitions 2024-11-20 to 2024-12-05
    ATH->>AP: GetObject on the needed partitions only
    AP->>S3: allowed for subscribed role
    S3-->>ATH: Parquet columns needed by the query
    ATH->>S3: write results to dev-platform-athena-results
    R->>ATH: GetQueryResults
    ATH-->>A: result table
```

Locally (`make query` with the `localstack` profile), `run_local.py` does the
same with DuckDB:

1. Finds the table names used in the SQL in `catalog()`.
2. Loads each one with `read_table()` into a DuckDB table.
3. Runs the unchanged SQL.

Result of the demo query:

| order_date | free_shipping | avg_basket | order_count | avg_delivery_days |
|---|---|---|---|---|
| 2024-11-20 | false | 60.18 | 133 | 2.6 |
| ... | false | ~56–61 | ~110–150 | ~2.6 |
| 2024-11-25 | true | 72.36 | 214 | 3.4 |
| ... | true | ~72–74 | ~200–265 | ~3.4–3.5 |
| 2024-12-03 | false | 56.44 | 145 | 2.6 |

The average basket rises from about 58 € to about 73 € during free shipping,
while deliveries slow down by almost a day. This answer needed two products
from two domains, joined by a team that owns neither.
