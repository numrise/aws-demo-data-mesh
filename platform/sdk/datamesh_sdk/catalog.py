"""A catalog view of the mesh, for consumers.

On AWS the Glue Data Catalog holds this: the data-product-bucket module
registers one table per contract model. This module builds the same view from
descriptors and contracts, so the demo also works on LocalStack community,
which has no Glue. Table names are identical: <domain>_<model>.
"""

from __future__ import annotations

import io
from dataclasses import dataclass

import pandas as pd
import pyarrow.parquet as pq

from .contract import arrow_type
from .product import OutputPort, all_products
from .s3 import resolve_s3_uri, s3_client


@dataclass
class Table:
    name: str
    product_ref: str
    owner: str
    port: OutputPort

    @property
    def location(self) -> str:
        return self.port.location

    @property
    def contract_id(self) -> str:
        return self.port.contract["id"]


def catalog() -> dict[str, Table]:
    tables = {}
    for product in all_products():
        for port in product.ports.values():
            name = f"{product.domain}_{port.model_name.replace('-', '_')}"
            tables[name] = Table(name, product.ref, product.owner, port)
    return tables


def read_table(name: str) -> pd.DataFrame:
    """Read every Parquet file of a catalog table, partition columns included."""
    table = catalog()[name]
    port = table.port
    bucket, prefix = resolve_s3_uri(port.location)
    s3 = s3_client()

    frames = []
    for page in s3.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix=prefix):
        for obj in page.get("Contents", []):
            if not obj["Key"].endswith(".parquet"):
                continue
            body = s3.get_object(Bucket=bucket, Key=obj["Key"])["Body"].read()
            df = pq.read_table(io.BytesIO(body)).to_pandas()
            for segment in obj["Key"][len(prefix):].split("/")[:-1]:
                k, v = segment.split("=", 1)
                df[k] = v
            frames.append(df)

    if not frames:
        raise LookupError(f"Table {name} has no data yet at {port.location}")
    df = pd.concat(frames, ignore_index=True)

    # Partition values come from the S3 key as text: cast them back.
    for k in port.partition_by:
        if arrow_type(port.model["fields"][k]).equals(arrow_type({"type": "date"})):
            df[k] = pd.to_datetime(df[k]).dt.date
    return df
