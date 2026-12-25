-- DAU / WAU / MAU за последние 30 дней
WITH daily_active AS (
    SELECT DATE(event_ts) AS dt, COUNT(DISTINCT user_id) AS dau
    FROM bookmakers.events
    WHERE event_ts >= CURRENT_DATE - INTERVAL '30 days'
    GROUP BY 1
),
weekly_active AS (
    SELECT DATE_TRUNC('week', event_ts) AS wk, COUNT(DISTINCT user_id) AS wau
    FROM bookmakers.events
    WHERE event_ts >= CURRENT_DATE - INTERVAL '12 weeks'
    GROUP BY 1
),
monthly_active AS (
    SELECT DATE_TRUNC('month', event_ts) AS mn, COUNT(DISTINCT user_id) AS mau
    FROM bookmakers.events
    WHERE event_ts >= CURRENT_DATE - INTERVAL '12 months'
    GROUP BY 1
)
SELECT * FROM monthly_active ORDER BY mn DESC;

-- Sticky factor (DAU/MAU) — показатель вовлечённости
SELECT 
    DATE_TRUNC('month', e.event_ts) AS mn,
    COUNT(DISTINCT CASE WHEN DATE(e.event_ts) = d.dt THEN e.user_id END) AS avg_dau,
    COUNT(DISTINCT e.user_id) AS mau,
    ROUND(COUNT(DISTINCT CASE WHEN DATE(e.event_ts) = d.dt THEN e.user_id END)::numeric 
          / NULLIF(COUNT(DISTINCT e.user_id),0) * 100, 2) AS sticky_pct
FROM bookmakers.events e
CROSS JOIN (SELECT DISTINCT DATE(event_ts) AS dt FROM bookmakers.events 
            WHERE event_ts >= CURRENT_DATE - INTERVAL '30 days') d
WHERE e.event_ts >= CURRENT_DATE - INTERVAL '30 days'
GROUP BY 1;
