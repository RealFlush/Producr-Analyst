--Аномалия: конверсия упала с 85 до 68% за выхи

WITH params AS (
    SELECT
        TIMESTAMP '2026-12-12 00:00:00' AS base_start,
        TIMESTAMP '2026-12-15 00:00:00' AS base_end,
        TIMESTAMP '2026-12-19 00:00:00' AS inc_start,
        TIMESTAMP '2026-12-22 00:00:00' AS inc_end
),
dep AS (
    SELECT
        t.transaction_id,
        t.status,
        CASE
            WHEN t.transaction_ts >= p.base_start
             AND t.transaction_ts <  p.base_end THEN 'baseline'
            WHEN t.transaction_ts >= p.inc_start
             AND t.transaction_ts <  p.inc_end THEN 'incident'
        END AS period,
        COALESCE(pm.method_name, 'unknown') AS payment_method,
        COALESCE(d.device_type, 'unknown') AS device,
        COALESCE(c.country_name, 'unknown') AS country,
        COALESCE(u.traffic_source, 'unknown') AS traffic_source
    FROM transactions t
    CROSS JOIN params p
    LEFT JOIN payment_methods pm ON pm.method_id = t.payment_method_id
    LEFT JOIN users u ON u.user_id = t.user_id
    LEFT JOIN devices d ON d.device_id = u.device_id
    LEFT JOIN countries c ON c.country_id = u.country_id
    WHERE t.transaction_type = 'deposit'
      AND t.transaction_ts >= p.base_start
      AND t.transaction_ts <  p.inc_end
),
all_dims AS (
    SELECT period, 'payment_method' AS dimension, payment_method AS dim_value, status
    FROM dep WHERE period IS NOT NULL

    UNION ALL

    SELECT period, 'device', device, status
    FROM dep WHERE period IS NOT NULL

    UNION ALL

    SELECT period, 'country', country, status
    FROM dep WHERE period IS NOT NULL

    UNION ALL

    SELECT period, 'traffic_source', traffic_source, status
    FROM dep WHERE period IS NOT NULL
),
agg AS (
    SELECT
        dimension,
        dim_value,
        period,
        COUNT(*) AS initiated,
        COUNT(*) FILTER (WHERE status = 'success') AS success,
        COUNT(*) FILTER (WHERE status = 'success')::numeric
            / NULLIF(COUNT(*), 0) AS conv
    FROM all_dims
    GROUP BY dimension, dim_value, period
),
pivot AS (
    SELECT
        dimension,
        dim_value,
        MAX(initiated) FILTER (WHERE period = 'baseline') AS base_init,
        MAX(success)   FILTER (WHERE period = 'baseline') AS base_success,
        MAX(conv)      FILTER (WHERE period = 'baseline') AS base_conv,
        MAX(initiated) FILTER (WHERE period = 'incident') AS inc_init,
        MAX(success)   FILTER (WHERE period = 'incident') AS inc_success,
        MAX(conv)      FILTER (WHERE period = 'incident') AS inc_conv
    FROM agg
    GROUP BY dimension, dim_value
),
-- 1. Сначала отбираем сегменты с достаточным объёмом
filtered AS (
    SELECT *
    FROM pivot
    WHERE base_init >= 30
      AND inc_init  >= 30
),
-- 2. Отдельным шагом считаем суммарный inc_init по dimension
with_totals AS (
    SELECT
        *,
        SUM(inc_init) OVER (PARTITION BY dimension) AS dim_inc_init
    FROM filtered
),
-- 3. Считаем вклад сегмента в падение внутри dimension
scored AS (
    SELECT
        *,
        (base_conv - inc_conv) AS drop_pp,
        (base_conv - inc_conv) * inc_init
            / NULLIF(dim_inc_init, 0) AS contribution_within_dim
    FROM with_totals
),
-- 4. Ранжируем уже по готовому contribution_within_dim
ranked AS (
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY dimension
            ORDER BY contribution_within_dim DESC NULLS LAST,
                     inc_init DESC
        ) AS rn
    FROM scored
)
SELECT
    dimension,
    dim_value,
    base_init,
    base_success,
    ROUND(base_conv, 4) AS base_conv,
    inc_init,
    inc_success,
    ROUND(inc_conv, 4) AS inc_conv,
    ROUND(drop_pp, 4) AS drop_pp,
    ROUND(contribution_within_dim, 4) AS contribution_within_dim
FROM ranked
WHERE rn <= 5
ORDER BY dimension, rn;

--Итого проблема с криптой