WITH users_no_deposit AS (
    -- Пользователи, которые не делали депозит
    SELECT user_id
    FROM users
    WHERE user_id NOT IN (
        SELECT DISTINCT user_id 
        FROM transactions 
        WHERE transaction_type = 'deposit' 
          AND status = 'success'
    )
)
SELECT 
    t.transaction_type,
    COUNT(DISTINCT t.user_id) AS users_count,
    SUM(t.amount) AS total_amount,
    COUNT(*) AS transactions_count
FROM transactions t
JOIN users_no_deposit und ON t.user_id = und.user_id
WHERE t.status = 'success'
  AND t.transaction_type IN ('bonus', 'win', 'refund')
GROUP BY t.transaction_type
ORDER BY users_count DESC;