# 7. Running on a real AWS account

The same Terraform, SDK and policies run on LocalStack and on a real AWS
account. This page covers what changes on AWS, what you need, how to run the
scenario, and how to remove everything afterwards.

- [What changes on AWS](#what-changes-on-aws)
- [Prerequisites](#prerequisites)
- [Run the scenario](#run-the-scenario)
- [What gets created](#what-gets-created)
- [Access on AWS: roles and access points](#access-on-aws-roles-and-access-points)
- [Terraform state](#terraform-state)
- [Tear down](#tear-down)
- [Troubleshooting](#troubleshooting)

## What changes on AWS

| | `TARGET=localstack` | `TARGET=aws` |
|---|---|---|
| Credentials | Fake (`test`/`test`), endpoint `http://localhost:4566` | Your credential chain (`AWS_PROFILE`, IAM Identity Center, environment) |
| Account guard | None | `AWS_ACCOUNT_ID` is required; `make check` and every provider's `allowed_account_ids` refuse any other account |
| Bucket names | Logical names: `dev-sales-orders-dp` | Account regional namespace: `dev-sales-orders-dp-<account>-<region>-an` |
| Terraform approval | `-auto-approve` | Terraform shows each plan and waits for `yes` (`AUTO_APPROVE=1` to skip) |
| Who writes and reads | The caller | Producer jobs assume `<domain>-data-producer`; queries assume `cross-domain-analytics-analyst` |
| How Athena reads a product | – (community) / access point (Pro) | Through the product's access point alias, so only subscribers can read |
| Bootstrap state | `platform/bootstrap/terraform.localstack.tfstate` | `platform/bootstrap/terraform.aws.tfstate` |

### Bucket names: the account regional namespace

S3 general purpose bucket names are global by default: `dev-sales-orders-dp`
may already belong to another account. On AWS the platform creates every
bucket in the
[account regional namespace](https://docs.aws.amazon.com/AmazonS3/latest/userguide/gpbucketnamespaces.html):
the name ends with `-<account-id>-<region>-an`, and only your account can
create names with that suffix.

Descriptors, contracts and policies keep the **logical** name
(`s3://dev-sales-orders-dp/curated/orders/`). The physical name is derived
the same way in three places:

- the `data-product-bucket` module (`bucket_name`, `bucket_namespace = "account-regional"`), with output `logical_bucket_name`
- the bootstrap and catalog stacks (state and Athena results buckets)
- the SDK, `datamesh_sdk.physical_bucket()`, which adds the suffix when `DATA_MESH_PLATFORM_PROFILE=aws`

The naming policy accepts both forms.

## Prerequisites

- An AWS account you can experiment in (a sandbox account in an AWS
  Organization is ideal), and its 12-digit account ID.
- Credentials for a principal that can manage S3 (buckets, access points,
  policies), IAM roles and inline policies, Glue databases and tables, Athena
  workgroups, and call `sts:AssumeRole` on the roles the bootstrap creates.
  An administrator role in a sandbox account is the simplest choice.
- Terraform ≥ 1.10 (the stacks require AWS provider ≥ 6.37, which adds
  `bucket_namespace`), Conftest, Python ≥ 3.10 (`make install`).
- One Region for the whole mesh, for example `eu-west-1`.

Cost: the scenario stores a few MB in S3 and Athena scans a few MB per query.
Nothing runs between commands (no clusters, no crawlers), but S3 storage is
billed until you [tear down](#tear-down).

## Run the scenario

```bash
# 1. Credentials, e.g. with IAM Identity Center:
aws sso login --profile sandbox

# 2. Pin the account and the Region for every target:
export TARGET=aws AWS_PROFILE=sandbox AWS_ACCOUNT_ID=111122223333 AWS_REGION=eu-west-1

# 3. Check the identity, then run everything (Terraform asks before each apply):
make check
make demo
```

`make demo TARGET=aws` runs the same steps as on LocalStack, without
starting LocalStack:

| Step | Target | Who in real life |
|---|---|---|
| State bucket and base IAM roles | `make bootstrap` | Platform team, once |
| Glue database, Athena workgroup, results bucket | `make catalog` | Platform team |
| Contracts, descriptors, subscriptions, plan policies | `make govern` | CI, on every pull request |
| Every domain's Terraform | `make deploy-domains` | Each domain, after merge |
| Producer jobs, each with its producer role | `make demo-data` | Each domain's pipeline |
| Cross-domain queries with the analyst role | `make query query-net` | Analytics team |

Run one target at a time to follow the demo script in the
[README](../README.md#demo-script).

## What gets created

| Stack | Resources |
|---|---|
| `platform/bootstrap` | `dev-platform-tfstate-<account>-<region>-an` (versioned, SSE-KMS, private); IAM roles `<domain>-data-producer` and `<domain>-analyst` for `sales`, `logistics`, `finance`, `cross-domain-analytics` |
| `platform/catalog` | Glue database `data_mesh_dev`; bucket `dev-platform-athena-results-<account>-<region>-an` (results expire after 7 days); Athena workgroup `data-mesh-dev` |
| `domains/<domain>/terraform` | Per data product: bucket `dev-<domain>-<product>-dp-<account>-<region>-an` with versioning, SSE-KMS, public access block, lifecycle, TLS-only policy; access point `dev-<domain>-<product>-dp-curated`; one Glue table per contract model |

Every resource is tagged `data-mesh:managed-by = terraform`, and data
product resources also carry the domain, owner and cost-center tags, so
they can be listed and their cost split per domain with tag-based tools
(Resource Groups, cost allocation tags).

## Access on AWS: roles and access points

On LocalStack IAM is not enforced, so the demo only shows the policies. On AWS
they decide every request:

1. `make demo-data` runs each job with `DATA_MESH_ROLE=<domain>-data-producer`.
   The SDK assumes that role, which may write only to
   `dev-<domain>-*-dp-<account>-<region>-an`.
2. Each product's Glue tables point at its **access point alias**, not at the
   bucket. Athena reads through the access point, whose policy lists only the
   roles from subscriptions. The bucket itself delegates reads to access
   points of the account.
3. `make query` runs with `DATA_MESH_ROLE=cross-domain-analytics-analyst`,
   which may read through access points, use the catalog and Athena, and
   write to the Athena results bucket.

To see governance at work, run the net-effect query with `logistics-analyst`.
That role has no subscription to finance's confidential revenue product
(finance requires approval, and only `cross-domain-analytics` is approved),
so Athena is expected to fail with an access denied error:

```bash
cd consumers/cross-domain-analytics
DATA_MESH_ROLE=logistics-analyst ../../.venv/bin/python run_athena.py athena_queries/free_shipping_net_effect.sql dev
```

## Terraform state

- Domain, catalog and platform stacks keep their state in the S3 state bucket,
  with S3 native locking (`use_lockfile = true`). The Makefile passes the
  bucket and Region to `terraform init`, so no file needs editing.
- The bootstrap stack creates that bucket, so its own state is local:
  `platform/bootstrap/terraform.aws.tfstate`. It is git-ignored. **Keep a
  copy**: without it Terraform no longer knows the state bucket and the IAM
  roles. `make clean` never deletes it.
- To move it into S3 once the bucket exists, add a `backend "s3"` block with
  `key = "platform/bootstrap/terraform.tfstate"` in
  [`platform/bootstrap/main.tf`](../platform/bootstrap/main.tf) and run
  `terraform init -migrate-state` with the same `-backend-config` options as
  the other stacks.

## Tear down

```bash
make destroy TARGET=aws AWS_ACCOUNT_ID=111122223333 AWS_REGION=eu-west-1
```

Buckets are versioned and hold data, so each stack is first re-applied with
`force_destroy=true`, then destroyed: domains, then the catalog, then the
bootstrap (which holds the other stacks' state). Terraform asks for
confirmation at each step.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `TARGET=aws needs AWS_ACCOUNT_ID and AWS_REGION` | Export both, or pass them to `make` |
| `Credentials are for account …, not AWS_ACCOUNT_ID=…` | Wrong `AWS_PROFILE`, or expired session: `aws sso login` |
| `AccessDenied` on `sts:AssumeRole` in a job | Run `make bootstrap` first; your principal needs `sts:AssumeRole` on the data mesh roles |
| Athena `Access Denied` on a table | The role has no subscription to that product (expected), or the domain was not re-applied after the subscription was added: `make deploy-domains` |
| Changing `AWS_REGION` after a deployment | Bucket names contain the Region: run `make destroy` in the old Region first |
| `Unsupported argument: bucket_namespace` | AWS provider older than 6.37: `terraform init -upgrade` |

The GitHub workflows still plan against LocalStack on pull requests. Applying
from CI to AWS needs a deployment role trusted through GitHub OIDC, which this
demo does not create.
