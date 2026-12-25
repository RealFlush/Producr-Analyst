    SELECT 
        e.experiment_name,
        e.status,
        e.primary_metric,
        e.start_ts::date AS start_date,
        e.end_ts::date AS end_date,
        COUNT(DISTINCT ea.user_id) AS participants,
        COUNT(DISTINCT ev.variant_id) AS variants
    FROM experiments e
    LEFT JOIN experiment_assignments ea ON e.experiment_id = ea.experiment_id
    LEFT JOIN experiment_variants ev ON e.experiment_id = ev.experiment_id
    GROUP BY e.experiment_id, e.experiment_name, e.status, 
             e.primary_metric, e.start_ts, e.end_ts
    ORDER BY e.start_ts DESC
    LIMIT 5;