-- MYNTRA COMMERCE ANALYTICS | SQLite (with JSON functions)
-- Run against analysis.sqlite, or a SQLite database containing the two raw
-- tables fact_events and dim_products. The project run.py loads the CSVs.
-- This script rebuilds derived tables and views only. It leaves raw data intact.
-- Dates use the supplied India-local event_date. Weeks start on Monday.
-- Run the whole file once, then select from the named reporting views below.
-- Some SQL tools show only the last result set when running a whole file.
-- Highlight individual SELECT statements to see each question's results.
-- Statistical bootstrap and the fitted logistic model are in the companion
-- Python scripts; SQL prepares their inputs. See the walkthrough for limits.

-- Remove derived objects so the script can be run again safely.

DROP VIEW IF EXISTS quality;

DROP VIEW IF EXISTS baseline;

DROP VIEW IF EXISTS funnel;

DROP VIEW IF EXISTS weekly;

DROP VIEW IF EXISTS shapley;

DROP VIEW IF EXISTS device;

DROP VIEW IF EXISTS checkout_strata;

DROP VIEW IF EXISTS channels;

DROP VIEW IF EXISTS categories;

DROP VIEW IF EXISTS retention;

DROP VIEW IF EXISTS checkout_features;

DROP VIEW IF EXISTS scenarios;

DROP VIEW IF EXISTS decision;

DROP VIEW IF EXISTS session_export;

DROP VIEW IF EXISTS product_export;

DROP VIEW IF EXISTS adjusted_checkout;

DROP VIEW IF EXISTS buyer_summary;

DROP VIEW IF EXISTS feature_baseline;

DROP VIEW IF EXISTS entry_routes;

DROP VIEW IF EXISTS monthly;

DROP VIEW IF EXISTS monthly_shapley;

DROP TABLE IF EXISTS route_funnel;

DROP TABLE IF EXISTS route_stages;

DROP TABLE IF EXISTS landing_pages;

DROP TABLE IF EXISTS fact_order_items;

DROP TABLE IF EXISTS fact_orders;

DROP TABLE IF EXISTS fact_sessions;

DROP TABLE IF EXISTS fact_session_products;

DROP TABLE IF EXISTS dim_users;

-- DATA MODEL
-- One event can belong to one session. Use user ID plus session ID as the key.
-- One purchase event is an order in this dataset; checks below verify IDs.
-- Expand the items JSON array so multi-item orders retain every order line.
-- Session attributes come from the first event in the session.

CREATE INDEX IF NOT EXISTS ix_events_session
 ON fact_events(user_pseudo_id, ga_session_id, event_timestamp);
CREATE INDEX IF NOT EXISTS ix_events_name ON fact_events(event_name);
CREATE UNIQUE INDEX IF NOT EXISTS ix_products ON dim_products(item_id);

-- Keep one row per purchase. Expand the JSON array into order lines.
CREATE TABLE fact_orders AS
SELECT transaction_id, user_pseudo_id, ga_session_id, event_timestamp,
       purchase_revenue, coupon_discount, shipping, items
FROM fact_events WHERE event_name = 'purchase';

CREATE TABLE fact_order_items AS
SELECT o.transaction_id, CAST(j.key AS INTEGER) line_no,
       json_extract(j.value, '$.item_id') item_id,
       CAST(json_extract(j.value, '$.quantity') AS INTEGER) quantity,
       CAST(json_extract(j.value, '$.price') AS INTEGER) price
FROM fact_orders o, json_each(o.items) j;

