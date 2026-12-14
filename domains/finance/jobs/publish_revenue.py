#!/usr/bin/env python3
"""Finance producer job: publish the finance.revenue data product.

Built only from other domains' data products (sales/orders and
logistics/shipments), read through the catalog.
"""

import sys
from pathlib import Path

DOMAIN_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(DOMAIN_DIR.parents[1] / "platform" / "sdk"))
from datamesh_sdk import publish, read_table  # noqa: E402

# What a parcel costs the company, whoever pays for it.
CARRIER_COST_EUR = 4.90

if __name__ == "__main__":
    orders = read_table("sales_orders")
    shipments = read_table("logistics_shipments")

    orders = orders[orders["status"] != "returned"]
    joined = orders.merge(shipments[["order_id", "shipping_fee", "free_shipping"]], on="order_id", how="left")
    joined["total_amount"] = joined["total_amount"].astype(float)
    joined["shipping_fee"] = joined["shipping_fee"].astype(float).fillna(0.0)
    joined["absorbed"] = joined["free_shipping"].astype("boolean").fillna(False).astype(bool) * CARRIER_COST_EUR

    daily = (
        joined.groupby("order_date")
        .agg(
            order_count=("order_id", "count"),
            gross_revenue=("total_amount", "sum"),
            shipping_fees_collected=("shipping_fee", "sum"),
            shipping_cost_absorbed=("absorbed", "sum"),
        )
        .reset_index()
        .rename(columns={"order_date": "revenue_date"})
    )
    daily["net_revenue"] = (
        daily["gross_revenue"] + daily["shipping_fees_collected"] - daily["shipping_cost_absorbed"]
    )
    keys = publish(daily, DOMAIN_DIR, port="revenue-curated")
    print(f"Data product 'finance/revenue' published: {len(daily)} days in {len(keys)} partitions.")
