--AB Test Onboarding

with assignments as (
select ea.user_id, ev.variant_name, ev.is_control, ea.assigned_ts from experiment_assignments as ea join experiment_variants ev on ea.variant_id = ev.variant_id
join experiments e on e.experiment_id = ea.experiment_id
where e.experiment_name = 'New Onboarding Flow Experiment 1'
),
user_metrics as (
select a.user_id,
max((case when amount_rub is not null then 1 else 0 end))  as has_deposit,
COALESCE(SUM(amount_rub), 0)  as deposit_amount
from assignments as a left join deposits d on d.user_id = a.user_id and d.deposit_ts >= a.assigned_ts AND d.status = 'success'
group by a.user_id
)

select 
variant_name, 
is_control,
count(distinct(um.user_id)) as users,
sum(has_deposit) as conversions,
round(sum(has_deposit)*100.0/count(distinct(um.user_id)),2) as conversion_rate,
round(avg (deposit_amount),2) as avg_deposit,
stddev(deposit_amount) as std_deposit

from user_metrics as um join assignments as a on a.user_id = um.user_id
group by variant_name, is_control
order by is_control desc