-- Summarise events once per session. MIN gives the first time a stage appeared.
CREATE TABLE fact_sessions AS
WITH session_summary AS (
 SELECT user_pseudo_id, ga_session_id,
        MIN(event_timestamp) start_us, MAX(event_timestamp) end_us,
        MIN(CASE WHEN event_name = 'view_item' THEN event_timestamp END) view_us,
        MIN(CASE WHEN event_name = 'add_to_cart' THEN event_timestamp END) cart_us,
        MIN(CASE WHEN event_name = 'begin_checkout' THEN event_timestamp END) checkout_us,
        MAX(event_name = 'purchase') bought,
        MAX(event_name = 'wishlist_add') wish,
        SUM(CASE WHEN event_name = 'purchase' THEN purchase_revenue ELSE 0 END) revenue,
        SUM(event_name = 'purchase') orders
 FROM fact_events GROUP BY user_pseudo_id, ga_session_id
), ranked_events AS (
 SELECT *, ROW_NUMBER() OVER (
   PARTITION BY user_pseudo_id, ga_session_id ORDER BY event_timestamp
 ) rn FROM fact_events
)
SELECT s.*, f.ga_session_number, f.device_category, f.traffic_source, f.traffic_medium,
       substr(f.event_date,1,4)||'-'||substr(f.event_date,5,2)||'-'||substr(f.event_date,7,2) day,
       EXISTS(SELECT 1 FROM fact_events p
              WHERE p.user_pseudo_id = s.user_pseudo_id AND p.ga_session_id = s.ga_session_id
                AND p.event_name = 'purchase' AND p.event_timestamp > s.checkout_us) checkout_bought
FROM session_summary s JOIN ranked_events f
 ON f.user_pseudo_id = s.user_pseudo_id AND f.ga_session_id = s.ga_session_id
WHERE f.rn = 1;

-- Keep one row per session/product pair. The last cart time tells us whether
-- any cart addition happened after the first view of that same product.
CREATE TABLE fact_session_products AS
SELECT user_pseudo_id, ga_session_id, item_id,
       MIN(CASE WHEN event_name = 'view_item' THEN event_timestamp END) view_us,
       MAX(CASE WHEN event_name = 'add_to_cart' THEN event_timestamp END) last_cart_us
FROM fact_events
WHERE item_id IS NOT NULL AND event_name IN ('view_item','add_to_cart')
GROUP BY user_pseudo_id, ga_session_id, item_id;

CREATE TABLE dim_users AS
SELECT user_pseudo_id, MIN(user_first_visit_timestamp) first_visit_us,
       MIN(event_timestamp) first_observed_us
FROM fact_events GROUP BY user_pseudo_id;
CREATE INDEX ix_sessions_key ON fact_sessions(user_pseudo_id, ga_session_id);
CREATE INDEX ix_sp_key ON fact_session_products(user_pseudo_id, ga_session_id);

-- DATA QUALITY
-- Check unique orders, product matches and revenue reconciliation.
-- Revenue here means recorded purchase value, including adjustments.

DROP VIEW IF EXISTS quality;
CREATE VIEW quality AS SELECT
 (SELECT count(*) FROM fact_events) events,
 (SELECT count(*) FROM dim_users) users,
 (SELECT count(*) FROM fact_sessions) sessions,
 (SELECT count(*) FROM fact_orders) orders,
 (SELECT sum(bought) FROM fact_sessions) purchasing_sessions,
 (SELECT sum(purchase_revenue) FROM fact_orders) revenue,
 (SELECT count(*) FROM dim_products) products,
 (SELECT count(*)-count(DISTINCT transaction_id) FROM fact_orders) duplicate_orders,
 (SELECT count(*) FROM fact_order_items i LEFT JOIN dim_products p USING(item_id) WHERE p.item_id IS NULL) unmatched_order_items,
 (SELECT sum(revenue) FROM fact_sessions)-(SELECT sum(purchase_revenue) FROM fact_orders) revenue_difference;
DROP VIEW IF EXISTS baseline;
CREATE VIEW baseline AS SELECT count(*) sessions,sum(bought) purchasing_sessions,sum(orders) orders,sum(revenue) revenue,1.0*sum(bought)/count(*) conversion,1.0*sum(revenue)/nullif(sum(orders),0) aov,sum(checkout_us IS NOT NULL) checkout_sessions,sum(checkout_bought) checkout_purchases FROM fact_sessions;

SELECT * FROM quality;
SELECT * FROM baseline;

-- Q1 | Where do shoppers stop progressing?
-- Find the first product view, then the first later cart, then the first later
-- checkout and purchase. A listing view is not required. This also captures
-- shoppers who arrive directly at a product page, for example from Instagram.
-- Timestamps must be strictly increasing. Each session counts at most once.

-- Materialize each stage to avoid repeated correlated scans.



