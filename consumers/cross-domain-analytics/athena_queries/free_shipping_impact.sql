-- Business question (Black Week 2024): did the free shipping offer
-- (2024-11-25 to 2024-12-02) raise the average basket, and what did it do to
-- delivery times?
-- Reads two data products by their catalog names only: sales_orders and
-- logistics_shipments. Runs unchanged on Athena and on the local DuckDB runner.
SELECT
  o.order_date,
  bool_or(s.free_shipping)       AS free_shipping,
  round(avg(o.total_amount), 2)  AS avg_basket,
  count(*)                       AS order_count,
  round(avg(s.delivery_days), 1) AS avg_delivery_days
FROM sales_orders o
JOIN logistics_shipments s
  ON o.order_id = s.order_id
WHERE o.order_date BETWEEN date '2024-11-20' AND date '2024-12-05'
GROUP BY o.order_date
ORDER BY o.order_date;
