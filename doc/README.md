# Documentation

This folder explains how the demo is built on AWS: how the concepts map to
AWS resources, how the code is organised, how the platform works, how the
data products together form a distributed data lake on S3, and how to deploy
it to a real AWS account.

There are two kinds of diagrams:

- **Architecture diagrams** (`images/*.png`) use the official
  [AWS Architecture Icons](https://aws.amazon.com/architecture/icons/). They
  are generated from code: [`diagrams/generate.py`](diagrams/generate.py),
  using the [`diagrams`](https://diagrams.mingrammer.com/) library. To change
  one, edit the script and run `make docs-diagrams` (needs Graphviz).
- **Sequence, flow and data model diagrams** use
  [Mermaid](https://mermaid.js.org/), written inline in the Markdown. GitHub,
  GitLab and VS Code (with the *Markdown Preview Mermaid Support* extension)
  render them in place.

## Reading order

| # | Document | Read it to understand |
|---|---|---|
| 1 | [Concepts on AWS](01-concepts.md) | How the data mesh principles map to AWS resources, and every term used in this repo (the theory itself lives in the Dev Knowledge Base) |
| 2 | [Code architecture](02-code-architecture.md) | How the repository is split between teams, and which file depends on which |
| 3 | [The platform](03-platform.md) | How the platform is built: bootstrap, the `data-product-bucket` module, the catalog, the Python SDK, platform profiles |
| 4 | [The data lake](04-data-lake.md) | How the data lake is built from data products: buckets, prefixes, partitions, Parquet, types, catalog, access, retention |
| 5 | [Governance](05-governance.md) | Which rules exist, how they are checked, and how CI blocks a non-compliant pull request |
| 6 | [End-to-end flow](06-end-to-end.md) | The whole demo scenario, step by step, with sequence diagrams |
| 7 | [Running on AWS](07-aws.md) | Deploying the mesh to a real AWS account: prerequisites, naming, roles, state, cost, teardown |

## The big picture in one diagram

![Big picture: teams, platform, governance and AWS resources](images/big-picture.png)