CREATE TABLE route_stages AS SELECT user_pseudo_id,ga_session_id,
 min(CASE WHEN event_name='view_item' THEN event_timestamp END) v,
 min(CASE WHEN event_name='add_to_cart' THEN event_timestamp END) c,
 min(CASE WHEN event_name='begin_checkout' THEN event_timestamp END) h,
 min(CASE WHEN event_name='purchase' THEN event_timestamp END) p
 FROM fact_events WHERE event_name IN ('view_item','add_to_cart','begin_checkout','purchase') GROUP BY 1,2;
CREATE TABLE route_funnel AS SELECT * FROM route_stages WHERE v IS NOT NULL;
CREATE INDEX ix_route_key ON route_funnel(user_pseudo_id,ga_session_id);
UPDATE route_funnel AS r SET c=(SELECT min(e.event_timestamp) FROM fact_events e WHERE e.user_pseudo_id=r.user_pseudo_id AND e.ga_session_id=r.ga_session_id AND e.event_name='add_to_cart' AND e.event_timestamp>r.v);
UPDATE route_funnel AS r SET h=(SELECT min(e.event_timestamp) FROM fact_events e WHERE e.user_pseudo_id=r.user_pseudo_id AND e.ga_session_id=r.ga_session_id AND e.event_name='begin_checkout' AND e.event_timestamp>r.c);
UPDATE route_funnel AS r SET p=(SELECT min(e.event_timestamp) FROM fact_events e WHERE e.user_pseudo_id=r.user_pseudo_id AND e.ga_session_id=r.ga_session_id AND e.event_name='purchase' AND e.event_timestamp>r.h);
DROP TABLE route_stages;
CREATE TABLE landing_pages AS
 SELECT user_pseudo_id,ga_session_id,page_type,row_number() OVER(PARTITION BY user_pseudo_id,ga_session_id ORDER BY event_timestamp) rn FROM fact_events WHERE event_name='page_view';
CREATE INDEX ix_landing ON landing_pages(user_pseudo_id,ga_session_id,rn);
CREATE VIEW entry_routes AS
SELECT s.traffic_source,s.traffic_medium,coalesce(p.page_type,'No page_view') landing_page,
 count(*) sessions,sum(s.view_us IS NOT NULL) views,sum(s.cart_us IS NOT NULL) carts,
 sum(s.checkout_us IS NOT NULL) checkouts,sum(s.bought) purchases,
 sum(r.c IS NOT NULL) view_cart,sum(r.h IS NOT NULL) view_cart_checkout,sum(r.p IS NOT NULL) full_path
FROM fact_sessions s LEFT JOIN landing_pages p ON p.user_pseudo_id=s.user_pseudo_id AND p.ga_session_id=s.ga_session_id AND p.rn=1
LEFT JOIN route_funnel r ON r.user_pseudo_id=s.user_pseudo_id AND r.ga_session_id=s.ga_session_id GROUP BY 1,2,3;


-- Replace the earlier first-event shortcut with the qualifying ordered journey.
DROP VIEW IF EXISTS funnel;
CREATE VIEW funnel AS
SELECT 'Product view' stage,count(*) n FROM route_funnel
UNION ALL SELECT 'Cart after view',count(*) FROM route_funnel WHERE c IS NOT NULL
UNION ALL SELECT 'Checkout after cart',count(*) FROM route_funnel WHERE h IS NOT NULL
UNION ALL SELECT 'Purchase after checkout',count(*) FROM route_funnel WHERE p IS NOT NULL;

SELECT * FROM funnel;
-- Independent reach counts a stage even when earlier stages are missing.
SELECT sum(view_us IS NOT NULL) product_view_sessions,
 sum(cart_us IS NOT NULL) cart_sessions,
 sum(checkout_us IS NOT NULL) checkout_sessions,
 sum(bought) purchasing_sessions FROM fact_sessions;
