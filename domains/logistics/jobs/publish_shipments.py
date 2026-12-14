#!/usr/bin/env python3
"""Logistics producer job: publish the logistics.shipments data product.

Logistics is also a consumer: it reads sales/orders through the catalog
(see subscriptions/sales-orders.yaml) and ships every paid order.
"""

import random
import sys
from datetime import date, timedelta
from pathlib import Path

import pandas as pd

DOMAIN_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(DOMAIN_DIR.parents[1] / "platform" / "sdk"))
from datamesh_sdk import publish, read_table  # noqa: E402

FREE_SHIPPING = (date(2024, 11, 25), date(2024, 12, 2))
CARRIERS = ["colissimo", "chronopost", "dhl", "ups"]


def build_shipments(orders: pd.DataFrame) -> pd.DataFrame:
    rng = random.Random(7)
    shippable = orders[orders["status"].isin(["shipped", "returned"])]
    rows = []
    for i, o in enumerate(shippable.itertuples(index=False)):
        promo = FREE_SHIPPING[0] <= o.order_date <= FREE_SHIPPING[1]
        # Peak volume during the offer slows deliveries a little.
        delay = max(1, round(rng.gauss(3.4 if promo else 2.6, 0.8)))
        rows.append(
            {
                "shipment_id": f"SHP-{i:06d}",
                "order_id": o.order_id,
                "carrier": rng.choice(CARRIERS),
                "ship_date": o.order_date + timedelta(days=rng.choice([0, 1])),
                "delivery_days": delay,
                "shipping_fee": 0.0 if promo else 4.90,
                "free_shipping": promo,
            }
        )
    return pd.DataFrame(rows)


if __name__ == "__main__":
    orders = read_table("sales_orders")
    shipments = build_shipments(orders)
    keys = publish(shipments, DOMAIN_DIR, port="shipments-curated")
    print(f"Data product 'logistics/shipments' published: {len(shipments)} shipments in {len(keys)} partitions.")
