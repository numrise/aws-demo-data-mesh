#!/usr/bin/env python3
"""Generate the architecture diagrams of doc/ with the official AWS icons.

Uses the `diagrams` library (https://diagrams.mingrammer.com), which bundles
the AWS Architecture Icons. Output: doc/images/*.png

    make docs-diagrams
or
    pip install -r doc/diagrams/requirements.txt   # also needs Graphviz (`dot`)
    python doc/diagrams/generate.py
"""

from pathlib import Path

from diagrams import Cluster, Diagram, Edge
from diagrams.aws.analytics import Athena, GlueDataCatalog
from diagrams.aws.general import GenericDatabase, User, Users
from diagrams.aws.security import KMS, IAMAWSSts, IAMPermissions, IAMRole
from diagrams.aws.storage import S3AccessPoints, SimpleStorageServiceS3Bucket as Bucket
from diagrams.onprem.ci import GithubActions
from diagrams.onprem.container import Docker
from diagrams.onprem.iac import Terraform
from diagrams.onprem.vcs import Github
from diagrams.programming.language import Python

OUT = Path(__file__).resolve().parents[1] / "images"

GRAPH = {"fontsize": "20", "fontname": "Helvetica", "pad": "0.4", "nodesep": "0.6", "ranksep": "1.1", "splines": "spline"}
NODE = {"fontsize": "12", "fontname": "Helvetica"}
EDGE = {"fontsize": "11", "fontname": "Helvetica"}

# AWS group colours (AWS Architecture Icons guidelines)
AWS_CLOUD = {"bgcolor": "#FFFFFF", "pencolor": "#232F3E", "fontcolor": "#232F3E", "penwidth": "2", "fontsize": "14", "style": "rounded"}
PLATFORM = {"bgcolor": "#F2F7FF", "pencolor": "#147EBA", "fontsize": "14", "style": "rounded"}
DOMAIN = {"bgcolor": "#F1FAF1", "pencolor": "#7AA116", "fontsize": "14", "style": "rounded"}
CONSUMER = {"bgcolor": "#FFF8F0", "pencolor": "#ED7100", "fontsize": "14", "style": "rounded"}
GOVERN = {"bgcolor": "#FBF2FF", "pencolor": "#8C4FFF", "fontsize": "14", "style": "rounded"}
NEUTRAL = {"bgcolor": "#FAFAFA", "pencolor": "#879196", "fontsize": "13", "style": "rounded,dashed"}


def diagram(name: str, title: str, direction: str = "LR"):
    return Diagram(
        title,
        filename=str(OUT / name),
        outformat="png",
        show=False,
        direction=direction,
        graph_attr=GRAPH,
        node_attr=NODE,
        edge_attr=EDGE,
    )


def big_picture():
    with diagram("big-picture", "Data mesh on S3: the big picture"):
        with Cluster("governance/  (guild)", graph_attr=GOVERN):
            policies = GithubActions("Rego policies\nchecked on every PR")

        with Cluster("domains/  (domain teams)", graph_attr=DOMAIN):
            teams = [Users("sales"), Users("logistics"), Users("finance")]

        with Cluster("platform/  (platform team)", graph_attr=PLATFORM):
            module = Terraform("data-product-bucket\nmodule")
            sdk = Python("datamesh_sdk")

        with Cluster("AWS Cloud", graph_attr=AWS_CLOUD):
            with Cluster("Data products (output ports)", graph_attr=NEUTRAL):
                buckets = [
                    Bucket("dev-sales-orders-dp"),
                    Bucket("dev-logistics-shipments-dp"),
                    Bucket("dev-finance-revenue-dp"),
                ]
            catalog = GlueDataCatalog("Glue Data Catalog\ndata_mesh_dev")
            athena = Athena("Athena\ndata-mesh-dev")

        with Cluster("consumers/", graph_attr=CONSUMER):
            analytics = User("cross-domain\nanalytics")

        policies >> Edge(style="dotted", color="#8C4FFF") >> teams
        teams >> Edge(color="#7AA116") >> module
        teams >> Edge(color="#7AA116", style="dashed") >> sdk
        module >> Edge(label="creates", color="#147EBA") >> buckets[1]
        module >> Edge(color="#147EBA") >> [buckets[0], buckets[2]]
        module >> Edge(label="registers tables", color="#147EBA") >> catalog
        sdk >> Edge(label="publish()", style="dashed") >> buckets[1]
        analytics >> Edge(label="SQL", color="#ED7100") >> athena
        athena >> Edge(color="#ED7100") >> catalog
        athena >> Edge(label="reads curated/", color="#ED7100") >> buckets