-- Progression = current stage / previous stage. NULL means no prior sessions.
WITH stages AS (
 SELECT 1 step, 'Product view' stage, count(*) sessions FROM route_funnel
 UNION ALL SELECT 2,'Cart after view',count(*) FROM route_funnel WHERE c IS NOT NULL
 UNION ALL SELECT 3,'Checkout after cart',count(*) FROM route_funnel WHERE h IS NOT NULL
 UNION ALL SELECT 4,'Purchase after checkout',count(*) FROM route_funnel WHERE p IS NOT NULL
), previous AS (
 SELECT *,lag(sessions) OVER (ORDER BY step) prior_sessions FROM stages
)
SELECT stage,sessions,1.0*sessions/nullif(prior_sessions,0) progression,
 1.0-1.0*sessions/nullif(prior_sessions,0) drop_off FROM previous ORDER BY step;
-- All routes, including direct product entries and sessions without page_view.
SELECT * FROM entry_routes ORDER BY sessions DESC;

-- Q2 | What explains weekly changes in purchase value?
-- Purchase value = sessions x conversion x orders per purchasing session x AOV.
-- Shapley allocates the change across the four factors. The SQL below uses
-- subsets of the other factors with weights equivalent to averaging all 24
-- possible replacement orders. Contributions sum to the observed change.
-- This is arithmetic attribution, not evidence of causation.
-- The first and last weeks are partial for this dataset and are excluded.

DROP VIEW IF EXISTS weekly;
CREATE VIEW weekly AS
WITH a AS (SELECT date(day,'weekday 0','-6 days') week,count(*) sessions,sum(bought) buyers,sum(orders) orders,sum(revenue) revenue FROM fact_sessions GROUP BY 1)
SELECT *,1.0*buyers/sessions conversion,1.0*orders/nullif(buyers,0) orders_per_buyer,1.0*revenue/nullif(orders,0) aov,CASE WHEN week='2026-08-31' OR week='2026-11-30' THEN 0 ELSE 1 END complete FROM a;
DROP VIEW IF EXISTS shapley;
-- Consecutive complete weeks with nonzero buyers and orders. Subset-weight formula equivalent to averaging 24 permutations.
CREATE VIEW shapley AS
WITH RECURSIVE factors(i,name) AS (VALUES(0,'Sessions'),(1,'Conversion'),(2,'Orders per purchasing session'),(3,'AOV')),
-- Match each complete week with the preceding week.
pairs AS (SELECT a.week prior,b.week current,a.sessions a0,a.conversion a1,a.orders_per_buyer a2,a.aov a3,b.sessions b0,b.conversion b1,b.orders_per_buyer b2,b.aov b3,b.revenue-a.revenue delta FROM weekly a JOIN weekly b ON b.week=date(a.week,'+7 days') WHERE a.complete=1 AND b.complete=1 AND a.buyers>0 AND b.buyers>0 AND a.orders>0 AND b.orders>0),
-- Numbers 0 to 15 represent subsets of the four factors.
-- Bits 1, 2, 4 and 8 identify the four factors.
masks(m) AS (VALUES(0) UNION ALL SELECT m+1 FROM masks WHERE m<15),
-- For each factor, calculate its change times the other three factors.
-- The subset chooses which other factors use current versus prior values.
terms AS (SELECT p.prior,p.current,p.delta,f.i,f.name,m.m,
 (CASE f.i WHEN 0 THEN b0-a0 WHEN 1 THEN b1-a1 WHEN 2 THEN b2-a2 ELSE b3-a3 END) *
 (CASE WHEN f.i=0 THEN 1.0 WHEN (m.m & 1)!=0 THEN b0 ELSE a0 END) *
 (CASE WHEN f.i=1 THEN 1.0 WHEN (m.m & 2)!=0 THEN b1 ELSE a1 END) *
 (CASE WHEN f.i=2 THEN 1.0 WHEN (m.m & 4)!=0 THEN b2 ELSE a2 END) *
 (CASE WHEN f.i=3 THEN 1.0 WHEN (m.m & 8)!=0 THEN b3 ELSE a3 END) marginal,
 ((m.m & 1)!=0)+((m.m & 2)!=0)+((m.m & 4)!=0)+((m.m & 8)!=0) k
 FROM pairs p CROSS JOIN factors f CROSS JOIN masks m WHERE (m.m & (1 << f.i))=0)
