# Module `data-product-bucket`

Owned by the **platform team**. It turns a data product declaration into an
S3 output port that meets the [security baseline](../../../governance/standards/security-baseline.md).

## What a domain gets without asking for it

| Control | How |
|---|---|
| Naming | `<env>-<domain>-<product>-dp` |
| Mandatory tags | `data-mesh:domain`, `data-product`, `environment`, `owner`, `cost-center`, `managed-by` |
| Encryption | SSE-KMS by default, S3 Bucket Key on |
| Versioning | On; older versions expire after 90 days |
| Public access | Blocked at all four levels, ACLs off (`BucketOwnerEnforced`) |
| TLS | The bucket policy refuses plain HTTP |
| Lifecycle | `raw/` expires after 30 days; `curated/` is kept |
| Output port | One S3 access point `<logical bucket name>-curated`, readable only by subscribed consumers; Glue tables point at its alias |
| Catalog | One Glue table `<domain>_<model>` per contract model, with date partition projection |

None of these can be switched off from the module's inputs: that is on purpose.

## Usage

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

In a real organisation `source` would point to a tagged release, for example
`git::https://github.com/example-org/data-mesh-s3-demo.git//platform/modules/data-product-bucket?ref=v1.0.0`.

## Consumer access: subscriptions

Consumers never edit the producer's folder. They add a file to their own
folder, `domains/<consumer>/subscriptions/` or `consumers/<consumer>/subscriptions/`:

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
  purpose: "Build shipments from paid orders"
```

The module scans these files and grants read access on `curated/` to the
listed IAM roles when the producer next applies. Governance checks in CI that
the product exists and that its access mode allows the consumer.

## Platform profiles

| `platform_profile` | Access points | Glue tables | Use with |
|---|---|---|---|
| `aws` (default) | yes | yes | a real AWS account |
| `localstack-pro` | yes | yes | LocalStack Pro |
| `localstack` | no: grants go on the bucket policy | no | LocalStack community |

## Inputs

| Name | Required | Description |
|---|---|---|
| `domain` | yes | Owning domain, lowercase letters |
| `data_product` | yes | Product name, lowercase letters and hyphens |
| `owner` | yes | Owning team's email |
| `cost_center` | yes | `CC-1234` |
| `environment` | no | `dev` (default) or `prod` |
| `contract_file` | no | Data contract; each model becomes a Glue table |
| `partition_keys` | no | Date partition columns per model |
| `read_principals` | no | Extra reader role ARNs, outside subscriptions |
| `platform_profile` | no | `aws`, `localstack` or `localstack-pro` |
| `repo_root` | no | Root scanned for subscriptions (tests) |

## Outputs

`bucket_name`, `bucket_arn`, `curated_uri`, `curated_access_point`,
`read_principals`, `catalog_tables`.

## Tests

```bash
terraform -chdir=platform/modules/data-product-bucket init -backend=false
terraform -chdir=platform/modules/data-product-bucket test
```

The tests use `mock_provider`: no AWS account and no LocalStack needed.
