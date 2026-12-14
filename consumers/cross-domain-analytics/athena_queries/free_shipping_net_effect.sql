-- Did the offer pay for itself? Compares the average day with and without
-- free shipping, using the confidential finance/revenue data product
-- (cross-domain-analytics is in its approvedConsumers).
SELECT
  CASE WHEN revenue_date BETWEEN date '2024-11-25' AND date '2024-12-02'
       THEN 'free shipping' ELSE 'standard' END AS period,
  count(*)                                   AS days,
  round(avg(order_count), 0)                 AS orders_per_day,
  round(avg(gross_revenue), 2)               AS gross_revenue_per_day,
  round(avg(shipping_cost_absorbed), 2)      AS shipping_cost_absorbed_per_day,
  round(avg(net_revenue), 2)                 AS net_revenue_per_day
FROM finance_daily_revenue
GROUP BY 1
ORDER BY 1;
