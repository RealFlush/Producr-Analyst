 -- DAU: уникальные пользователи, сделавшие ставку за каждый день
    WITH daily_active AS (
        SELECT 
            DATE(slip_ts) AS activity_date,
            COUNT(DISTINCT user_id) AS dau
        FROM bet_slips
        WHERE slip_ts >= '2026-11-01'
        GROUP BY DATE(slip_ts)
        ORDER BY activity_date
    ),
    -- MAU: уникальные пользователи за месяц
    monthly_active AS (
        SELECT 
            DATE_TRUNC('month', slip_ts) AS activity_month,
            COUNT(DISTINCT user_id) AS mau
        FROM bet_slips
        WHERE slip_ts >= '2026-11-01'
        GROUP BY DATE_TRUNC('month', slip_ts)
    )
    SELECT 
        'DAU (средний за ноябрь)' AS metric,
        ROUND(AVG(dau)::numeric, 0) AS value
    FROM daily_active
    WHERE activity_date >= '2026-11-01' 
      AND activity_date < '2026-12-01'
    
    UNION ALL
    
    SELECT 
        'MAU (ноябрь)',
        mau::numeric
    FROM monthly_active
    WHERE activity_month = '2026-11-01'
    
    UNION ALL
    
    SELECT 
        'Всего пользователей в базе',
        COUNT(*)::numeric
    FROM users;