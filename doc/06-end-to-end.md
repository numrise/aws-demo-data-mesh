# 6. End-to-end flow

This page follows the demo scenario from an empty LocalStack to a
cross-domain answer, showing at each step who acts, what runs, and what
changes in S3.

```mermaid
flowchart LR
    S1["1. Platform<br/>bootstrap"] --> S2["2. Sales<br/>opens a PR"]
    S2 --> S3["3. CI<br/>governance"]
    S3 --> S4["4. Merge<br/>and apply"]
    S4 --> S5["5. Sales<br/>publishes"]
    S5 --> S6["6. Logistics<br/>subscribes"]
    S6 --> S7["7. Analyst<br/>queries"]
    S7 --> S8["8. Rogue PR<br/>rejected"]
```

| Step | Make target | Actor |
|---|---|---|
| 1 | `make up bootstrap catalog` | Platform team |
| 2–3 | `make govern` | Sales, then CI |
| 4 | `make deploy-domains` | CI after merge (here: you) |
| 5 | `make demo-data` | Sales' job (then logistics' and finance's) |
| 6 | (subscription files already in the repo) | Logistics |
| 7 | `make query`, `make query-net` | Analyst |
| 8 | `make demo-violation` | A rogue team, then CI |

`make demo` runs steps 1 to 7 in one go.

## Step 1: the platform bootstraps

```mermaid
sequenceDiagram
    autonumber
    actor P as Platform team
    participant MK as Makefile
    participant LS as LocalStack
    participant TF as terraform (bootstrap)

    P->>MK: make up
    MK->>LS: docker compose up --wait
    LS-->>MK: healthy (S3, IAM, STS, KMS)
    P->>MK: make bootstrap
    MK->>TF: init (local state) and apply
    TF->>LS: create bucket dev-platform-tfstate (versioned, KMS, private)
    TF->>LS: create 8 IAM roles + inline policies
    TF-->>P: Apply complete, 20 resources
    P->>MK: make catalog
    MK-->>P: skipped on localstack profile (Glue database + Athena workgroup on AWS)
```

After this step, any domain can run `terraform init` against the shared state
bucket, and the IAM roles that subscriptions will reference exist.

## Step 2: sales opens a pull request

Sales adds three files in its own folder. The infrastructure part is one
module call:

```mermaid
flowchart LR
    subgraph PRFILES["Pull request: domains/sales/ only"]
        F1["terraform/main.tf<br/>module orders_dp"]
        F2["data-product.yaml<br/>port orders-curated"]
        F3["contracts/orders-v1.yaml<br/>model orders, 5 fields"]
    end
    F1 -->|"contract_file"| F3
    F2 -->|"contract"| F3
```

The team writes **what** it publishes (descriptor, contract) and **who owns
it** (owner, cost center). It does not write encryption, policies, lifecycle
rules or Glue columns: the platform derives them.

## Step 3: CI checks the pull request

```mermaid
sequenceDiagram
    autonumber
    participant GH as GitHub
    participant CI as governance-checks
    participant PY as validate_contracts.py
    participant CF as conftest
    participant TF as terraform

    GH->>CI: PR touches domains/sales/
    CI->>CF: verify (policy unit tests)
    CF-->>CI: 23 passed
    CI->>PY: every contract vs data-contract-schema.json
    PY-->>CI: 3 PASS
    CI->>CF: test --combine descriptors + contracts + subscriptions
    CF-->>CI: no deny
    loop each domain
        CI->>TF: plan, show -json
        CI->>CF: test plan.json
        CF-->>CI: no deny
    end
    CI-->>GH: all green
```

## Step 4: merge and apply

`make deploy-domains` applies each domain's stack. For sales:

![Resources created by the data-product-bucket module](images/module-resources.png)

What happens during `terraform apply`:

```mermaid
sequenceDiagram
    autonumber
    participant TF as terraform (domains/sales)
    participant MOD as data-product-bucket
    participant FS as repo files
    participant LS as LocalStack

    TF->>LS: init: state key domains/sales/terraform.tfstate
    TF->>MOD: domain=sales, data_product=orders, ...
    MOD->>FS: read contracts/orders-v1.yaml
    MOD->>FS: scan */subscriptions/*.yaml
    FS-->>MOD: 3 subscriptions target sales/orders
    MOD->>LS: STS GetCallerIdentity (account id for role ARNs)
    MOD->>LS: create bucket dev-sales-orders-dp + tags
    MOD->>LS: versioning, SSE-KMS, public access block, ownership, lifecycle
    MOD->>LS: bucket policy: TLS only + read grant for 4 roles on curated/*
    Note over MOD,LS: on aws / localstack-pro: also access point<br/>dev-sales-orders-dp-curated and Glue table sales_orders
    TF-->>TF: Apply complete, 7 resources
```