-- Weight each subset by how often it occurs among the 24 possible orders.
-- k is the number of other factors already changed.
SELECT prior,current,name,sum(marginal * CASE WHEN k IN (0,3) THEN 0.25 ELSE 1.0/12 END) contribution,max(delta) total_change
FROM terms GROUP BY prior,current,i,name;

SELECT * FROM weekly ORDER BY week;
-- Show the four inputs side by side for each week.
SELECT week,sessions,buyers purchasing_sessions,orders,revenue purchase_value,
 conversion,orders_per_buyer,aov,complete FROM weekly ORDER BY week;
SELECT prior,current,name,round(contribution,2) contribution_inr,total_change
FROM shapley ORDER BY current,name;
-- This should be approximately zero for every pair, before rounding.
SELECT prior,current,sum(contribution)-max(total_change) reconciliation_error
FROM shapley GROUP BY prior,current ORDER BY current;

-- Q3 | How do devices and visit types compare?
-- A purchasing session counts once even if it has multiple orders.

DROP VIEW IF EXISTS device;
CREATE VIEW device AS SELECT device_category,CASE WHEN ga_session_number=1 THEN 'First' ELSE 'Returning' END visit_type,count(*) sessions,sum(bought) purchasing_sessions,sum(revenue) revenue,sum(checkout_us IS NOT NULL) checkout_sessions,sum(checkout_bought) checkout_purchases FROM fact_sessions GROUP BY 1,2;
DROP VIEW IF EXISTS checkout_strata;
CREATE VIEW checkout_strata AS SELECT device_category,traffic_source,traffic_medium,CASE WHEN ga_session_number=1 THEN 'First' ELSE 'Returning' END visit_type,count(*) n,sum(checkout_bought) completed FROM fact_sessions WHERE checkout_us IS NOT NULL GROUP BY 1,2,3,4;

SELECT device_category,visit_type,sessions,purchasing_sessions,
 1.0*purchasing_sessions/nullif(sessions,0) conversion,
 revenue,1.0*revenue/nullif(sessions,0) value_per_session
FROM device ORDER BY device_category,visit_type;
SELECT device_category,sum(sessions) sessions,sum(purchasing_sessions) purchasing_sessions,
 1.0*sum(purchasing_sessions)/nullif(sum(sessions),0) conversion
FROM device GROUP BY device_category;
-- Compare two observed conversion rates in percentage points. The statistical
-- check in bootstrap_analysis.py also accounts for repeated users and comparisons.
WITH rates AS (
 SELECT device_category,sum(sessions) n,sum(purchasing_sessions) b,
  1.0*sum(purchasing_sessions)/nullif(sum(sessions),0) rate
 FROM device GROUP BY device_category
)
SELECT a.device_category first_device,b.device_category second_device,
 a.n first_sessions,a.b first_purchases,b.n second_sessions,b.b second_purchases,
 100*(a.rate-b.rate) difference_pp
FROM rates a JOIN rates b ON a.device_category<b.device_category;
-- Device uncertainty is calculated by bootstrap_analysis.py at user level.

-- Q4 | Is mobile checkout weaker after allowing for traffic mix?
-- Compare only source/medium/visit-type groups seen on both devices.
-- Weight each shared group by its combined mobile and desktop starts.

DROP VIEW IF EXISTS adjusted_checkout;
CREATE VIEW adjusted_checkout AS
WITH strata AS (
 SELECT traffic_source,traffic_medium,visit_type,
 sum(CASE WHEN device_category='mobile' THEN n ELSE 0 END) m,
 sum(CASE WHEN device_category='mobile' THEN completed ELSE 0 END) mc,
 sum(CASE WHEN device_category='desktop' THEN n ELSE 0 END) d,
 sum(CASE WHEN device_category='desktop' THEN completed ELSE 0 END) dc
 FROM checkout_strata GROUP BY 1,2,3
), common AS (SELECT * FROM strata WHERE m>0 AND d>0)
SELECT sum(m) mobile_common,sum(d) desktop_common,
 sum((m+d)*1.0*mc/m)/sum(m+d) mobile_adjusted,
 sum((m+d)*1.0*dc/d)/sum(m+d) desktop_adjusted FROM common;
