WITH user_cohort AS (
    SELECT user_id, DATE_TRUNC('month', registration_ts)::date AS cohort_month
    FROM users
    WHERE registration_ts >= '2025-01-01' AND registration_ts < '2027-01-01'
),
user_deposits AS (
    SELECT 
        uc.user_id,
        uc.cohort_month,
        DATE_TRUNC('month', d.deposit_ts)::date AS deposit_month,
        EXTRACT(YEAR FROM AGE(DATE_TRUNC('month', d.deposit_ts)::date, uc.cohort_month)) * 12 
            + EXTRACT(MONTH FROM AGE(DATE_TRUNC('month', d.deposit_ts)::date, uc.cohort_month)) AS month_number,
        d.amount_rub
    FROM user_cohort uc
    JOIN deposits d ON uc.user_id = d.user_id
    WHERE d.status = 'success'
),
monthly_gmv AS (
    SELECT 
        cohort_month,
        month_number,
        COUNT(DISTINCT user_id) AS paying_users,
        SUM(amount_rub) AS monthly_revenue
    FROM user_deposits
    GROUP BY cohort_month, month_number
),
cohort_size AS (
    SELECT cohort_month, COUNT(DISTINCT user_id) AS cohort_size
    FROM user_cohort
    GROUP BY cohort_month
)
SELECT 
    cs.cohort_month,
    mg.month_number,
    mg.paying_users,
    mg.monthly_revenue,
    SUM(mg.monthly_revenue) OVER (PARTITION BY cs.cohort_month ORDER BY mg.month_number) AS cumulative_revenue,
    ROUND(SUM(mg.monthly_revenue) OVER (PARTITION BY cs.cohort_month ORDER BY mg.month_number) / cs.cohort_size, 2) AS ltv
FROM cohort_size cs
JOIN monthly_gmv mg ON cs.cohort_month = mg.cohort_month
ORDER BY cs.cohort_month, mg.month_number;