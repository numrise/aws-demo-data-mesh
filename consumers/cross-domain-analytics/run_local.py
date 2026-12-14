#!/usr/bin/env python3
"""Run a query of athena_queries/ locally, with DuckDB instead of Athena.

Every table the SQL names is looked up in the mesh catalog (the same
<domain>_<model> names that Glue holds on AWS) and loaded from its S3 output
port. This consumer knows no domain's code, only catalog names.

Usage: run_local.py athena_queries/free_shipping_impact.sql
"""

import re
import sys
from pathlib import Path

import duckdb

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "platform" / "sdk"))
from datamesh_sdk import catalog, read_table  # noqa: E402


def main(sql_file: str) -> None:
    sql = (HERE / sql_file).read_text() if not Path(sql_file).is_absolute() else Path(sql_file).read_text()
    code = re.sub(r"--[^\n]*", "", sql)
    tables = catalog()
    used = sorted(t for t in tables if re.search(rf"\b{t}\b", code))

    con = duckdb.connect()
    for name in used:
        t = tables[name]
        print(f"-- {name:<24} {t.contract_id:<24} {t.location}")
        df = read_table(name)  # noqa: F841 (read by DuckDB below)
        con.execute(f"CREATE TABLE {name} AS SELECT * FROM df")
    print()
    print(con.sql(sql))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "athena_queries/free_shipping_impact.sql")
