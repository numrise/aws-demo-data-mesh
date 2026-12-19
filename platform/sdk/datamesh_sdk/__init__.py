"""Platform SDK for data product producers and consumers.

Owned by the platform team. Domain jobs call `publish()`; consumers call
`catalog()` and `read_table()`. Neither side has to know S3 layout details or
another domain's code: everything is driven by `data-product.yaml` and the
data contracts.
"""

from .catalog import catalog, read_table
from .contract import ContractViolation, arrow_schema, validate
from .product import DataProduct
from .publish import publish
from .s3 import client, physical_bucket, s3_client

__all__ = [
    "ContractViolation",
    "DataProduct",
    "arrow_schema",
    "catalog",
    "client",
    "physical_bucket",
    "publish",
    "read_table",
    "s3_client",
    "validate",
]
