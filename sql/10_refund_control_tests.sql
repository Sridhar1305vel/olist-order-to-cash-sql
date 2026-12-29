-- 10_refund_control_tests.sql : the 8 test cases, on made-up rows.
-- Run after 01_schema.sql and 09_refund_control.sql. Everything is rolled back.
\set ON_ERROR_STOP on
BEGIN;

INSERT INTO core.customers (customer_id, customer_unique_id) VALUES ('UAT-C', 'UAT-C');

INSERT INTO core.orders (order_id, customer_id, order_status, purchase_ts) VALUES
 ('UAT-T1', 'UAT-C', 'canceled',    '2026-01-05'),
 ('UAT-T2', 'UAT-C', 'unavailable', '2026-01-05'),
 ('UAT-T3', 'UAT-C', 'canceled',    '2026-01-05'),
 ('UAT-T4', 'UAT-C', 'canceled',    '2026-01-05'),
 ('UAT-T5', 'UAT-C', 'delivered',   '2026-01-05');

INSERT INTO core.order_payments VALUES
 ('UAT-T1', 1, 'credit_card', 1, 100.00),
 ('UAT-T2', 1, 'boleto',      1,  80.00),
 ('UAT-T3', 1, 'voucher',     1,  50.00),
 ('UAT-T5', 1, 'credit_card', 1,  60.00);

INSERT INTO control.refunds VALUES
 ('UAT-R2', 'UAT-T2', 80.00, '2026-01-05'),
 ('UAT-R3', 'UAT-T3', 20.00, '2026-01-05');

-- Monday 5 Jan 2026, run twice to prove no duplicates.
SELECT control.run_daily_check('2026-01-05');
SELECT control.run_daily_check('2026-01-05');

CREATE TEMP TABLE results (test TEXT, scenario TEXT, passed BOOLEAN);

INSERT INTO results
SELECT 'T1', 'Cancelled, paid, no refund: flagged once',
       COUNT(*) = 1 AND bool_and(amount_paid = 100 AND amount_refunded = 0
                                 AND payment_type = 'credit_card'
                                 AND age_working_days = 0)
FROM control.queue('2026-01-05') WHERE order_id = 'UAT-T1';

INSERT INTO results
SELECT 'T2', 'Unavailable, fully refunded: not flagged', COUNT(*) = 0
FROM control.queue('2026-01-05') WHERE order_id = 'UAT-T2';

INSERT INTO results
SELECT 'T3', 'Partly refunded: flagged with outstanding amount',
       COUNT(*) = 1 AND bool_and(outstanding = 30)
FROM control.queue('2026-01-05') WHERE order_id = 'UAT-T3';

INSERT INTO results
SELECT 'T4', 'Cancelled, not paid: not flagged', COUNT(*) = 0
FROM control.queue('2026-01-05') WHERE order_id = 'UAT-T4';

INSERT INTO results
SELECT 'T5', 'Delivered, paid: not flagged', COUNT(*) = 0
FROM control.queue('2026-01-05') WHERE order_id = 'UAT-T5';

-- T6: a blank reason must be rejected and the order must stay open.
DO $$
BEGIN
    INSERT INTO control.closures (order_id, reason, closed_by)
    VALUES ('UAT-T1', '   ', 'tester');
    INSERT INTO results VALUES ('T6', 'Close without reason: blocked', FALSE);
EXCEPTION WHEN check_violation THEN
    INSERT INTO results
    SELECT 'T6', 'Close without reason: blocked', COUNT(*) = 1
    FROM control.queue('2026-01-05') WHERE order_id = 'UAT-T1';
END $$;

-- T7: day 3 (Thu 8 Jan) is within target; day 4 (Fri 9 Jan) is not.
INSERT INTO results
SELECT 'T7', 'Open past target time: escalated',
       NOT (SELECT escalated FROM control.queue('2026-01-08') WHERE order_id = 'UAT-T1')
       AND (SELECT escalated FROM control.queue('2026-01-09') WHERE order_id = 'UAT-T1');

INSERT INTO results
SELECT 'T8', 'Weekly report totals match the queue',
       r.open_exceptions = q.n AND r.open_value = q.v AND r.escalated = q.e
FROM control.weekly_report('2026-01-09') r,
     (SELECT COUNT(*) n, COALESCE(SUM(outstanding), 0) v,
             COUNT(*) FILTER (WHERE escalated) e
      FROM control.queue('2026-01-09')) q;

SELECT test, scenario, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS result
FROM results ORDER BY test;

ROLLBACK;
