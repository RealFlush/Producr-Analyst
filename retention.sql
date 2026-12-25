   WITH october_cohort AS (
        -- Пользователи октября 2026
        SELECT user_id, registration_ts
        FROM users
        WHERE registration_ts >= '2026-10-01' 
          AND registration_ts < '2026-11-01'
    ),
    activity AS (
        -- Активность пользователей (первая ставка после регистрации)
        SELECT 
            user_id,
            MIN(slip_ts) AS first_bet_ts
        FROM bet_slips
        GROUP BY user_id
    )
    SELECT 
        COUNT(DISTINCT oc.user_id) AS cohort_size,
        COUNT(DISTINCT CASE 
            WHEN a.first_bet_ts IS NOT NULL 
             AND EXTRACT(DAY FROM a.first_bet_ts - oc.registration_ts) <= 7 
            THEN oc.user_id 
        END) AS retained_d7,
        COUNT(DISTINCT CASE 
            WHEN a.first_bet_ts IS NOT NULL 
             AND EXTRACT(DAY FROM a.first_bet_ts - oc.registration_ts) <= 14 
            THEN oc.user_id 
        END) AS retained_d14,
        COUNT(DISTINCT CASE 
            WHEN a.first_bet_ts IS NOT NULL 
             AND EXTRACT(DAY FROM a.first_bet_ts - oc.registration_ts) <= 30 
            THEN oc.user_id 
        END) AS retained_d30
    FROM october_cohort oc
    LEFT JOIN activity a ON oc.user_id = a.user_id;