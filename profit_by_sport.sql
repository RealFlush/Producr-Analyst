    SELECT 
        s.sport_name,
        COUNT(DISTINCT bs.user_id) AS active_players,
        COUNT(bs.slip_id) AS total_bets,
        SUM(bs.total_stake) AS total_turnover,
        SUM(CASE WHEN bs.status = 'won' THEN bs.actual_win ELSE 0 END) AS total_payout,
        SUM(bs.total_stake) - SUM(CASE WHEN bs.status = 'won' THEN bs.actual_win ELSE 0 END) AS profit,
        ROUND(
            (SUM(bs.total_stake) - SUM(CASE WHEN bs.status = 'won' THEN bs.actual_win ELSE 0 END)) 
            * 100.0 / NULLIF(SUM(bs.total_stake), 0), 
        2) AS margin_pct
    FROM bet_slips bs
    JOIN odds o ON bs.slip_id = o.odds_id
    JOIN matches m ON o.match_id = m.match_id
    JOIN leagues l ON m.league_id = l.league_id
    JOIN sports s ON l.sport_id = s.sport_id
    WHERE bs.slip_ts >= '2026-11-01'
    GROUP BY s.sport_name
    ORDER BY total_turnover DESC;