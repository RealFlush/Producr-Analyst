--Воронка в ноябре
   WITH november_users AS (
        -- Пользователи, зарегистрированные в ноябре 2026
        SELECT user_id, registration_ts
        FROM users
        WHERE registration_ts >= '2026-11-01' 
          AND registration_ts < '2026-12-01'
    ),
    first_deposit AS (
        -- Первый успешный депозит
        SELECT user_id, MIN(transaction_ts) AS deposit_ts
        FROM transactions
        WHERE transaction_type = 'deposit' 
          AND status = 'success'
        GROUP BY user_id
    ),
    first_bet AS (
        -- Первая ставка
        SELECT user_id, MIN(slip_ts) AS bet_ts
        FROM bet_slips
        GROUP BY user_id
    )
    SELECT 
        'Регистрация (ноябрь)' AS stage,
        COUNT(*) AS users,
        100.0 AS conversion_pct
    FROM november_users
    
    UNION ALL
    
    SELECT 
        'Первый депозит',
        COUNT(DISTINCT fd.user_id),
        ROUND(COUNT(DISTINCT fd.user_id) * 100.0 / 
              NULLIF((SELECT COUNT(*) FROM november_users), 0), 2)
    FROM november_users nu
    JOIN first_deposit fd ON nu.user_id = fd.user_id
    
    UNION ALL
    
    SELECT 
        'Первая ставка',
        COUNT(DISTINCT fb.user_id),
        ROUND(COUNT(DISTINCT fb.user_id) * 100.0 / 
              NULLIF((SELECT COUNT(*) FROM november_users), 0), 2)
    FROM november_users nu
    JOIN first_bet fb ON nu.user_id = fb.user_id;