def state_stacks():
    with diagram("terraform-state", "Terraform stacks and their state"):
        with Cluster("Developer laptop / CI runner", graph_attr=NEUTRAL):
            boot = Terraform("platform/bootstrap\n(local state)")
            cat = Terraform("platform/catalog")
            with Cluster("one stack per domain", graph_attr=DOMAIN):
                s = Terraform("domains/sales")
                lg = Terraform("domains/logistics")
                f = Terraform("domains/finance")
        with Cluster("AWS Cloud", graph_attr=AWS_CLOUD):
            state = Bucket("dev-platform-tfstate\nversioned, KMS, S3 lock files")
            kms = KMS("aws/s3 key")
        boot >> Edge(label="creates", color="#147EBA") >> state
        state - Edge(style="dotted") - kms
        cat >> Edge(label="platform/catalog/terraform.tfstate") >> state
        s >> Edge(label="domains/sales/...") >> state
        lg >> Edge(label="domains/logistics/...") >> state
        f >> Edge(label="domains/finance/...") >> state


def platform_overview():
    with diagram("platform-overview", "What the platform builds"):
        with Cluster("platform/", graph_attr=PLATFORM):
            boot = Terraform("bootstrap\n(once)")
            cat = Terraform("catalog\n(once)")
            module = Terraform("data-product-bucket\n(per product)")
            sdk = Python("datamesh_sdk\n(jobs, consumers)")

        with Cluster("AWS Cloud", graph_attr=AWS_CLOUD):
            with Cluster("Foundations", graph_attr=NEUTRAL):
                state = Bucket("dev-platform-tfstate")
                roles = IAMRole("<domain>-data-producer\n<domain>-analyst")
            with Cluster("Shared catalog & query", graph_attr=NEUTRAL):
                glue = GlueDataCatalog("Glue database\ndata_mesh_dev")
                athena = Athena("Athena workgroup\ndata-mesh-dev")
                results = Bucket("dev-platform-athena-results")
            with Cluster("Per data product", graph_attr=NEUTRAL):
                dp = Bucket("dev-<domain>-<product>-dp")
                ap = S3AccessPoints("<bucket>-curated")
                kms = KMS("SSE-KMS")

        boot >> state
        boot >> roles
        cat >> glue
        cat >> athena
        athena >> results
        module >> dp
        module >> ap
        module >> Edge(label="table per model") >> glue
        dp - Edge(style="dotted") - kms
        ap >> Edge(label="grants read to\nsubscribed roles", style="dashed") >> roles
        sdk >> Edge(label="write / read Parquet", style="dashed") >> dp


def iam_roles():
    with diagram("iam-roles", "Base IAM roles created by bootstrap (per team)"):
        with Cluster("AWS Cloud", graph_attr=AWS_CLOUD):
            with Cluster("IAM", graph_attr=NEUTRAL):
                producer = IAMRole("<domain>-data-producer\n(jobs)")
                analyst = IAMRole("<domain>-analyst\n(people, notebooks)")
                sts = IAMAWSSts("trust: account root\nsts:AssumeRole")
            own = Bucket("own buckets\ndev-<domain>-*-dp")
            ap = S3AccessPoints("access points\nof other products")
            glue = GlueDataCatalog("Glue catalog")
            athena = Athena("Athena")
            kms = KMS("KMS via S3 only")

        sts >> [producer, analyst]
        producer >> Edge(label="Put / Get / Delete / List", color="#7AA116") >> own
        producer >> Edge(label="GenerateDataKey, Decrypt", style="dashed") >> kms
        analyst >> Edge(label="Get* tables", color="#ED7100") >> glue
        analyst >> Edge(label="queries", color="#ED7100") >> athena
        analyst >> Edge(label="GetObject, ListBucket", color="#ED7100") >> ap
        analyst >> Edge(label="Decrypt", style="dashed") >> kms


