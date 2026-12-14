#!/usr/bin/env python3
"""Sales producer job: publish the sales.orders data product.

Simulates orders for the Black Week 2024 campaign window. Free shipping ran
from 2024-11-25 to 2024-12-02 and pushed basket sizes up: the cross-domain
query should find that.
"""

import hashlib
import os
import random
import sys
from datetime import date, timedelta
from pathlib import Path

import pandas as pd

DOMAIN_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(DOMAIN_DIR.parents[1] / "platform" / "sdk"))
from datamesh_sdk import publish  # noqa: E402

START, END = date(2024, 11, 20), date(2024, 12, 5)
FREE_SHIPPING = (date(2024, 11, 25), date(2024, 12, 2))
SALT = os.environ.get("PSEUDONYMIZATION_SALT", "demo-salt-change-me")


def pseudonymize(customer: str) -> str:
    return hashlib.sha256(f"{SALT}:{customer}".encode()).hexdigest()[:16]


def build_orders() -> pd.DataFrame:
    rng = random.Random(42)
    rows, n = [], 0
    day = START
    while day <= END:
        promo = FREE_SHIPPING[0] <= day <= FREE_SHIPPING[1]
        for _ in range(rng.randint(260, 340) if promo else rng.randint(140, 200)):
            basket = rng.gauss(74 if promo else 58, 18)
            rows.append(
                {
                    "order_id": f"ORD-{n:06d}",
                    "customer_id": pseudonymize(f"customer-{rng.randint(1, 4000)}"),
                    "order_date": day,
                    "total_amount": round(max(basket, 5.0), 2),
                    "status": rng.choices(
                        ["paid", "shipped", "returned", "pending"], weights=[20, 70, 6, 4]
                    )[0],
                }
            )
            n += 1
        day += timedelta(days=1)
    return pd.DataFrame(rows)


if __name__ == "__main__":
    orders = build_orders()
    keys = publish(orders, DOMAIN_DIR, port="orders-curated")
    print(f"Data product 'sales/orders' published: {len(orders)} orders in {len(keys)} partitions.")
