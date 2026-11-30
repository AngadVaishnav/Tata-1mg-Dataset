-- ============================================================================
-- PROJECT: Tata 1mg Healthcare Analytics (MySQL)
-- DATABASE: tata1mg_db
-- DESCRIPTION: End-to-end business analysis across Pharmacy, Diagnostics & Ops
-- ============================================================================

USE tata1mg_db;

-- ----------------------------------------------------------------------------
-- Q1: Last month at a glance (October 2026 Orders, Revenue & AOV)
-- ----------------------------------------------------------------------------
SELECT 
    COUNT(*) AS total_orders,
    SUM(order_status = 'Delivered') AS delivered_orders,
    SUM(CASE WHEN order_status = 'Delivered' THEN order_value END) AS revenue,
    ROUND(AVG(CASE WHEN order_status = 'Delivered' THEN order_value END), 2) AS aov
FROM orders
WHERE order_datetime >= '2026-10-01'
  AND order_datetime < '2026-11-01';


-- ----------------------------------------------------------------------------
-- Q2: Where our orders come from (Top 10 cities by order count & % share)
-- ----------------------------------------------------------------------------
SELECT 
    c.city_name,
    COUNT(*) AS orders,
    ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_share
FROM orders o
JOIN customers cu ON cu.customer_id = o.customer_id
JOIN cities c     ON c.city_id = cu.city_id
GROUP BY c.city_name
ORDER BY orders DESC
LIMIT 10;


-- ----------------------------------------------------------------------------
-- Q3: The 60-minute promise (% of Express orders breached > 60 mins by city)
-- ----------------------------------------------------------------------------
WITH express AS (
    SELECT 
        c.city_name,
        TIMESTAMPDIFF(MINUTE, o.order_datetime, o.delivered_datetime) AS mins
    FROM orders o
    JOIN customers cu ON cu.customer_id = o.customer_id
    JOIN cities c     ON c.city_id = cu.city_id
    WHERE o.delivery_type = 'Express'
      AND o.delivered_datetime IS NOT NULL
)
SELECT 
    city_name,
    COUNT(*) AS express_orders,
    SUM(mins > 60) AS breached,
    ROUND(100 * SUM(mins > 60) / COUNT(*), 2) AS breach_pct
FROM express
GROUP BY city_name
ORDER BY breach_pct DESC;


-- ----------------------------------------------------------------------------
-- Q4: National spike or regional? (Fever & Cold Sep-Oct YoY Growth 2025 vs 2026)
-- ----------------------------------------------------------------------------
WITH season AS (
    SELECT 
        c.region,
        SUM(CASE WHEN YEAR(o.order_datetime) = 2025 
                 THEN oi.quantity * oi.unit_price ELSE 0 END) AS sales_2025,
        SUM(CASE WHEN YEAR(o.order_datetime) = 2026 
                 THEN oi.quantity * oi.unit_price ELSE 0 END) AS sales_2026
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    JOIN products p     ON p.product_id = oi.product_id
    JOIN customers cu   ON cu.customer_id = o.customer_id
    JOIN cities c       ON c.city_id = cu.city_id
    WHERE p.category = 'Fever & Cold'
      AND oi.item_status = 'Fulfilled'
      AND o.order_status = 'Delivered'
      AND MONTH(o.order_datetime) IN (9, 10)
    GROUP BY c.region
)
SELECT 
    region, 
    sales_2025, 
    sales_2026,
    ROUND(100 * (sales_2026 - sales_2025) / sales_2025, 1) AS yoy_growth_pct
FROM season
ORDER BY yoy_growth_pct DESC;


-- ----------------------------------------------------------------------------
-- Q5: Tracking the dengue wave (Weekly Fever Panel spike > 50% WoW since Aug 2026)
-- ----------------------------------------------------------------------------
WITH weekly AS (
    SELECT 
        c.city_name,
        YEARWEEK(b.booking_datetime, 3) AS yr_wk,
        COUNT(*) AS bookings
    FROM lab_bookings b
    JOIN lab_tests t      ON t.test_id = b.test_id
    JOIN phlebotomists ph ON ph.phlebotomist_id = b.phlebotomist_id
    JOIN cities c         ON c.city_id = ph.city_id
    WHERE t.test_category = 'Fever Panel'
      AND b.booking_datetime >= '2026-08-01'
    GROUP BY c.city_name, yr_wk
),
wow AS (
    SELECT 
        *,
        LAG(bookings) OVER (
            PARTITION BY city_name 
            ORDER BY yr_wk
        ) AS prev_week
    FROM weekly
)
SELECT 
    city_name, 
    yr_wk, 
    prev_week, 
    bookings,
    ROUND(100 * (bookings - prev_week) / prev_week, 1) AS wow_growth_pct
FROM wow
WHERE bookings >= 15
  AND (bookings - prev_week) / prev_week > 0.5
ORDER BY yr_wk, city_name;


-- ----------------------------------------------------------------------------
-- Q6: What ran out, and where (Out of Stock Fever & Cold items in Sep-Oct 2026)
-- ----------------------------------------------------------------------------
SELECT 
    c.city_name,
    p.product_name,
    COUNT(DISTINCT oi.order_id) AS orders_affected,
    SUM(oi.quantity) AS units_lost
FROM order_items oi
JOIN orders o      ON o.order_id = oi.order_id
JOIN products p    ON p.product_id = oi.product_id
JOIN customers cu  ON cu.customer_id = o.customer_id
JOIN cities c      ON c.city_id = cu.city_id
WHERE oi.item_status = 'Out of Stock'
  AND p.category = 'Fever & Cold'
  AND o.order_datetime >= '2026-09-01'
  AND o.order_datetime < '2026-11-01'
