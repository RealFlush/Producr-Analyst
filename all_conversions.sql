WITH registered as (
select user_id from users where registration_ts>='2026-01-01' and registration_ts<'2027-01-01'
),
first_deposit as (
select user_id, min(deposit_ts) from deposits where status = 'success' group by user_id

),
first_bet as (
select user_id, min(slip_ts) from bet_slips group by user_id
)

select
count(distinct r.user_id) as total_registered,
count(distinct fd.user_id) as total_deposited,
count(distinct fb.user_id) as total_betted,
round(count(distinct fd.user_id)*100.0/count(distinct r.user_id),2) as conv_reg_2_dep,
round(count(distinct fb.user_id)*100.0/count(distinct r.user_id),2) as conv_reg_2_bet,
round(count(distinct fb.user_id)*100.0/count(distinct fd.user_id),2) as conv_dep_2_bet
from registered as r 
left join first_deposit as fd on r.user_id = fd.user_id 
left join first_bet as fb on r.user_id  =fb.user_id