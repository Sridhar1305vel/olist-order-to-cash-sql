-- 08_dashboard_view.sql
-- One row per order for Power BI. Run after 05_reconciliation.sql.

CREATE OR REPLACE VIEW recon.v_dashboard_orders AS
WITH review AS (
    SELECT order_id, AVG(review_score) AS review_score
    FROM core.order_reviews
    GROUP BY order_id
),
base AS (
    SELECT r.order_id,
           r.order_status,
           r.purchase_month,
           r.customer_state,
           r.primary_payment_type,
           r.expected_value,
           r.paid_value,
           r.variance,
           r.recon_status,
           r.probable_cause,
           rv.review_score,
           -- calendar days: delivery on the promised date is 0, not late
           CASE WHEN r.order_status = 'delivered'
                THEN o.delivered_customer_ts::DATE - o.estimated_delivery_ts::DATE
           END AS days_late
    FROM recon.order_recon r
    JOIN core.orders o  ON o.order_id  = r.order_id
    LEFT JOIN review rv ON rv.order_id = r.order_id
)
SELECT base.*,
       CASE
           WHEN days_late IS NULL THEN NULL
           WHEN days_late <= -3   THEN '1. Early by 3+ days'
           WHEN days_late <= 0    THEN '2. On time (0-2 days early)'
           WHEN days_late <= 3    THEN '3. Late 1-3 days'
           WHEN days_late <= 7    THEN '4. Late 4-7 days'
           ELSE                        '5. Late 8+ days'
       END AS delivery_bucket,
       CASE WHEN days_late > 0 THEN 1
            WHEN days_late <= 0 THEN 0
       END AS is_late,
       CASE WHEN recon_status <> 'MATCHED' THEN ABS(variance) ELSE 0
       END AS exception_value
FROM base;

-- Check: expect 99,441 rows, 1,079 exceptions, BRL 166,004.63
SELECT COUNT(*) AS orders,
       COUNT(*) FILTER (WHERE recon_status <> 'MATCHED') AS exceptions,
       SUM(exception_value) AS exception_brl
FROM recon.v_dashboard_orders;
