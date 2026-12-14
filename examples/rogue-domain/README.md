# Rogue domain: a pull request that governance must reject

This folder plays a "marketing" team that skips the platform. Use it at the
governance step of the demo:

```bash
make demo-violation
```

What goes wrong, and which policy catches it:

| Problem | Policy |
|---|---|
| Raw `aws_s3_bucket` instead of the platform module | `platform-module.rego` |
| Bucket name `marketing-campaign-exports` | `naming.rego` |
| No `data-mesh:*` tags | `tagging.rego` |
| AES256 instead of KMS | `encryption.rego` |
| No public access block | `public-access.rego` |
| Output port without a contract, no SLO, no access mode | `contract-required.rego` |
| Subscription to a confidential product it was not approved for, using another team's role | `subscription.rego` |

To play it as a real pull request, copy it to `domains/marketing/` on a branch
and open the PR: the `governance-checks` workflow fails for the same reasons.