You can inspect the result:

```bash
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
aws --endpoint-url http://localhost:4566 s3api get-bucket-tagging    --bucket dev-sales-orders-dp
aws --endpoint-url http://localhost:4566 s3api get-bucket-encryption --bucket dev-sales-orders-dp
aws --endpoint-url http://localhost:4566 s3api get-bucket-policy     --bucket dev-sales-orders-dp
```

The bucket policy's `AllowSubscribedConsumersToReadCurated` statement lists:

```
arn:aws:iam::000000000000:role/logistics-data-producer
arn:aws:iam::000000000000:role/logistics-analyst
arn:aws:iam::000000000000:role/finance-data-producer
arn:aws:iam::000000000000:role/cross-domain-analytics-analyst
```

None of these names appear in sales' folder: they come from the other teams'
subscription files.

## Step 5: sales publishes data

```mermaid
sequenceDiagram
    autonumber
    participant J as publish_orders.py
    participant SDK as datamesh_sdk.publish
    participant S3 as dev-sales-orders-dp

    J->>J: generate 3,717 orders, 2024-11-20 to 2024-12-05<br/>pseudonymize customer_id (salted SHA-256)
    J->>SDK: publish(df, domains/sales, "orders-curated")
    SDK->>SDK: load descriptor + contract sales-orders-v1
    SDK->>SDK: validate: columns, required, unique order_id,<br/>status enum, total_amount >= 0
    SDK->>SDK: Arrow schema from contract (decimal128(18,2) ...)
    loop 16 dates
        SDK->>S3: put curated/orders/order_date=DATE/part-0000.parquet
    end
    SDK-->>J: 16 keys
```

Then `make demo-data` runs the two downstream jobs, which are consumers as
well as producers:

```mermaid
flowchart LR
    SO[("sales_orders<br/>3,717 rows, 16 partitions")]
    LJ["publish_shipments.py<br/>read_table(sales_orders)<br/>ship shipped + returned orders"]
    LS[("logistics_shipments<br/>2,861 rows, 17 partitions")]
    FJ["publish_revenue.py<br/>read_table x2, join on order_id<br/>group by day"]
    FR[("finance_daily_revenue<br/>16 rows, 16 partitions")]

    SO --> LJ --> LS
    SO --> FJ
    LS --> FJ --> FR
```

Shipments have 17 partitions for 16 order days because a parcel can ship the
day after the order: orders of 2024-12-05 can ship on 2024-12-06.

## Step 6: logistics subscribes

Logistics needs sales' orders. It does **not** edit `domains/sales/`:

```mermaid
sequenceDiagram
    autonumber
    actor L as Logistics team
    participant GH as GitHub
    participant CI as governance-checks
    participant TF as terraform (domains/sales)

    L->>GH: PR adds domains/logistics/subscriptions/sales-orders.yaml
    Note over GH: CODEOWNERS: logistics-data-team approves<br/>(their own folder)
    GH->>CI: run
    CI->>CI: subscription rules: own folder, purpose,<br/>product + port exist, own roles,<br/>sales/orders is self-service
    CI->>CI: plan of sales now shows a new grant: policies pass
    CI-->>GH: green
    GH->>GH: merge
    GH->>TF: apply domains/sales (CI or next deploy)
    TF->>TF: module finds the new subscription
    TF-->>L: logistics roles can now read curated/orders/
```

The subscription file:

```yaml
apiVersion: datamesh.example.com/v1
kind: Subscription
metadata:
  consumer: logistics
  owner: logistics-data-team@example.com
spec:
  dataProduct: sales/orders
  outputPort: orders-curated
  principals: [logistics-data-producer, logistics-analyst]
  purpose: "Create one shipment per paid order and measure delivery times"
```

For finance's confidential product the same flow applies, but CI stays red
until finance adds the consumer to `access.approvedConsumers` in its own
descriptor.

