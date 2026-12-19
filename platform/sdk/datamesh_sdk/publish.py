"""Publish a DataFrame to a data product output port."""

from __future__ import annotations

import io
from pathlib import Path

import pandas as pd
import pyarrow.parquet as pq

from .contract import arrow_schema, to_arrow, validate
from .product import DataProduct
from .s3 import resolve_s3_uri, s3_client


def publish(df: pd.DataFrame, domain_dir: str | Path, port: str) -> list[str]:
    """Check df against the port's contract, then write it as Hive-partitioned
    Parquet under the port's location. Returns the S3 keys written.

    Nothing is written if the data breaks the contract.
    """
    product = DataProduct.load(domain_dir)
    p = product.ports[port]
    validate(df, p.model, p.contract["id"])

    schema = arrow_schema(p.model, exclude=p.partition_by)
    bucket, prefix = resolve_s3_uri(p.location)
    s3 = s3_client()

    groups = df.groupby(p.partition_by, sort=True) if p.partition_by else [((), df)]
    keys = []
    for values, part in groups:
        values = values if isinstance(values, tuple) else (values,)
        partition_path = "".join(f"{k}={v}/" for k, v in zip(p.partition_by, values))
        buf = io.BytesIO()
        pq.write_table(to_arrow(part, schema), buf)
        key = f"{prefix}{partition_path}part-0000.parquet"
        s3.put_object(
            Bucket=bucket,
            Key=key,
            Body=buf.getvalue(),
            Metadata={
                "data-mesh-contract-id": p.contract["id"],
                "data-mesh-contract-version": str(p.contract["info"]["version"]),
            },
        )
        keys.append(key)
    return keys
