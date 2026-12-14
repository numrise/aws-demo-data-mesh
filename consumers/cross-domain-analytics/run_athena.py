#!/usr/bin/env python3
"""Run a query of athena_queries/ on Athena (AWS or LocalStack Pro).

Tables come from the Glue database data_mesh_<env>, filled by the
data-product-bucket module. Results go to the platform's workgroup.

Usage: run_athena.py athena_queries/free_shipping_impact.sql [env]
"""

import os
import sys
import time
from pathlib import Path

import boto3

HERE = Path(__file__).resolve().parent


def main(sql_file: str, env: str = "dev") -> None:
    athena = boto3.client("athena", endpoint_url=os.environ.get("AWS_ENDPOINT_URL"))
    qid = athena.start_query_execution(
        QueryString=(HERE / sql_file).read_text(),
        QueryExecutionContext={"Database": f"data_mesh_{env}"},
        WorkGroup=f"data-mesh-{env}",
    )["QueryExecutionId"]

    while True:
        status = athena.get_query_execution(QueryExecutionId=qid)["QueryExecution"]["Status"]
        if status["State"] in ("SUCCEEDED", "FAILED", "CANCELLED"):
            break
        time.sleep(1)
    if status["State"] != "SUCCEEDED":
        sys.exit(f"Query {status['State']}: {status.get('StateChangeReason', '')}")

    rows = athena.get_query_results(QueryExecutionId=qid)["ResultSet"]["Rows"]
    for row in rows:
        print(" | ".join(c.get("VarCharValue", "") for c in row["Data"]))


if __name__ == "__main__":
    main(*sys.argv[1:] or ["athena_queries/free_shipping_impact.sql"])
