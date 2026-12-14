# 5. Governance

Governance in a data mesh is **federated**: the rules are decided together by
representatives of every domain, and **enforced automatically** on every
domain. Nobody reviews a pull request by hand to check a bucket name; a
policy does it, the same way for everyone.

- [Who decides, who enforces](#who-decides-who-enforces)
- [Three kinds of checks](#three-kinds-of-checks)
- [How Conftest evaluates a Terraform plan](#how-conftest-evaluates-a-terraform-plan)
- [Infrastructure rules](#infrastructure-rules)
- [Product rules](#product-rules)
- [Subscription rules](#subscription-rules)
- [Contract schema](#contract-schema)
- [CI pipelines](#ci-pipelines)
- [Testing the policies](#testing-the-policies)
- [Changing a rule](#changing-a-rule)

## Who decides, who enforces

```mermaid
flowchart LR
    subgraph DECIDE["Decide (people)"]
        GG["Governance guild<br/>one representative per domain"]
    end
    subgraph WRITE["Write down (code)"]
        STD["standards/*.md<br/>human-readable rules"]
        REGO["policies/*.rego<br/>machine-checkable rules"]
        SCHEMA["data-contract-schema.json"]
    end
    subgraph BUILD["Build in (platform)"]
        MOD["data-product-bucket module<br/>compliant by default"]
    end
    subgraph ENFORCE["Enforce (CI)"]
        CI["governance-checks workflow<br/>on every pull request"]
    end

    GG --> STD --> REGO
    GG --> SCHEMA
    STD --> MOD
    REGO --> CI
    SCHEMA --> CI
```

Each rule exists in up to three places, and each place has a role:

| Place | Role | Example |
|---|---|---|
| `governance/standards/*.md` | Explains the rule and why it exists | "Bucket name follows `<env>-<domain>-<product>-dp`" |
| `platform/modules/data-product-bucket` | Makes following the rule the easy path | The module builds the name itself |
| `governance/policies/*.rego` | Blocks anything that breaks the rule, whatever produced it | `naming.rego` rejects `marketing-campaign-exports` |

The platform makes compliance **easy**; the policies make non-compliance
**impossible to merge**. A domain that bypasses the module (a raw
`aws_s3_bucket`) is still caught.

## Three kinds of checks

| Check | Tool | Input | Command |
|---|---|---|---|
| Contract schema | Python `jsonschema` | Each `contracts/*.yaml` | `make contracts` |
| Product consistency | Conftest, `--combine` | All descriptors, contracts and subscriptions **together** | `make products` |
| Infrastructure | Conftest | `terraform show -json` of each domain's plan | `make plans` |

`make govern` runs all three, in that order: the cheapest checks first.

```mermaid
flowchart LR
    PR["Pull request"] --> C1["1. contracts<br/>JSON Schema"]
    C1 -->|"pass"| C2["2. products<br/>Rego on YAML"]
    C2 -->|"pass"| C3["3. plans<br/>terraform plan + Rego"]
    C3 -->|"pass"| OK["Mergeable"]
    C1 -->|"fail"| KO["Blocked"]
    C2 -->|"fail"| KO
    C3 -->|"fail"| KO
```

## How Conftest evaluates a Terraform plan

[Conftest](https://www.conftest.dev/) runs [OPA](https://www.openpolicyagent.org/)
Rego policies against structured files. Each policy defines `deny` rules; any
message in `deny` is a failure.

```mermaid
sequenceDiagram
    autonumber
    participant MK as make plans
    participant TF as terraform
    participant CF as conftest
    participant POL as governance/policies

    MK->>TF: init (backend config)
    MK->>TF: plan -out=tfplan
    MK->>TF: show -json tfplan
    TF-->>MK: .build/plan-sales.json
    MK->>CF: test --all-namespaces plan-sales.json
    CF->>POL: load every .rego file
    CF->>CF: input = plan JSON, evaluate every deny rule
    CF-->>MK: list of deny messages (empty = pass)
```

Policies run on the **plan**, before anything exists in AWS. They see what
Terraform *would* create.

The parts of the plan JSON the policies use:

```json
{
  "resource_changes": [
    {
      "address": "module.orders_dp.aws_s3_bucket.dp",
      "module_address": "module.orders_dp",
      "type": "aws_s3_bucket",
      "name": "dp",
      "change": {
        "actions": ["create"],
        "after": { "bucket": "dev-sales-orders-dp", "tags": { "data-mesh:domain": "sales" } }
      }
    }
  ],
  "configuration": {
    "root_module": {
      "module_calls": {
        "orders_dp": {
          "source": "../../../platform/modules/data-product-bucket",
          "module": {
            "resources": [
              { "address": "aws_s3_bucket_public_access_block.dp",
                "expressions": { "bucket": { "references": ["aws_s3_bucket.dp.id", "aws_s3_bucket.dp"] } } }
            ]
          }
        }
      }
    }
  }
}
```

- `resource_changes`: **what** will change, with the final values (`after`).
- `configuration`: **how** it was written: module sources, and which
  resource references which.

### Linking a setting to its bucket

At plan time a bucket's id is not known yet, so the policies cannot match
`aws_s3_bucket_public_access_block.bucket` to a bucket by value. Instead,
[`lib.rego`](../governance/policies/lib.rego) uses the **configuration
references**:

```mermaid
flowchart LR
    RC["resource_change<br/>aws_s3_bucket_public_access_block.dp<br/>in module.orders_dp"]
    CFG["configuration of module orders_dp<br/>resource aws_s3_bucket_public_access_block.dp<br/>expressions.bucket.references"]
    REF["aws_s3_bucket.dp"]
    BK["resource_change<br/>aws_s3_bucket.dp<br/>in module.orders_dp"]

    RC -->|"config_of()"| CFG -->|"contains"| REF -->|"same module + same name"| BK
```

`lib.attached(type, bucket)` returns every resource of `type` whose
`bucket` argument references that bucket, in the same module. The
encryption and public access policies use it, so a public access block on
*another* bucket does not count.

### Helpers in `lib.rego`

| Helper | Returns |
|---|---|
| `managed_buckets` | Every `aws_s3_bucket` whose actions include `create` or `update` (buckets being deleted are ignored) |
| `module_of(rc)` | The resource's module address, or `""` at the root |
| `config_of(rc)` | The resource's configuration block |
| `targets_bucket(rc, bucket)` | True if `rc`'s `bucket` argument references `bucket` |
| `attached(type, bucket)` | Resources of `type` configuring `bucket` |
| `bucket_name(rc)` | The planned bucket name, or `<unknown at plan time>` |

## Infrastructure rules

Run on each domain's Terraform plan.

| Policy | Package | Denies when | Message example |
|---|---|---|---|
| [`platform-module.rego`](../governance/policies/platform-module.rego) | `datamesh.platform_module` | A bucket is not created by a module whose source ends in `platform/modules/data-product-bucket` (optionally `?ref=...`) | `data product buckets must be created with platform/modules/data-product-bucket, not a raw aws_s3_bucket` |
| [`naming.rego`](../governance/policies/naming.rego) | `datamesh.naming` | Bucket name does not match `^(dev\|prod)-[a-z]+-[a-z][a-z-]*-dp$` | `bucket name "marketing-campaign-exports" does not follow <env>-<domain>-<product>-dp` |
| [`tagging.rego`](../governance/policies/tagging.rego) | `datamesh.tagging` | A mandatory tag is missing or empty (in `tags` or `tags_all`), or `data-mesh:owner` is not an email | `S3 bucket is missing mandatory tags ["data-mesh:domain", ...]` |
| [`encryption.rego`](../governance/policies/encryption.rego) | `datamesh.encryption` | No SSE configuration with `aws:kms` or `aws:kms:dsse` is attached to the bucket | `bucket "..." has no SSE-KMS configuration` |
| [`public-access.rego`](../governance/policies/public-access.rego) | `datamesh.public_access` | No public access block with all four flags `true` is attached to the bucket | `must have an aws_s3_bucket_public_access_block with all four flags true` |

Example: the naming rule in full.

```rego
package datamesh.naming

import data.datamesh.lib
import rego.v1

bucket_pattern := `^(dev|prod)-[a-z]+-[a-z][a-z-]*-dp$`

deny contains msg if {
	some r in lib.managed_buckets          # for each bucket created or updated
	name := lib.bucket_name(r)             # its planned name
	not regex.match(bucket_pattern, name)  # that does not match
	msg := sprintf("[naming] %s: bucket name %q does not follow ...", [r.address, name])
}
```

Read it as: "for some managed bucket `r` whose name does not match the
pattern, add this message to `deny`". Every condition in the body must hold
for the message to be produced.

## Product rules

[`contract-required.rego`](../governance/policies/contract-required.rego),
package `datamesh.contract`.

These rules need several files at once (a descriptor **and** the contract it
references), so Conftest runs with `--combine`. The input becomes a list:

```json
[
  { "path": "domains/sales/data-product.yaml",     "contents": { "kind": "DataProduct", ... } },
  { "path": "domains/sales/contracts/orders-v1.yaml", "contents": { "id": "sales-orders-v1", ... } },
  { "path": "domains/logistics/subscriptions/sales-orders.yaml", "contents": { "kind": "Subscription", ... } }
]
```

```mermaid
flowchart TB
    D["domains/sales/data-product.yaml"]
    C["domains/sales/contracts/orders-v1.yaml"]

    D -->|"metadata.domain = sales<br/>lives in domains/sales/ ?"| R1["ownership"]
    D -->|"owner, description, slo,<br/>classifications, access.mode ?"| R2["descriptor fields"]
    D -->|"each port has a contract,<br/>and the file exists ?"| R3["contract present"]
    D -->|"port location ends with<br/>curated/MODEL/ ?"| R4["location format"]
    C -->|"id starts with sales-orders-v ?"| R5["contract id"]
    C -->|"info.owner = descriptor owner ?"| R6["contract owner"]
    C -->|"a server location =<br/>port location ?"| R7["location match"]
    C -->|"model MODEL exists ?<br/>partitionBy fields exist ?"| R8["model and partitions"]
    D -->|"confidential implies<br/>approval-required ?"| R9["access mode"]
```

| Rule | Why |
|---|---|
| **Ownership:** `metadata.domain` matches the folder (`domains/<domain>/data-product.yaml`) | A team cannot declare a product in another team's name |
| **Descriptor fields:** `metadata.owner`, `spec.description`, `spec.slo`, `spec.classifications`, `spec.access.mode` are present | Every product is documented, owned and classified |
| **Contract present:** every output port has `contract:` and the file exists | No port without an interface |
| **Contract id:** starts with `<domain>-<product>-v` | The contract belongs to this product |
| **Contract owner:** equals the descriptor's owner | One owner, not two |
| **Location match:** the port's location is one of the contract's `servers` | The contract describes this port, not another |
| **Location format:** `s3://<bucket>/curated/<model>/` | Consumers read only `curated/`; the SDK and the catalog derive the model from the path |
| **Model exists:** the contract has a model named like the last path segment | The table can be built |
| **Partitions exist:** each `partitionBy` column is a field of the model | The Glue partition key and the files agree |
| **Confidential needs approval:** a `confidential` product uses `access.mode: approval-required` | No self-service access to confidential data |

## Subscription rules

[`subscription.rego`](../governance/policies/subscription.rego), package
`datamesh.subscription`, same combined input.

```mermaid
flowchart TB
    S["Subscription<br/>domains/logistics/subscriptions/sales-orders.yaml"]
    Q1{"filed in the consumer's<br/>own folder?"}
    Q2{"purpose given?"}
    Q3{"data product exists?"}
    Q4{"output port exists?"}
    Q5{"every role is CONSUMER-data-producer<br/>or CONSUMER-analyst?"}
    Q6{"product access mode"}
    Q7{"consumer in<br/>approvedConsumers?"}
    OK["accepted"]
    KO["denied"]

    S --> Q1
    Q1 -->|"no"| KO
    Q1 -->|"yes"| Q2
    Q2 -->|"no"| KO
    Q2 -->|"yes"| Q3
    Q3 -->|"no"| KO
    Q3 -->|"yes"| Q4
    Q4 -->|"no"| KO
    Q4 -->|"yes"| Q5
    Q5 -->|"no"| KO
    Q5 -->|"yes"| Q6
    Q6 -->|"self-service"| OK
    Q6 -->|"approval-required"| Q7
    Q7 -->|"yes"| OK
    Q7 -->|"no"| KO
```

(The policy reports every failing rule at once; the chart only shows the
order to read them in.)

| Rule | Prevents |
|---|---|
| Own folder: path is `domains/<consumer>/subscriptions/` or `consumers/<consumer>/subscriptions/` | Filing a request on behalf of another team |
| Purpose required | Access without a stated reason (needed for audits) |
| Product and port exist | Typos that would silently grant nothing |
| Own roles only: `<consumer>-data-producer` or `<consumer>-analyst` | Granting access to another team's role |
| Approval: for `approval-required` products, the consumer is in `approvedConsumers` | Self-service access to confidential data |

### Who approves what

The producer stays in control without being in the consumer's pull request:

| Product access mode | Consumer does | Producer does |
|---|---|---|
| `self-service` | Adds a subscription in its folder | Nothing. The grant appears at its next apply |
| `approval-required` | Adds a subscription in its folder; CI fails until approved | Adds the consumer to `access.approvedConsumers` in its own descriptor (a PR it owns) |

In the demo, `finance/revenue` is confidential and only approves
`cross-domain-analytics`. If logistics subscribed, CI would answer:

```
[subscription] domains/logistics/subscriptions/finance-revenue.yaml:
"finance/revenue" needs approval; ask finance-data-team@example.com to add "logistics" to access.approvedConsumers
```

## Contract schema

[`data-contract-schema.json`](../governance/standards/data-contract-schema.json)
is a JSON Schema (draft 2020-12) on top of the
[Data Contract Specification](https://datacontract.com). A contract that
passes is still a valid DCS document, so tools like `datacontract-cli`
can use it.

| Requirement | Rule in the schema |
|---|---|
| Format version | `dataContractSpecification` is `1.1.x` |
| Id | `^[a-z]+-[a-z][a-z-]*-v[0-9]+$`, e.g. `sales-orders-v1` |
| Info | `title`, semantic `version`, `owner` email, `description` of 10+ characters, `contact.email` |
| Servers | At least one; `type: s3`, `format: parquet`, location `s3://<env>-<domain>-<product>-dp/curated/<model>/` |
| Terms | `usage` required |
| Models | At least one, `type: table`, with a `description` and at least one field |
| Field names | `snake_case` |
| Field types | `string`, `date`, `timestamp`, `boolean`, `integer`, `long`, `double`, `decimal` |
| Field description | Required on every field |
| Decimals | `precision` and `scale` required |
| Personal data | A field with `pii: true` must have `classification: pii-pseudonymized` |

[`validate_contracts.py`](../governance/tools/validate_contracts.py) prints
`PASS` or `FAIL` per file, with the path of each error:

```
FAIL domains/sales/contracts/orders-v1.yaml
     models/orders/fields/customer_id: 'classification' is a required property
```

## CI pipelines

Three workflows in [`.github/workflows/`](../.github/workflows):

```mermaid
flowchart TB
    PR["Pull request"]
    PR -->|"platform/**"| PCI["platform-ci"]
    PR -->|"domains/** or consumers/**"| DCI["domain-ci"]
    PR -->|"domains/**, consumers/** or governance/**"| GCI["governance-checks"]

    PCI --> P1["terraform fmt"]
    PCI --> P2["terraform validate: bootstrap, catalog, module"]
    PCI --> P3["terraform test: module (mocked AWS)"]
    PCI --> P4["compile SDK"]

    DCI --> D0["list domains changed in the PR"]
    D0 --> D1["per changed domain:<br/>fmt, validate, compile jobs"]

    GCI --> G1["policy unit tests (conftest verify)"]
    G1 --> G2["contracts (JSON Schema)"]
    G2 --> G3["products (conftest --combine)"]
    G3 --> G4["LocalStack service + bootstrap"]
    G4 --> G5["plans: every domain, conftest"]
    G5 --> G6["upload plan JSON as artifact"]
```

| Workflow | Owner of the code it checks | Purpose |
|---|---|---|
| `platform-ci` | Platform team | The module and SDK still work |
| `domain-ci` | Each domain | The changed domain's code is well-formed |
| `governance-checks` | Governance guild | The whole mesh still meets the rules |

![What governance-checks runs on a pull request](images/governance-ci.png)

`governance-checks` runs LocalStack as a service container, so it can run a
real `terraform plan` with no AWS credentials. It plans **every** domain, not
only the changed one: a new subscription in logistics changes the plan of
sales (a new grant), and that plan must pass too.

To make a failing check block merging, mark `governance-checks` as a
**required status check** in the branch protection of `main`.

### Governance blocking a pull request

```mermaid
sequenceDiagram
    autonumber
    actor M as Marketing team
    participant GH as GitHub
    participant CI as governance-checks
    participant CO as CODEOWNERS

    M->>GH: PR adds domains/marketing/ with a raw aws_s3_bucket
    GH->>CO: who owns domains/marketing/?
    CO-->>GH: nobody yet: platform must add the team
    GH->>CI: run on the PR
    CI->>CI: products: no contract, no SLO, wrong location
    CI->>CI: plans: raw bucket, bad name, no tags, AES256, no public block
    CI-->>GH: failed, one deny message per problem
    GH-->>M: merge blocked, each message says what to fix
```

`make demo-violation` reproduces this locally with
[`examples/rogue-domain`](../examples/rogue-domain).

## Testing the policies

Policies are code, so they have unit tests:
[`plan_policies_test.rego`](../governance/policies/plan_policies_test.rego)
and [`product_policies_test.rego`](../governance/policies/product_policies_test.rego).

```bash
make policy-test     # conftest verify --policy governance/policies
```

Each test feeds a small fixture through `with input as` and checks the
outcome:

```rego
test_rogue_bucket_name_denied if {
	count(naming.deny) == 1 with input as rogue
}
```

| Fixture | Used to check |
|---|---|
| `compliant` plan (module-made bucket with KMS, public block, tags) | Every infra policy passes |
| `rogue` plan (raw bucket, bad name, no tags, AES256, no public block) | Each infra policy fails exactly as expected |
| Patched copies (`json.patch`) | One change at a time: bad owner tag, tags via `default_tags`, deleted bucket |
| `orders` descriptor + contract | Every product rule passes, then each one fails on a targeted change |
| Subscriptions | Unknown product, other team's role, wrong folder, unapproved consumer, approved consumer |

## Changing a rule

```mermaid
flowchart LR
    A["Any domain opens a PR<br/>on governance/"] --> B["Rule + test + standard updated together"]
    B --> C["Guild reviews<br/>(CODEOWNERS: governance-guild)"]
    C --> D["governance-checks runs the new rule<br/>on every existing domain"]
    D -->|"existing domains fail"| E["Plan migration first,<br/>or adjust the rule"]
    D -->|"all pass"| F["Merge: rule applies<br/>to every future PR"]
```

Because the new rule runs on every domain in the same pull request, the guild
sees at once which domains it would break, before it is enforced.