DROP VIEW IF EXISTS buyer_summary;
CREATE VIEW buyer_summary AS WITH u AS (SELECT user_pseudo_id,sum(orders) n FROM fact_sessions GROUP BY 1)
SELECT sum(n>0) buyers,sum(n>=2) repeat_buyers,1.0*sum(n>=2)/nullif(sum(n>0),0) repeat_rate FROM u;
DROP VIEW IF EXISTS feature_baseline;
CREATE VIEW feature_baseline AS
WITH split AS (SELECT *,CASE WHEN day<'2026-11-01' THEN 'Train' ELSE 'Test' END fold FROM checkout_features),
rules AS (SELECT *,CASE WHEN prior_views<=1 THEN 1 ELSE 0 END flag FROM split)
SELECT fold,count(*) n,sum(1-checkout_bought) abandoners,
 sum(flag) flagged,sum(flag*(1-checkout_bought)) true_positive
FROM rules GROUP BY fold;

SELECT device_category,sum(n) checkout_starts,sum(completed) completed,
 1.0*sum(completed)/nullif(sum(n),0) completion
FROM checkout_strata GROUP BY device_category;
SELECT * FROM checkout_strata ORDER BY traffic_source,traffic_medium,visit_type,device_category;
SELECT * FROM adjusted_checkout;

-- Q5 | Which sources bring valuable sessions?
-- Sum counts and value before dividing. No spend or margin is available.

DROP VIEW IF EXISTS channels;
CREATE VIEW channels AS SELECT traffic_source,traffic_medium,device_category,count(*) sessions,sum(bought) purchasing_sessions,sum(orders) orders,sum(revenue) revenue FROM fact_sessions GROUP BY 1,2,3;

SELECT traffic_source,traffic_medium,sum(sessions) sessions,
 sum(purchasing_sessions) purchasing_sessions,sum(orders) orders,sum(revenue) purchase_value,
 1.0*sum(purchasing_sessions)/nullif(sum(sessions),0) conversion,
 1.0*sum(revenue)/nullif(sum(sessions),0) value_per_session,
 1.0*sum(revenue)/nullif(sum(orders),0) aov
FROM channels GROUP BY traffic_source,traffic_medium ORDER BY value_per_session DESC;

-- Q6 | Which categories have low view-to-cart progression?
-- Count each session/product pair once. A later cart must be for the same item.
-- Price and discount bands are descriptive catalogue bands.

DROP VIEW IF EXISTS categories;
CREATE VIEW categories AS SELECT p.item_category category,s.device_category,
 CASE WHEN p.price<500 THEN '<500' WHEN p.price<1500 THEN '500–1499' ELSE '1500+' END price_band,
 CASE WHEN CAST(p.discount_pct AS REAL)<25 THEN '<25%' ELSE '25%+' END discount_band,
 count(*) viewed_pairs,sum(CASE WHEN sp.last_cart_us>sp.view_us THEN 1 ELSE 0 END) cart_pairs
FROM fact_session_products sp JOIN dim_products p USING(item_id) JOIN fact_sessions s USING(user_pseudo_id,ga_session_id)
WHERE sp.view_us IS NOT NULL GROUP BY 1,2,3,4;

SELECT category,sum(viewed_pairs) viewed_pairs,sum(cart_pairs) later_cart_pairs,
 1.0*sum(cart_pairs)/nullif(sum(viewed_pairs),0) progression
FROM categories GROUP BY category ORDER BY viewed_pairs DESC;
SELECT * FROM categories ORDER BY category,device_category,price_band,discount_band;

-- Q7 | Which behaviours are associated with returning within seven days?
-- Use the first observed session per user as the index. Require seven days of
-- observation after its end. A later session within that window counts as return.

DROP VIEW IF EXISTS retention;
CREATE VIEW retention AS
WITH ordered AS (SELECT *,row_number() OVER(PARTITION BY user_pseudo_id ORDER BY start_us) rn,lead(start_us) OVER(PARTITION BY user_pseudo_id ORDER BY start_us) next_us FROM fact_sessions),
depth AS (SELECT user_pseudo_id,ga_session_id,count(*) n FROM fact_session_products WHERE view_us IS NOT NULL GROUP BY 1,2)
SELECT CASE WHEN ga_session_number=1 THEN 'First-ever' ELSE 'Previously seen' END visit_type,wish,
 CASE WHEN coalesce(d.n,0)=0 THEN '0' WHEN d.n=1 THEN '1' WHEN d.n<=3 THEN '2–3' ELSE '4+' END depth,
 count(*) eligible,sum(CASE WHEN next_us<=end_us+604800000000 THEN 1 ELSE 0 END) returned
