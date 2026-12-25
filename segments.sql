--Сегментация пользователей
SELECT 
        segment_name,
        COUNT(*) AS users_count,
        ROUND(AVG(recency_days), 1) AS avg_recency,
        ROUND(AVG(frequency), 1) AS avg_frequency,
        ROUND(AVG(monetary), 2) AS avg_monetary
    FROM user_segments
    GROUP BY segment_name
    ORDER BY users_count DESC;