# Consumer: cross-domain analytics

Owned by the analytics team. It owns no data product: it combines other
domains' products to answer business questions.

What it knows about other domains:

- **catalog names**: `sales_orders`, `logistics_shipments`, `finance_daily_revenue`
- **contracts**: column names, types and meaning
- **its own subscriptions** in [`subscriptions/`](subscriptions/), which got it read access

It does not know the domains' code, jobs, or bucket layout.

| Query | Data products | Question |
|---|---|---|
| [`free_shipping_impact.sql`](athena_queries/free_shipping_impact.sql) | sales/orders, logistics/shipments | Did free shipping raise the average basket? What did it do to delivery times? |
| [`free_shipping_net_effect.sql`](athena_queries/free_shipping_net_effect.sql) | finance/revenue (confidential) | Did the offer pay for itself? |

```bash
# LocalStack community: DuckDB reads the S3 output ports
python run_local.py athena_queries/free_shipping_impact.sql

# AWS or LocalStack Pro: Athena on the Glue catalog
python run_athena.py athena_queries/free_shipping_impact.sql
```
