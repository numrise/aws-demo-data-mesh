# Security baseline for data product buckets

Owned by the governance guild, implemented by the platform team in
[`data-product-bucket`](../../platform/modules/data-product-bucket), and
checked in CI on every Terraform plan of every domain.

| # | Control | Policy |
|---|---|---|
| 1 | Every data product bucket is created through the platform module | `platform-module.rego` |
| 2 | Server-side encryption with KMS (`aws:kms`) | `encryption.rego` |
| 3 | Public access blocked at all four levels | `public-access.rego` |
| 4 | Mandatory tags: `data-mesh:domain`, `data-product`, `owner`, `cost-center` | `tagging.rego` |
| 5 | Name follows `<env>-<domain>-<product>-dp` | `naming.rego` |
| 6 | Every output port has a contract, and the contract matches the port | `contract-required.rego` |
| 7 | Every subscription targets an existing product that allows the consumer | `subscription.rego` |

Also guaranteed by the module, though not checked in CI:

- Versioning on; older versions expire after 90 days.
- TLS only (`aws:SecureTransport`).
- ACLs off (`BucketOwnerEnforced`).
- Consumers read `curated/` only, and only through the curated access point.

## Classifications

| Value | Meaning |
|---|---|
| `public` | May leave the company |
| `internal` | Any employee |
| `confidential` | Named consumers only: the product must use `access.mode: approval-required` |
| `pii-pseudonymized` | Contains pseudonymized personal data; each such field has `pii: true` |

## Changing the rules

Any domain can propose a rule change with a pull request on `governance/`.
The governance guild, which has one representative per domain, reviews it.
That is the "federated" part.