## Step 7: the analyst answers the business question

**Question (Black Week 2024):** did the free shipping offer (2024-11-25 to
2024-12-02) raise the average basket? What did it do to delivery times?

```sql
SELECT
  o.order_date,
  bool_or(s.free_shipping)       AS free_shipping,
  round(avg(o.total_amount), 2)  AS avg_basket,
  count(*)                       AS order_count,
  round(avg(s.delivery_days), 1) AS avg_delivery_days
FROM sales_orders o
JOIN logistics_shipments s ON o.order_id = s.order_id
WHERE o.order_date BETWEEN date '2024-11-20' AND date '2024-12-05'
GROUP BY o.order_date
ORDER BY o.order_date;
```

```mermaid
sequenceDiagram
    autonumber
    actor A as Analyst
    participant RL as run_local.py
    participant SDK as datamesh_sdk
    participant S3 as LocalStack S3
    participant DB as DuckDB

    A->>RL: make query
    RL->>SDK: catalog()
    SDK-->>RL: sales_orders, logistics_shipments, finance_daily_revenue
    RL->>RL: tables named in the SQL: sales_orders, logistics_shipments
    RL->>SDK: read_table(sales_orders)
    SDK->>S3: list + get curated/orders/**/*.parquet
    RL->>SDK: read_table(logistics_shipments)
    SDK->>S3: list + get curated/shipments/**/*.parquet
    RL->>DB: CREATE TABLE ... for each
    RL->>DB: run the unchanged SQL
    DB-->>A: one row per day
```

**Answer:**

```mermaid
xychart-beta
    title "Average basket per day (EUR)"
    x-axis ["11-20","11-21","11-22","11-23","11-24","11-25","11-26","11-27","11-28","11-29","11-30","12-01","12-02","12-03","12-04","12-05"]
    y-axis "EUR" 50 --> 80
    bar [60.18,56.26,56.01,59.5,56.52,72.36,74.23,71.85,73.3,72.15,73.07,74.47,73.41,56.44,59.0,61.44]
```

- The average basket rises from about **58 €** to about **73 €** during the
  offer (+25%), and orders per day nearly double.
- Delivery time goes from **2.6** to **3.4–3.5 days**: logistics absorbed the
  peak, but more slowly.

`make query-net` adds finance's confidential product to see whether the
offer paid for itself: net revenue per day is about 19,600 € with free
shipping against 9,800 € without, after about 1,050 € a day of absorbed
shipping costs.

The analyst used three products from three domains, by catalog name only,
without asking any of those teams for anything.

## Step 8: a non-compliant pull request is rejected

`make demo-violation` plays a "marketing" team that skips the platform
([`examples/rogue-domain`](../examples/rogue-domain)):

```hcl
resource "aws_s3_bucket" "exports" {
  bucket = "marketing-campaign-exports"
}
resource "aws_s3_bucket_server_side_encryption_configuration" "exports" {
  bucket = aws_s3_bucket.exports.id
  rule { apply_server_side_encryption_by_default { sse_algorithm = "AES256" } }
}
```

```mermaid
flowchart LR
    R["rogue PR"] --> P1["platform-module: raw aws_s3_bucket"]
    R --> P2["naming: marketing-campaign-exports"]
    R --> P3["tagging: no data-mesh tags"]
    R --> P4["encryption: AES256, not KMS"]
    R --> P5["public-access: no block"]
    R --> P6["contract: port without contract,<br/>location not curated/"]
    R --> P7["descriptor: no slo, no access.mode"]
    R --> P8["subscription: no purpose,<br/>another team's role,<br/>confidential product not approved"]
    P1 & P2 & P3 & P4 & P5 & P6 & P7 & P8 --> X["CI red: merge blocked"]
```

Each message names the resource or file, the rule, and what to do. The
team's fix is the same as everyone's: call the platform module, write a
contract, and ask finance for approval.

## What each principle looked like in the run

| Principle | Moment in the scenario |
|---|---|
| Domain ownership | Steps 2 and 6: every PR touches only its own team's folder |
| Data as a product | Step 5: data checked against the contract before it is published; step 7: consumed by name, with a known schema |
| Self-serve platform | Step 4: 7 resources from a 10-line module call; step 5: one `publish()` call |
| Federated governance | Steps 3 and 8: the same rules, run automatically, for every team |
