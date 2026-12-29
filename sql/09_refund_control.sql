-- 09_refund_control.sql
-- Proposed control: queue paid orders that were cancelled or unavailable
-- and have no confirmed full refund (docs/payment_control_requirements.md).
-- Olist has no refund data, so control.refunds starts empty. On the public
-- data every queued order means "refund not confirmed", NOT "not refunded".

CREATE SCHEMA IF NOT EXISTS control;

CREATE TABLE IF NOT EXISTS control.refunds (
    refund_ref  TEXT PRIMARY KEY,
    order_id    TEXT NOT NULL REFERENCES core.orders (order_id),
    amount      NUMERIC(10,2) NOT NULL CHECK (amount > 0),
    refunded_on DATE NOT NULL
);

-- Closing without a full refund needs a reason and a user (BR3).
CREATE TABLE IF NOT EXISTS control.closures (
    order_id  TEXT PRIMARY KEY REFERENCES core.orders (order_id),
    reason    TEXT NOT NULL CHECK (btrim(reason) <> ''),
    closed_by TEXT NOT NULL CHECK (btrim(closed_by) <> ''),
    closed_on DATE NOT NULL DEFAULT CURRENT_DATE
);

-- The date each order was first flagged, used to measure age.
CREATE TABLE IF NOT EXISTS control.exception_log (
    order_id      TEXT PRIMARY KEY REFERENCES core.orders (order_id),
    first_flagged DATE NOT NULL
);

CREATE OR REPLACE VIEW control.unrefunded AS
WITH paid AS (
    SELECT order_id,
           SUM(payment_value) AS amount_paid,
           STRING_AGG(DISTINCT payment_type, ', ' ORDER BY payment_type) AS payment_type
    FROM core.order_payments
    GROUP BY order_id
),
refunded AS (
    SELECT order_id, SUM(amount) AS amount_refunded
    FROM control.refunds
    GROUP BY order_id
)
SELECT o.order_id,
       o.order_status,
       p.amount_paid,
       COALESCE(r.amount_refunded, 0)                 AS amount_refunded,
       p.amount_paid - COALESCE(r.amount_refunded, 0) AS outstanding,
       p.payment_type
FROM core.orders o
JOIN paid p          ON p.order_id = o.order_id
LEFT JOIN refunded r ON r.order_id = o.order_id
WHERE o.order_status IN ('canceled', 'unavailable')
  AND p.amount_paid - COALESCE(r.amount_refunded, 0) > 0
  AND NOT EXISTS (SELECT 1 FROM control.closures c WHERE c.order_id = o.order_id);

-- Daily check: log new exceptions once.
CREATE OR REPLACE FUNCTION control.run_daily_check(run_date DATE)
RETURNS VOID LANGUAGE sql AS $$
    INSERT INTO control.exception_log (order_id, first_flagged)
    SELECT order_id, run_date FROM control.unrefunded
    ON CONFLICT (order_id) DO NOTHING;
$$;

-- Open queue on a given date. Age is in weekdays; public holidays are ignored.
-- Escalated when open for more than 3 working days (assumed target).
CREATE OR REPLACE FUNCTION control.queue(as_of DATE)
RETURNS TABLE (order_id TEXT, order_status TEXT, amount_paid NUMERIC,
               amount_refunded NUMERIC, outstanding NUMERIC, payment_type TEXT,
               age_working_days BIGINT, escalated BOOLEAN)
LANGUAGE sql STABLE AS $$
    SELECT u.order_id, u.order_status, u.amount_paid, u.amount_refunded,
           u.outstanding, u.payment_type, a.days, a.days > 3
    FROM control.unrefunded u
    JOIN control.exception_log l ON l.order_id = u.order_id
    CROSS JOIN LATERAL (
        SELECT COUNT(*) AS days
        FROM generate_series(l.first_flagged + 1, as_of, INTERVAL '1 day') d
        WHERE EXTRACT(ISODOW FROM d) < 6
    ) a;
$$;

-- Weekly report (BR5).
CREATE OR REPLACE FUNCTION control.weekly_report(as_of DATE)
RETURNS TABLE (open_exceptions BIGINT, open_value NUMERIC,
               escalated BIGINT, oldest_working_days BIGINT)
LANGUAGE sql STABLE AS $$
    SELECT COUNT(*), COALESCE(SUM(q.outstanding), 0),
           COUNT(*) FILTER (WHERE q.escalated), MAX(q.age_working_days)
    FROM control.queue(as_of) q;
$$;
