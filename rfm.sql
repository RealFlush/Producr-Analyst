/*RFM — это метод сегментации по трём измерениям:
R (Recency) — как давно пользователь был активен (дни с последнего действия)
F (Frequency) — как часто пользователь совершает действия (количество транзакций)
M (Monetary) — сколько денег пользователь тратит (сумма транзакций)
Champions (высокий R, F, M) — лояльные VIP-клиенты, даём им эксклюзивные бонусы
At Risk (низкий R, высокий F и M) — ценные, но уходят, нужна реактивация
Hibernating (низкий R, F, M) — почти ушли, не тратим на них ресурсы
New Users (высокий R, низкий F и M) — новички, нужен онбординг
Для каждого пользователя посчитать R, F, M
Разбить каждого на квантили (5 групп) по каждому измерению
Присвоить сегмент на основе комбинации квантилей
*/

with rfm_raw as (
select u.user_id, (CURRENT_DATE - MAX(deposit_ts)::date) as  recent_dep,
count(deposit_id) as frequency,
sum(amount_rub) as monetary
from users as u left join deposits as d on u.user_id = d.user_id where d.status = 'success'
group by u.user_id
),
rfm_score as(
select user_id, NTILE(5) OVER (ORDER BY recent_dep ASC) as r_score,
ntile(5) over (order by frequency asc) as f_score,
ntile(5) over(order by monetary asc)  as m_score
from rfm_raw
)

select
(case 
when r_score<=2 and f_score>=4 and m_score>=4 then 'Champions'
when r_score<=3 and f_score>=3 then 'Loyal'
when r_score<=3 and f_score <=2 then 'Potential Loyal'
when r_score>=4 and f_score >=3 then 'At Risk'
when r_score>=4 and f_score <=2 and m_score >=3 then 'Big Spenders'
when r_score >=4 and f_score <=2 then 'Hibernating'
else 'New/Others'
end) as segment,
count(rr.user_id) as num_users,
round(avg(recent_dep),2) as avg_recency,
round(avg(frequency),2) as avg_frequency,
round(avg(monetary),2) as avg_monetary
from rfm_score rs join rfm_raw rr on rs.user_id = rr.user_id
group by segment
order by avg_monetary desc
