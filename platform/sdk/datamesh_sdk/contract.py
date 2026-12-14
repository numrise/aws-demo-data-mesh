"""Turn a data contract model into an Arrow schema and check data against it."""

from __future__ import annotations

from decimal import ROUND_HALF_UP, Decimal

import pandas as pd
import pyarrow as pa


class ContractViolation(Exception):
    def __init__(self, contract_id: str, errors: list[str]):
        self.errors = errors
        super().__init__(
            f"Data does not meet contract {contract_id}:\n  - " + "\n  - ".join(errors)
        )


def arrow_type(field: dict) -> pa.DataType:
    t = field["type"]
    if t == "decimal":
        return pa.decimal128(field["precision"], field["scale"])
    return {
        "string": pa.string(),
        "text": pa.string(),
        "date": pa.date32(),
        "timestamp": pa.timestamp("us"),
        "boolean": pa.bool_(),
        "integer": pa.int32(),
        "int": pa.int32(),
        "long": pa.int64(),
        "bigint": pa.int64(),
        "double": pa.float64(),
        "float": pa.float32(),
    }[t]


def arrow_schema(model: dict, exclude: list[str] | None = None) -> pa.Schema:
    exclude = set(exclude or [])
    return pa.schema(
        [
            pa.field(name, arrow_type(f), nullable=not f.get("required", False))
            for name, f in model["fields"].items()
            if name not in exclude
        ]
    )


def validate(df: pd.DataFrame, model: dict, contract_id: str) -> None:
    """Raise ContractViolation if df does not meet the contract model."""
    errors: list[str] = []
    fields = model["fields"]

    missing = [c for c in fields if c not in df.columns]
    extra = [c for c in df.columns if c not in fields]
    if missing:
        errors.append(f"missing columns: {missing}")
    if extra:
        errors.append(f"columns not in the contract: {extra}")

    for name, f in fields.items():
        if name not in df.columns:
            continue
        col = df[name]
        if f.get("required") and col.isna().any():
            errors.append(f"{name}: {int(col.isna().sum())} null values, but required")
        if f.get("unique") and col.duplicated().any():
            errors.append(f"{name}: {int(col.duplicated().sum())} duplicates, but unique")
        if "enum" in f:
            bad = set(col.dropna().unique()) - set(f["enum"])
            if bad:
                errors.append(f"{name}: values {sorted(map(str, bad))} not in {f['enum']}")
        if "minimum" in f and (col.dropna() < f["minimum"]).any():
            errors.append(f"{name}: values below minimum {f['minimum']}")

    if errors:
        raise ContractViolation(contract_id, errors)


def to_arrow(df: pd.DataFrame, schema: pa.Schema) -> pa.Table:
    """Cast a DataFrame to the contract schema (decimals included)."""
    arrays = []
    for field in schema:
        values = df[field.name]
        if pa.types.is_decimal(field.type):
            q = Decimal(1).scaleb(-field.type.scale)
            values = [
                None if pd.isna(v) else Decimal(str(v)).quantize(q, ROUND_HALF_UP)
                for v in values
            ]
            arrays.append(pa.array(values, type=field.type))
        else:
            arrays.append(pa.array(values, type=field.type, from_pandas=True))
    return pa.Table.from_arrays(arrays, schema=schema)