def module_resources():
    with diagram("module-resources", "Resources created by data-product-bucket for sales/orders", direction="TB"):
        module = Terraform("module \"orders_dp\"\n(~10 lines in domains/sales)")
        with Cluster("AWS Cloud", graph_attr=AWS_CLOUD):
            bucket = Bucket("dev-sales-orders-dp\n+ 6 data-mesh:* tags")
            with Cluster("Always on: no input can turn these off", graph_attr=NEUTRAL):
                always = [
                    KMS("SSE-KMS\n+ bucket key"),
                    Bucket("versioning\nEnabled"),
                    IAMPermissions("public access block\n4 flags true"),
                    IAMPermissions("ownership controls\nACLs off"),
                    IAMPermissions("bucket policy\nTLS only"),
                    Bucket("lifecycle\nraw/ 30 d\nold versions 90 d"),
                ]
            with Cluster("Profiles aws and localstack-pro", graph_attr=PLATFORM):
                ap = S3AccessPoints("access point\n<bucket>-curated")
                table = GlueDataCatalog("Glue table\nsales_orders")

        module >> bucket
        bucket >> Edge(color="#7AA116") >> always
        bucket >> Edge(color="#147EBA") >> [ap, table]


def access_paths():
    with diagram("access-paths", "How a subscribed consumer reads curated/"):
        with Cluster("Profile aws / localstack-pro: through the access point", graph_attr=AWS_CLOUD):
            r1 = IAMRole("logistics-analyst")
            ap = S3AccessPoints("dev-sales-orders-dp-curated\npolicy: subscribed roles,\ncurated/* only")
            b1 = Bucket("dev-sales-orders-dp\npolicy: delegate to access\npoints of this account")
            k1 = KMS("decrypt")
            r1 >> Edge(label="GetObject", color="#ED7100") >> ap >> Edge(label="allowed", color="#ED7100") >> b1
            b1 - Edge(style="dotted") - k1

        with Cluster("Profile localstack: directly on the bucket", graph_attr=NEUTRAL):
            r2 = IAMRole("logistics-analyst")
            b2 = Bucket("dev-sales-orders-dp\npolicy: subscribed roles,\ncurated/* only")
            r2 >> Edge(label="GetObject", color="#ED7100") >> b2


def subscriptions():
    with diagram("subscriptions", "Subscriptions become read grants on the producer's bucket"):
        with Cluster("Git repository", graph_attr=NEUTRAL):
            with Cluster("domains/logistics/subscriptions/", graph_attr=DOMAIN):
                s1 = Github("sales-orders.yaml")
            with Cluster("domains/finance/subscriptions/", graph_attr=DOMAIN):
                s2 = Github("sales-orders.yaml")
            with Cluster("consumers/cross-domain-analytics/subscriptions/", graph_attr=CONSUMER):
                s3 = Github("sales-orders.yaml")
            module = Terraform("domains/sales\nmodule orders_dp\n(scans */subscriptions/)")

        with Cluster("AWS Cloud", graph_attr=AWS_CLOUD):
            ap = S3AccessPoints("dev-sales-orders-dp-curated\n(or bucket policy)")
            with Cluster("IAM roles granted", graph_attr=NEUTRAL):
                roles = [
                    IAMRole("logistics-data-producer"),
                    IAMRole("logistics-analyst"),
                    IAMRole("finance-data-producer"),
                    IAMRole("cross-domain-analytics-analyst"),
                ]
            bucket = Bucket("dev-sales-orders-dp")

        [s1, s2, s3] >> Edge(label="dataProduct: sales/orders", style="dashed") >> module
        module >> Edge(label="terraform apply", color="#147EBA") >> ap
        ap >> Edge(label="read curated/*", color="#ED7100") >> roles
        ap - bucket


def distributed_lake():
    with diagram("distributed-lake", "The data lake: the union of every product's output port"):
        with Cluster("AWS Cloud", graph_attr=AWS_CLOUD):
            with Cluster("owner: sales", graph_attr=DOMAIN):
                r1 = Bucket("raw/\n(30 days, private)")
                c1 = Bucket("dev-sales-orders-dp\ncurated/orders/")
            with Cluster("owner: logistics", graph_attr=DOMAIN):
                r2 = Bucket("raw/\n(30 days, private)")
                c2 = Bucket("dev-logistics-shipments-dp\ncurated/shipments/")
            with Cluster("owner: finance", graph_attr=DOMAIN):
                r3 = Bucket("raw/\n(30 days, private)")
                c3 = Bucket("dev-finance-revenue-dp\ncurated/daily_revenue/")
            glue = GlueDataCatalog("data_mesh_dev\nsales_orders\nlogistics_shipments\nfinance_daily_revenue")
            athena = Athena("Athena")
        user = User("consumer")

        r1 >> Edge(style="dotted", label="transform") >> c1
        r2 >> Edge(style="dotted", label="transform") >> c2
        r3 >> Edge(style="dotted", label="transform") >> c3
        [c1, c2, c3] >> Edge(label="table", style="dashed") >> glue
        user >> athena >> glue