FROM ordered o LEFT JOIN depth d USING(user_pseudo_id,ga_session_id)
WHERE rn=1 AND end_us+604800000000 <= (SELECT max(event_timestamp) FROM fact_events)
GROUP BY 1,2,3;

SELECT wish,sum(eligible) eligible_users,sum(returned) returned,
 1.0*sum(returned)/nullif(sum(eligible),0) return_rate
FROM retention GROUP BY wish;
SELECT * FROM retention ORDER BY visit_type,wish,depth;
SELECT * FROM buyer_summary;

-- Q8 | Can we flag checkout sessions likely to abandon?
-- Features stop at the first checkout start. The outcome is whether a later
-- purchase occurred. The model is fitted in checkout_model.py using time splits.
-- The SQL rule below is a simple baseline, not the fitted model.

DROP VIEW IF EXISTS checkout_features;
CREATE VIEW checkout_features AS SELECT s.user_pseudo_id,s.ga_session_id,s.day,s.device_category,s.traffic_source,s.ga_session_number,s.checkout_bought,
 (SELECT count(*) FROM fact_events e WHERE e.user_pseudo_id=s.user_pseudo_id AND e.ga_session_id=s.ga_session_id AND e.event_name='view_item' AND e.event_timestamp<s.checkout_us) prior_views,
 (SELECT count(*) FROM fact_events e WHERE e.user_pseudo_id=s.user_pseudo_id AND e.ga_session_id=s.ga_session_id AND e.event_name='add_to_cart' AND e.event_timestamp<s.checkout_us) prior_cart_adds,
 (s.checkout_us-s.start_us)/1000000.0 seconds_to_checkout
 FROM fact_sessions s WHERE checkout_us IS NOT NULL;

SELECT day,device_category,traffic_source,ga_session_number,prior_views,
 prior_cart_adds,seconds_to_checkout,checkout_bought FROM checkout_features;
SELECT fold,n,abandoners,flagged,true_positive,
 1.0*true_positive/nullif(flagged,0) precision,
 1.0*true_positive/nullif(abandoners,0) recall FROM feature_baseline;
-- Model evaluation is in results/checkout_model.json after running checkout_model.py.

-- Q9 | What could better checkout completion be worth?
-- Assume one order per extra purchasing session and unchanged AOV.
-- These are hypothetical improvements of 1, 3 and 5 percentage points.

DROP VIEW IF EXISTS scenarios;
CREATE VIEW scenarios AS WITH uplift(pp) AS (VALUES(1),(3),(5)) SELECT pp,checkout_sessions eligible,checkout_sessions*pp/100.0 incremental_sessions,1.0*revenue/nullif(orders,0) assumed_aov,checkout_sessions*pp/100.0*revenue/nullif(orders,0) estimated_value FROM baseline CROSS JOIN uplift;
DROP VIEW IF EXISTS decision;
CREATE VIEW decision AS SELECT 'Mobile checkout' intervention,count(*) eligible FROM fact_sessions WHERE device_category='mobile' AND checkout_us IS NOT NULL
UNION ALL SELECT 'Product discovery',count(*) FROM fact_sessions WHERE view_us IS NOT NULL
UNION ALL SELECT 'Re-engagement',count(*) FROM (SELECT user_pseudo_id FROM fact_sessions GROUP BY 1 HAVING sum(bought)=0);
DROP VIEW IF EXISTS session_export;
CREATE VIEW session_export AS SELECT day,device_category,traffic_source,traffic_medium,CASE WHEN ga_session_number=1 THEN 'First' ELSE 'Returning' END visit_type,count(*) sessions,sum(bought) purchasing_sessions,sum(orders) orders,sum(revenue) revenue,sum(view_us IS NOT NULL) views,sum(cart_us IS NOT NULL) carts,sum(checkout_us IS NOT NULL) checkouts,sum(checkout_bought) completed FROM fact_sessions GROUP BY 1,2,3,4,5;
DROP VIEW IF EXISTS product_export;
CREATE VIEW product_export AS SELECT * FROM categories;

