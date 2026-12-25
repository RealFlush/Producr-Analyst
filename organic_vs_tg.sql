--Кампания через тг канал, рег есть, но конверсии в ставки нет
WITH telegram_users AS (
    -- Когорта Telegram за последний месяц
    SELECT user_id, registration_ts
    FROM users
    WHERE traffic_source = 'telegram'
      AND registration_ts >= '2026-11-19'
      AND registration_ts < '2026-12-19'
),
organic_users AS (
    -- Когорта Organic за последний месяц
    SELECT user_id, registration_ts
    FROM users
    WHERE traffic_source = 'organic'
      AND registration_ts >= '2026-11-19'
      AND registration_ts < '2026-12-19'
),

-- Этап 2: Первый вход в приложение
first_app_open AS (
    SELECT user_id, MIN(event_ts) AS first_open_ts
    FROM events
    WHERE event_type = 'app_open'
    GROUP BY user_id
),

-- Этап 3: Просмотр матча (match_detail)
first_match_view AS (
    SELECT user_id, MIN(event_ts) AS first_match_ts
    FROM events
    WHERE event_type = 'page_view' AND page = 'match_detail'
    GROUP BY user_id
),

-- Этап 4: Первая ставка
first_bet AS (
    SELECT user_id, MIN(slip_ts) AS first_bet_ts
    FROM bet_slips
    GROUP BY user_id
),

-- Собираем воронку для Telegram
telegram_funnel AS (
    SELECT 
        COUNT(DISTINCT t.user_id) AS registered,
        COUNT(DISTINCT fao.user_id) AS opened_app,
        COUNT(DISTINCT fmv.user_id) AS viewed_match,
        COUNT(DISTINCT fb.user_id) AS placed_bet
    FROM telegram_users t
    LEFT JOIN first_app_open fao ON t.user_id = fao.user_id
    LEFT JOIN first_match_view fmv ON t.user_id = fmv.user_id
    LEFT JOIN first_bet fb ON t.user_id = fb.user_id
),

-- Собираем воронку для Organic
organic_funnel AS (
    SELECT 
        COUNT(DISTINCT o.user_id) AS registered,
        COUNT(DISTINCT fao.user_id) AS opened_app,
        COUNT(DISTINCT fmv.user_id) AS viewed_match,
        COUNT(DISTINCT fb.user_id) AS placed_bet
    FROM organic_users o
    LEFT JOIN first_app_open fao ON o.user_id = fao.user_id
    LEFT JOIN first_match_view fmv ON o.user_id = fmv.user_id
    LEFT JOIN first_bet fb ON o.user_id = fb.user_id
)

-- Финальное сравнение
SELECT 
    'Telegram' AS source,
    tf.registered,
    tf.opened_app,
    ROUND(tf.opened_app * 100.0 / NULLIF(tf.registered, 0), 2) AS conv_open_pct,
    tf.viewed_match,
    ROUND(tf.viewed_match * 100.0 / NULLIF(tf.opened_app, 0), 2) AS conv_match_pct,
    tf.placed_bet,
    ROUND(tf.placed_bet * 100.0 / NULLIF(tf.registered, 0), 2) AS conv_bet_pct
FROM telegram_funnel tf

UNION ALL

SELECT 
    'Organic' AS source,
    of.registered,
    of.opened_app,
    ROUND(of.opened_app * 100.0 / NULLIF(of.registered, 0), 2),
    of.viewed_match,
    ROUND(of.viewed_match * 100.0 / NULLIF(of.opened_app, 0), 2),
    of.placed_bet,
    ROUND(of.placed_bet * 100.0 / NULLIF(of.registered, 0), 2)
FROM organic_funnel of;