GROUP BY c.city_name, p.product_name
HAVING orders_affected >= 5
ORDER BY orders_affected DESC;


-- ----------------------------------------------------------------------------
-- Q7: Top phlebotomists by city (Top 3 per city including ties)
-- ----------------------------------------------------------------------------
WITH perf AS (
    SELECT 
        c.city_name, 
        ph.phlebotomist_name,
        SUM(b.collection_status = 'Collected') AS collected,
        SUM(b.collection_status = 'Missed') AS missed
    FROM lab_bookings b
    JOIN phlebotomists ph ON ph.phlebotomist_id = b.phlebotomist_id
    JOIN cities c         ON c.city_id = ph.city_id
    GROUP BY c.city_name, ph.phlebotomist_id, ph.phlebotomist_name
),
ranked AS (
    SELECT 
        *, 
        DENSE_RANK() OVER (
            PARTITION BY city_name 
            ORDER BY collected DESC
        ) AS rnk
    FROM perf
)
SELECT 
    city_name, 
    rnk, 
    phlebotomist_name, 
    collected, 
    missed
FROM ranked
WHERE rnk <= 3
ORDER BY city_name, rnk;


-- ----------------------------------------------------------------------------
-- Q8: Savings from generics (Switch rate & customer savings by category)
-- ----------------------------------------------------------------------------
SELECT 
    bought.category,
    COUNT(*) AS total_items,
    SUM(oi.substituted_from_product_id IS NOT NULL) AS switched_items,
    ROUND(100 * SUM(oi.substituted_from_product_id IS NOT NULL) / COUNT(*), 2) AS switched_pct,
    ROUND(SUM((original.selling_price - oi.unit_price) * oi.quantity), 2) AS customer_savings
FROM order_items oi
JOIN products bought        ON bought.product_id = oi.product_id
LEFT JOIN products original ON original.product_id = oi.substituted_from_product_id
WHERE oi.item_status = 'Fulfilled'
GROUP BY bought.category
ORDER BY customer_savings DESC;


-- ============================================================================
-- BONUS: HOMEWORK QUERIES (5 Additional Business Problems)
-- ============================================================================

-- HW1: Pune's express problem - Which hour of the day has highest avg delivery time?
SELECT 
    HOUR(o.order_datetime) AS order_hour,
    COUNT(*) AS total_express_orders,
    ROUND(AVG(TIMESTAMPDIFF(MINUTE, o.order_datetime, o.delivered_datetime)), 2) AS avg_delivery_mins
FROM orders o
JOIN customers cu ON cu.customer_id = o.customer_id
JOIN cities c     ON c.city_id = cu.city_id
WHERE c.city_name = 'Pune'
  AND o.delivery_type = 'Express'
  AND o.delivered_datetime IS NOT NULL
GROUP BY order_hour
ORDER BY avg_delivery_mins DESC;


-- HW2: Which acquisition channel brings customers with highest AOV?
SELECT 
    cu.acquisition_channel,
    COUNT(DISTINCT cu.customer_id) AS total_customers,
    COUNT(o.order_id) AS delivered_orders,
    ROUND(AVG(o.order_value), 2) AS avg_order_value
FROM orders o
JOIN customers cu ON cu.customer_id = o.customer_id
WHERE o.order_status = 'Delivered'
GROUP BY cu.acquisition_channel
ORDER BY avg_order_value DESC;


-- HW3: Which lab tests have highest share of Missed or Rescheduled collections?
SELECT 
    t.test_name,
    t.test_category,
    COUNT(*) AS total_bookings,
    SUM(b.collection_status IN ('Missed', 'Rescheduled')) AS missed_or_rescheduled,
    ROUND(100 * SUM(b.collection_status IN ('Missed', 'Rescheduled')) / COUNT(*), 2) AS issue_pct
FROM lab_bookings b
JOIN lab_tests t ON t.test_id = b.test_id
GROUP BY t.test_id, t.test_name, t.test_category
ORDER BY issue_pct DESC;


-- HW4: Customers who bought Diabetes medicines 3+ times, but 0 orders in Oct 2026
SELECT 
    cu.customer_id,
    cu.customer_name,
    COUNT(DISTINCT o.order_id) AS diabetes_orders_count
FROM customers cu
JOIN orders o       ON o.customer_id = cu.customer_id
JOIN order_items oi ON oi.order_id = o.order_id
JOIN products p     ON p.product_id = oi.product_id
WHERE p.category = 'Diabetes'
  AND o.order_status = 'Delivered'
  AND cu.customer_id NOT IN (
      SELECT DISTINCT customer_id 
      FROM orders 
      WHERE order_datetime >= '2026-10-01' 
        AND order_datetime < '2026-11-01'
  )
GROUP BY cu.customer_id, cu.customer_name
HAVING diabetes_orders_count >= 3
ORDER BY diabetes_orders_count DESC;


-- HW5: Are COD orders cancelled more often than UPI or Card orders?
SELECT 
    payment_method,
    COUNT(*) AS total_orders,
    SUM(order_status = 'Cancelled') AS cancelled_orders,
    ROUND(100 * SUM(order_status = 'Cancelled') / COUNT(*), 2) AS cancellation_pct
FROM orders
GROUP BY payment_method
ORDER BY cancellation_pct DESC;
