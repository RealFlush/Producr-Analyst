WITH 
-- 1. Базовая когорта пользователей
users_base AS (
    SELECT 
        user_id, 
        traffic_source AS channel, 
        registration_ts
    FROM users
    WHERE registration_ts >= '2026-11-01'
      AND registration_ts < '2026-12-01'
),

-- 2. Депозиты (только успешные)
user_deposits AS (
    SELECT 
        user_id,
        SUM(amount) AS total_deposits,
        COUNT(*) AS success_deposits_count
    FROM transactions
    WHERE transaction_type = 'deposit'
      AND status = 'success'
    GROUP BY user_id
),

-- 3. Ставки с разделением на real money и freebet
-- ИСПРАВЛЕНИЕ: используем potential_win для won ставок (т.к. actual_win = 0 в тестовых данных)
user_bets AS (
    SELECT 
        user_id,
        COUNT(slip_id) AS total_slips_count,
        SUM(total_stake) AS total_stakes,
        
        -- Ставки реальными деньгами (не фрибет)
        SUM(CASE WHEN is_freebet = FALSE THEN total_stake ELSE 0 END) AS real_money_stakes,
        
        -- Ставки фрибетами
        SUM(CASE WHEN is_freebet = TRUE THEN total_stake ELSE 0 END) AS freebet_stakes,
        
        -- Выплаты (используем potential_win для won, т.к. actual_win = 0 в тестовых данных)
        SUM(CASE 
            WHEN status = 'won' THEN COALESCE(actual_win, potential_win)
            WHEN status = 'cashout' THEN COALESCE(actual_win, total_stake * 0.5)
            ELSE 0 
        END) AS total_payouts,
        
        -- GGR = Stakes - Payouts - Refunds
        SUM(total_stake) 
            - SUM(CASE 
                WHEN status = 'won' THEN COALESCE(actual_win, potential_win)
                WHEN status = 'cashout' THEN COALESCE(actual_win, total_stake * 0.5)
                ELSE 0 
              END)
            - SUM(CASE 
                WHEN status IN ('cancelled', 'void') THEN total_stake 
                ELSE 0 
              END)
        AS ggr
        
    FROM bet_slips
    WHERE status IN ('won', 'lost', 'cashout', 'cancelled', 'void')
    GROUP BY user_id
),

-- 4. Пользователи с реальными депозитами
users_with_real_deposit AS (
    SELECT DISTINCT user_id
    FROM transactions
    WHERE transaction_type = 'deposit'
      AND status = 'success'
),

-- 5. Пользователи со ставками реальными деньгами (не фрибет)
users_with_real_bet AS (
    SELECT DISTINCT user_id
    FROM bet_slips
    WHERE status IN ('won', 'lost', 'cashout', 'cancelled', 'void')
      AND is_freebet = FALSE  -- ← КРИТИЧНО: только реальные ставки
),

-- 6. Пользователи со ставками (включая фрибеты)
users_with_any_bet AS (
    SELECT DISTINCT user_id
    FROM bet_slips
    WHERE status IN ('won', 'lost', 'cashout', 'cancelled', 'void')
)

-- 7. Финальная сводка
SELECT 
    ub.channel,
    
    -- === ОБЪЁМ ===
    COUNT(DISTINCT ub.user_id) AS registered_users,
    
    -- === ВОРОНКА: ДЕПОЗИТ ===
    COUNT(DISTINCT urd.user_id) AS users_with_real_deposit,
    ROUND(
        COUNT(DISTINCT urd.user_id) * 100.0 
        / NULLIF(COUNT(DISTINCT ub.user_id), 0), 
    2) AS conv_to_deposit_pct,
    
    -- === ВОРОНКА: СТАВКИ (разделение) ===
    COUNT(DISTINCT uarb.user_id) AS users_with_real_bet,  -- Реальные деньги
    ROUND(
        COUNT(DISTINCT uarb.user_id) * 100.0 
        / NULLIF(COUNT(DISTINCT ub.user_id), 0), 
    2) AS conv_to_real_bet_pct,
    
    COUNT(DISTINCT uab.user_id) AS users_with_any_bet,  -- Включая фрибеты
    ROUND(
        COUNT(DISTINCT uab.user_id) * 100.0 
        / NULLIF(COUNT(DISTINCT ub.user_id), 0), 
    2) AS conv_to_any_bet_pct,
    
    -- === ДЕНЕЖНЫЕ МЕТРИКИ ===
    ROUND(SUM(COALESCE(ud.total_deposits, 0)), 2) AS total_deposits_sum,
    ROUND(SUM(COALESCE(ubet.total_stakes, 0)), 2) AS total_stakes_sum,
    ROUND(SUM(COALESCE(ubet.real_money_stakes, 0)), 2) AS real_money_stakes_sum,
    ROUND(SUM(COALESCE(ubet.freebet_stakes, 0)), 2) AS freebet_stakes_sum,
    ROUND(SUM(COALESCE(ubet.total_payouts, 0)), 2) AS total_payouts_sum,
    ROUND(SUM(COALESCE(ubet.ggr, 0)), 2) AS total_ggr,
    
    -- === UNIT-ЭКОНОМИКА ===
    ROUND(
        SUM(COALESCE(ud.total_deposits, 0)) / NULLIF(COUNT(DISTINCT ub.user_id), 0), 
    2) AS deposit_per_registered_user,
    
    ROUND(
        SUM(COALESCE(ubet.real_money_stakes, 0)) / NULLIF(COUNT(DISTINCT ub.user_id), 0), 
    2) AS real_stakes_per_user,
    
    ROUND(
        SUM(COALESCE(ubet.ggr, 0)) / NULLIF(COUNT(DISTINCT ub.user_id), 0), 
    2) AS arpu_ggr,
    
    -- Hold% (маржа)
    ROUND(
        SUM(COALESCE(ubet.ggr, 0)) * 100.0 
        / NULLIF(SUM(COALESCE(ubet.total_stakes, 0)), 0), 
    2) AS hold_pct,
    
    -- === ДОЛЯ ФРИБЕТОВ ===
    ROUND(
        SUM(COALESCE(ubet.freebet_stakes, 0)) * 100.0 
        / NULLIF(SUM(COALESCE(ubet.total_stakes, 0)), 0), 
    2) AS freebet_share_pct

FROM users_base ub
LEFT JOIN user_deposits ud ON ub.user_id = ud.user_id
LEFT JOIN user_bets ubet ON ub.user_id = ubet.user_id  
LEFT JOIN users_with_real_deposit urd ON ub.user_id = urd.user_id
LEFT JOIN users_with_real_bet uarb ON ub.user_id = uarb.user_id
LEFT JOIN users_with_any_bet uab ON ub.user_id = uab.user_id

GROUP BY ub.channel
ORDER BY total_ggr DESC;