SELECT * FROM scenarios ORDER BY pp;

-- Q10 | What should we investigate first?
-- Review eligible audiences alongside Q1–Q9. The decision needs research and
-- effort estimates, so it cannot be calculated from a single score in SQL.
SELECT * FROM decision;
SELECT category,sum(viewed_pairs) viewed_pairs,sum(cart_pairs) later_cart_pairs,
 1.0*sum(cart_pairs)/nullif(sum(viewed_pairs),0) progression
FROM categories GROUP BY category ORDER BY viewed_pairs DESC;
SELECT * FROM adjusted_checkout;
SELECT wish,sum(eligible) eligible_users,sum(returned) returned,
 1.0*sum(returned)/nullif(sum(eligible),0) return_rate FROM retention GROUP BY wish;
-- Suggested decision: research Accessories information gaps first. Test a page
-- change only if research confirms a specific problem. See the walkthrough.

-- OPTIONAL SUPPLEMENT | Monthly comparison retained from the project.
-- The main presentation uses weekly contributions. Monthly totals are descriptive.

-- Calendar-month comparison in Asia/Kolkata, using session-start dates.
DROP VIEW IF EXISTS monthly;
CREATE VIEW monthly AS
SELECT substr(day,1,7) month,count(*) sessions,sum(bought) buyers,sum(orders) orders,sum(revenue) revenue,
 1.0*sum(bought)/count(*) conversion,
 1.0*sum(orders)/nullif(sum(bought),0) orders_per_buyer,
 1.0*sum(revenue)/nullif(sum(orders),0) aov
FROM fact_sessions GROUP BY 1;
DROP VIEW IF EXISTS monthly_shapley;
CREATE VIEW monthly_shapley AS
WITH RECURSIVE factors(i,name) AS (VALUES(0,'Sessions'),(1,'Conversion'),(2,'Orders per purchasing session'),(3,'AOV')),
pairs AS (SELECT a.month prior,b.month current,a.sessions a0,a.conversion a1,a.orders_per_buyer a2,a.aov a3,b.sessions b0,b.conversion b1,b.orders_per_buyer b2,b.aov b3,b.revenue-a.revenue delta FROM monthly a JOIN monthly b ON b.month=strftime('%Y-%m',date(a.month||'-01','+1 month')) WHERE a.buyers>0 AND b.buyers>0),
masks(m) AS (VALUES(0) UNION ALL SELECT m+1 FROM masks WHERE m<15),
terms AS (SELECT p.prior,p.current,p.delta,f.i,f.name,m.m,
 (CASE f.i WHEN 0 THEN b0-a0 WHEN 1 THEN b1-a1 WHEN 2 THEN b2-a2 ELSE b3-a3 END) *
 (CASE WHEN f.i=0 THEN 1.0 WHEN (m.m & 1)!=0 THEN b0 ELSE a0 END) *
 (CASE WHEN f.i=1 THEN 1.0 WHEN (m.m & 2)!=0 THEN b1 ELSE a1 END) *
 (CASE WHEN f.i=2 THEN 1.0 WHEN (m.m & 4)!=0 THEN b2 ELSE a2 END) *
 (CASE WHEN f.i=3 THEN 1.0 WHEN (m.m & 8)!=0 THEN b3 ELSE a3 END) marginal,
 ((m.m & 1)!=0)+((m.m & 2)!=0)+((m.m & 4)!=0)+((m.m & 8)!=0) k
 FROM pairs p CROSS JOIN factors f CROSS JOIN masks m WHERE (m.m & (1 << f.i))=0)
SELECT prior,current,name,sum(marginal*CASE WHEN k IN (0,3) THEN 0.25 ELSE 1.0/12 END) contribution,max(delta) total_change
FROM terms GROUP BY prior,current,i,name;

SELECT * FROM monthly ORDER BY month;
SELECT * FROM monthly_shapley ORDER BY current,name;