def catalog_layer():
    with diagram("catalog-layer", "One source of truth, two catalogs, same table names"):
        with Cluster("Git (source of truth)", graph_attr=NEUTRAL):
            desc = Github("domains/*/data-product.yaml")
            contracts = Github("domains/*/contracts/*.yaml")

        with Cluster("AWS / LocalStack Pro", graph_attr=AWS_CLOUD):
            tf = Terraform("data-product-bucket\n(terraform apply)")
            glue = GlueDataCatalog("Glue data_mesh_dev")
            athena = Athena("Athena")
            s3a = Bucket("output ports")

        with Cluster("LocalStack community", graph_attr=NEUTRAL):
            sdk = Python("datamesh_sdk.catalog()")
            duck = GenericDatabase("DuckDB")
            s3b = Bucket("output ports")

        [desc, contracts] >> tf >> glue >> athena >> s3a
        [desc, contracts] >> sdk >> duck >> s3b


def lineage():
    with diagram("lineage", "Lineage: products built from products"):
        with Cluster("AWS Cloud", graph_attr=AWS_CLOUD):
            orders = Bucket("sales/orders\nsales_orders")
            ships = Bucket("logistics/shipments\nlogistics_shipments")
            rev = Bucket("finance/revenue\nfinance_daily_revenue\n(confidential)")
            athena = Athena("Athena")

        sales_job = Python("sales job\npublish_orders.py")
        log_job = Python("logistics job\npublish_shipments.py")
        fin_job = Python("finance job\npublish_revenue.py")
        analyst = User("cross-domain\nanalytics")

        sales_job >> Edge(label="publish()", color="#7AA116") >> orders
        orders >> Edge(label="read_table()", color="#ED7100") >> log_job
        log_job >> Edge(label="publish()", color="#7AA116") >> ships
        orders >> Edge(label="read_table()", color="#ED7100") >> fin_job
        ships >> Edge(label="read_table()", color="#ED7100") >> fin_job
        fin_job >> Edge(label="publish()", color="#7AA116") >> rev
        analyst >> athena >> [orders, ships, rev]


def query_path():
    with diagram("query-path", "Querying the lake with Athena"):
        analyst = User("analyst")
        with Cluster("AWS Cloud", graph_attr=AWS_CLOUD):
            athena = Athena("workgroup\ndata-mesh-dev")
            glue = GlueDataCatalog("data_mesh_dev\n(schemas, locations,\npartition projection)")
            with Cluster("Output ports", graph_attr=NEUTRAL):
                ap1 = S3AccessPoints("sales-orders\ncurated AP")
                ap2 = S3AccessPoints("logistics-shipments\ncurated AP")
                b1 = Bucket("dev-sales-orders-dp")
                b2 = Bucket("dev-logistics-shipments-dp")
            results = Bucket("dev-platform-athena-results\n(7 days)")
            kms = KMS("KMS")

        analyst >> Edge(label="1. SQL") >> athena
        athena >> Edge(label="2. table metadata") >> glue
        athena >> Edge(label="3. needed partitions only") >> ap1 >> b1
        athena >> Edge(label="3.") >> ap2 >> b2
        athena >> Edge(label="4. results (SSE-KMS)") >> results
        results - Edge(style="dotted") - kms


def governance_ci():
    with diagram("governance-ci", "governance-checks: what runs on a pull request"):
        pr = Github("pull request\ndomains/**")
        with Cluster("GitHub Actions runner", graph_attr=NEUTRAL):
            gha = GithubActions("governance-checks")
            schema = Python("contracts\nJSON Schema")
            products = GithubActions("products\nconftest --combine")
            with Cluster("LocalStack service container", graph_attr=AWS_CLOUD):
                ls = Docker("localstack:3.8")
                state = Bucket("dev-platform-tfstate")
                roles = IAMRole("base roles")
            tf = Terraform("plan per domain\nshow -json")
            plans = GithubActions("plans\nconftest + Rego")
        verdict = GithubActions("required status check\n(blocks merge)")

        pr >> gha >> schema >> products >> tf
        gha >> Edge(label="bootstrap", style="dashed") >> ls
        ls - [state, roles]
        tf >> Edge(label="reads state, account id") >> ls
        tf >> plans >> verdict


ALL = [
    big_picture,
    state_stacks,
    platform_overview,
    iam_roles,
    module_resources,
    access_paths,
    subscriptions,
    distributed_lake,
    catalog_layer,
    lineage,
    query_path,
    governance_ci,
]

if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for fn in ALL:
        fn()
        print(f"generated: {fn.__name__}")
