-- Проверка, что эксперимент не уронил другие метрики
-- средний чек, % оттоков, нагрузка на поддержку
SELECT 
    ev.variant_name,
    AVG(d.amount_rub) AS avg_deposit,
    PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY d.amount_rub) AS median_deposit,
    COUNT(DISTINCT CASE WHEN w.withdrawal_id IS NOT NULL THEN d.user_id END)::numeric 
        / NULLIF(COUNT(DISTINCT d.user_id),0) AS withdrawal_rate
FROM experiment_assignments ea
JOIN experiment_variants ev ON ev.variant_id = ea.variant_id
LEFT JOIN deposits d ON d.user_id = ea.user_id AND d.status = 'success'
LEFT JOIN withdrawals w ON w.user_id = ea.user_id
GROUP BY 1;
