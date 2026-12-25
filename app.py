from __future__ import annotations

import os
from datetime import date, timedelta

import pandas as pd
import plotly.express as px
import plotly.graph_objects as go
import psycopg
import streamlit as st

st.set_page_config(
    page_title="Acquisition Quality Dashboard",
    page_icon="📊",
    layout="wide",
)

SETTLED_STATUSES = ("won", "lost", "cashout")
WON_LOST_STATUSES = ("won", "lost")


def get_db_dsn() -> str:
    if "postgres" in st.secrets:
        s = st.secrets["postgres"]
        return (
            f"host={s['host']} port={s.get('port', 5432)} "
            f"dbname={s['dbname']} user={s['user']} password={s['password']}"
        )
    return os.getenv(
        "DATABASE_URL",
        "postgresql://postgres:postgres@localhost:5432/bookmakers",
    )


@st.cache_data(ttl=300)
def load_filter_options(dsn: str) -> tuple[list[str], list[str], list[str], date, date]:
    query = """
        SELECT
            ARRAY(SELECT DISTINCT traffic_source FROM public.users WHERE traffic_source IS NOT NULL ORDER BY 1) AS channels,
            ARRAY(SELECT DISTINCT country_name FROM public.countries ORDER BY 1) AS countries,
            ARRAY(SELECT DISTINCT device_type FROM public.devices ORDER BY 1) AS devices,
            COALESCE((SELECT MIN(registration_ts::date) FROM public.users), CURRENT_DATE - 30) AS min_dt,
            COALESCE((SELECT MAX(registration_ts::date) FROM public.users), CURRENT_DATE) AS max_dt
    """
    with psycopg.connect(dsn) as conn:
        row = conn.execute(query).fetchone()
    channels, countries, devices, min_dt, max_dt = row
    return channels or [], countries or [], devices or [], min_dt, max_dt


@st.cache_data(ttl=120)
def query_df(dsn: str, sql: str, params: tuple) -> pd.DataFrame:
    with psycopg.connect(dsn) as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            cols = [desc.name for desc in cur.description]
            rows = cur.fetchall()
    return pd.DataFrame(rows, columns=cols)


def build_cohort_cte(
    start_dt: date,
    end_dt: date,
    channels: list[str],
    countries: list[str],
    devices: list[str],
) -> tuple[str, list]:
    clauses = ["u.registration_ts::date BETWEEN %s AND %s"]
    params: list = [start_dt, end_dt]

    if channels:
        clauses.append("u.traffic_source = ANY(%s)")
        params.append(channels)
    if countries:
        clauses.append("c.country_name = ANY(%s)")
        params.append(countries)
    if devices:
        clauses.append("d.device_type = ANY(%s)")
        params.append(devices)

    where_sql = " AND ".join(clauses)
    cte = f"""
        cohort AS (
            SELECT
                u.user_id,
                u.traffic_source AS channel,
                u.registration_ts::date AS reg_date,
                u.status,
                u.risk_score,
                u.kyc_status,
                u.vip_level,
                c.country_name,
                d.device_type
            FROM public.users u
            LEFT JOIN public.countries c ON c.country_id = u.country_id
            LEFT JOIN public.devices d ON d.device_id = u.device_id
            WHERE {where_sql}
        )
    """
    return cte, params


def fmt_num(val: float | int | None, suffix: str = "") -> str:
    if val is None or pd.isna(val):
        return "N/A"
    if abs(val) >= 1_000_000:
        return f"{val / 1_000_000:.2f}M{suffix}"
    if abs(val) >= 1_000:
        return f"{val / 1_000:.1f}K{suffix}"
    return f"{val:,.2f}{suffix}"


def main() -> None:
    st.title("Леон — Acquisition Quality Dashboard")
    st.caption(
        "Оценка качества рекламных каналов: конверсия и первый депозит, ценность игроков, "
        "зрелый Retention (D1–D14) и антифрод-сигналы."
    )

    dsn = get_db_dsn()

    try:
        channels_all, countries_all, devices_all, min_dt, max_dt = load_filter_options(dsn)
    except Exception as exc:
        st.error(f"Не удалось подключиться к PostgreSQL: {exc}")
        st.info("Задайте `DATABASE_URL` в окружении или секцию `[postgres]` в `.streamlit/secrets.toml`.")
        return

    # --- Sidebar Filters ---
    with st.sidebar:
        st.header("Фильтры")
        default_start = max(min_dt, max_dt - timedelta(days=29))
        date_range = st.date_input(
            "Период регистрации",
            value=(default_start, max_dt),
            min_value=min_dt,
            max_value=max_dt,
        )
        if isinstance(date_range, tuple) and len(date_range) == 2:
            start_dt, end_dt = date_range
        else:
            start_dt = end_dt = date_range

        sel_channels = st.multiselect("Источник трафика", channels_all, default=channels_all)
        sel_countries = st.multiselect("Страна", countries_all, default=countries_all)
        sel_devices = st.multiselect("Тип устройства", devices_all, default=devices_all)

        st.divider()
        shared_ip_threshold = st.slider("Порог повторяющихся IP (юзеров)", 2, 20, 3)
        high_risk_threshold = st.slider("Порог risk_score", 50, 95, 80)

    if not sel_channels:
        st.warning("Выберите хотя бы один источник трафика.")
        return

    cohort_cte, cohort_params = build_cohort_cte(
        start_dt, end_dt, sel_channels, sel_countries, sel_devices
    )

    # --- Payout Audit Banner (логика vw_bet_payout_quality) ---
    audit_df = query_df(
        dsn,
        """
        SELECT
            COUNT(*) FILTER (WHERE status = 'won' AND COALESCE(actual_win, 0) = 0) AS won_zero_payout,
            COUNT(*) FILTER (WHERE status IN ('won', 'lost', 'cashout')) AS settled_slips
        FROM public.bet_slips
        """,
        (),
    )
    won_zero = int(audit_df.loc[0, "won_zero_payout"] or 0) if not audit_df.empty else 0
    if won_zero > 0:
        st.warning(
            f"Аудит выплат (`CHECK_ACTUAL_WIN`): найдено {won_zero:,} выигрышных купонов с `actual_win = 0`. "
            "GGR, Hold и ROI по каналам заблокированы до проверки фактических выплат."
        )

    # --- 1. Acquisition & Quality Summary ---
    acq_sql = f"""
        WITH {cohort_cte},
        dep_tx AS (
            SELECT
                t.user_id,
                t.amount,
                ROW_NUMBER() OVER (PARTITION BY t.user_id ORDER BY t.transaction_ts, t.transaction_id) AS rn
            FROM public.transactions t
            JOIN cohort c ON c.user_id = t.user_id
            WHERE t.transaction_type = 'deposit' AND t.status = 'success'
        ),
        dep_agg AS (
            SELECT
                user_id,
                SUM(amount) AS deposit_sum,
                MAX(amount) FILTER (WHERE rn = 1) AS first_deposit_amount,
                MIN(CASE WHEN rn = 1 THEN amount END) AS first_dep_check
            FROM dep_tx
            GROUP BY user_id
        ),
        bonus_tx AS (
            SELECT
                t.user_id,
                MIN(t.transaction_ts) FILTER (WHERE t.transaction_type = 'bonus' AND t.status = 'success') AS first_bonus_ts,
                MIN(t.transaction_ts) FILTER (WHERE t.transaction_type = 'deposit' AND t.status = 'success') AS first_dep_ts,
                SUM(t.amount) FILTER (WHERE t.transaction_type = 'bonus' AND t.status = 'success') AS bonus_amount
            FROM public.transactions t
            JOIN cohort c ON c.user_id = t.user_id
            GROUP BY t.user_id
        ),
        slips_agg AS (
            SELECT
                bs.user_id,
                COUNT(*) FILTER (WHERE bs.status IN ('won', 'lost', 'cashout')) AS settled_slips,
                COUNT(*) FILTER (WHERE bs.status IN ('won', 'lost')) AS won_lost_slips,
                SUM(bs.total_stake) FILTER (WHERE bs.status IN ('won', 'lost', 'cashout')) AS turnover,
                SUM(bs.total_stake) FILTER (WHERE bs.status IN ('won', 'lost')) AS settled_stake,
                SUM(bs.actual_win) FILTER (WHERE bs.status = 'won') AS payouts,
                SUM(bs.total_stake) FILTER (WHERE bs.status IN ('won', 'lost', 'cashout') AND bs.is_freebet) AS freebet_stake,
                COUNT(*) FILTER (WHERE bs.status IN ('won', 'lost', 'cashout') AND bs.is_freebet) AS freebet_slips,
                COUNT(*) FILTER (WHERE bs.status = 'won' AND COALESCE(bs.actual_win, 0) = 0) AS won_zero_payout
            FROM public.bet_slips bs
            JOIN cohort c ON c.user_id = bs.user_id
            GROUP BY bs.user_id
        )
        SELECT
            c.channel,
            COUNT(*) AS registrations,
            COUNT(d.user_id) AS depositors,
            ROUND(100.0 * COUNT(d.user_id) / NULLIF(COUNT(*), 0), 2) AS dep_conv_pct,
            ROUND(AVG(d.first_deposit_amount), 2) AS avg_first_deposit,
            COALESCE(SUM(d.deposit_sum), 0) AS total_deposits,
            COUNT(s.user_id) FILTER (WHERE s.settled_slips > 0) AS bettors,
            COALESCE(SUM(s.settled_slips), 0) AS settled_slips,
            ROUND(COALESCE(SUM(s.settled_slips), 0)::numeric / NULLIF(COUNT(*), 0), 2) AS slips_per_reg,
            COALESCE(SUM(s.turnover), 0) AS turnover,
            ROUND(COALESCE(SUM(s.turnover), 0) / NULLIF(COUNT(s.user_id) FILTER (WHERE s.settled_slips > 0), 0), 2) AS turnover_per_bettors,
            COALESCE(SUM(s.freebet_stake), 0) AS freebet_stake,
            ROUND(100.0 * COALESCE(SUM(s.freebet_stake), 0) / NULLIF(COALESCE(SUM(s.turnover), 0), 0), 2) AS freebet_share_pct,
            COALESCE(SUM(b.bonus_amount), 0) AS bonus_amount,
            COUNT(*) FILTER (WHERE b.first_bonus_ts < b.first_dep_ts) AS bonus_before_dep_users,
            COUNT(*) FILTER (WHERE b.first_bonus_ts IS NOT NULL AND b.first_dep_ts IS NULL) AS bonus_no_dep_users,
            SUM(COALESCE(s.won_zero_payout, 0)) AS won_zero_payout,
            CASE
                WHEN SUM(COALESCE(s.won_zero_payout, 0)) > 0 THEN NULL
                ELSE ROUND(100.0 * (COALESCE(SUM(s.payouts), 0) - COALESCE(SUM(s.settled_stake), 0))
                     / NULLIF(COALESCE(SUM(s.settled_stake), 0), 0), 2)
            END AS roi_pct,
            ROUND(AVG(c.risk_score), 1) AS avg_risk_score,
            ROUND(100.0 * COUNT(*) FILTER (WHERE c.status = 'blocked') / NULLIF(COUNT(*), 0), 2) AS blocked_pct
        FROM cohort c
        LEFT JOIN dep_agg d ON d.user_id = c.user_id
        LEFT JOIN bonus_tx b ON b.user_id = c.user_id
        LEFT JOIN slips_agg s ON s.user_id = c.user_id
        GROUP BY c.channel
        ORDER BY registrations DESC
    """
    perf_df = query_df(dsn, acq_sql, tuple(cohort_params))

    if perf_df.empty:
        st.info("По выбранным фильтрам нет данных.")
        return

    for col in [
        "dep_conv_pct", "avg_first_deposit", "total_deposits", "slips_per_reg",
        "turnover", "turnover_per_bettors", "freebet_stake", "freebet_share_pct",
        "bonus_amount", "roi_pct", "avg_risk_score", "blocked_pct",
    ]:
        perf_df[col] = pd.to_numeric(perf_df[col], errors="coerce")

    # Top KPI strip
    k1, k2, k3, k4, k5 = st.columns(5)
    total_regs = int(perf_df["registrations"].sum())
    total_deps = int(perf_df["depositors"].sum())
    conv_overall = (100.0 * total_deps / total_regs) if total_regs else 0.0
    avg_first_dep = float(perf_df["avg_first_deposit"].mean())
    total_turnover = float(perf_df["turnover"].sum())

    k1.metric("Регистрации", f"{total_regs:,}")
    k2.metric("Депозиторы", f"{total_deps:,}")
    k3.metric("Конверсия в деп", f"{conv_overall:.2f}%")
    k4.metric("Средний 1-й депозит", fmt_num(avg_first_dep, " ₽"))
    k5.metric("Оборот (settled)", fmt_num(total_turnover, " ₽"))

    # --- Verdict: Volume vs Quality ---
    st.subheader("Главный вывод: объём регистраций против качества игроков")
    ret_sql = f"""
        WITH {cohort_cte},
        activity AS (
            SELECT DISTINCT bs.user_id, bs.slip_ts::date AS act_date
            FROM public.bet_slips bs
            JOIN cohort c ON c.user_id = bs.user_id
            WHERE bs.status IN ('won', 'lost', 'cashout')
        ),
        flags AS (
            SELECT
                c.user_id,
                c.channel,
                c.reg_date,
                BOOL_OR(a.act_date = c.reg_date + 1) AS d1,
                BOOL_OR(a.act_date BETWEEN c.reg_date + 1 AND c.reg_date + 3) AS d3,
                BOOL_OR(a.act_date BETWEEN c.reg_date + 1 AND c.reg_date + 7) AS d7,
                BOOL_OR(a.act_date BETWEEN c.reg_date + 1 AND c.reg_date + 14) AS d14
            FROM cohort c
            LEFT JOIN activity a ON a.user_id = c.user_id
            GROUP BY c.user_id, c.channel, c.reg_date
        )
        SELECT
            channel,
            ROUND(100.0 * COUNT(*) FILTER (WHERE reg_date <= CURRENT_DATE - 1 AND d1)
                  / NULLIF(COUNT(*) FILTER (WHERE reg_date <= CURRENT_DATE - 1), 0), 2) AS d1_pct,
            ROUND(100.0 * COUNT(*) FILTER (WHERE reg_date <= CURRENT_DATE - 3 AND d3)
                  / NULLIF(COUNT(*) FILTER (WHERE reg_date <= CURRENT_DATE - 3), 0), 2) AS d3_pct,
            ROUND(100.0 * COUNT(*) FILTER (WHERE reg_date <= CURRENT_DATE - 7 AND d7)
                  / NULLIF(COUNT(*) FILTER (WHERE reg_date <= CURRENT_DATE - 7), 0), 2) AS d7_pct,
            ROUND(100.0 * COUNT(*) FILTER (WHERE reg_date <= CURRENT_DATE - 14 AND d14)
                  / NULLIF(COUNT(*) FILTER (WHERE reg_date <= CURRENT_DATE - 14), 0), 2) AS d14_pct
        FROM flags
        GROUP BY channel
    """
    ret_df = query_df(dsn, ret_sql, tuple(cohort_params))
    for col in ["d1_pct", "d3_pct", "d7_pct", "d14_pct"]:
        ret_df[col] = pd.to_numeric(ret_df[col], errors="coerce")

    merged = perf_df.merge(ret_df, on="channel", how="left")

    def norm_col(s: pd.Series) -> pd.Series:
        span = s.max() - s.min()
        if pd.isna(span) or span == 0:
            return pd.Series(50.0, index=s.index)
        return (s - s.min()) / span * 100.0

    merged["quality_index"] = (
        0.30 * norm_col(merged["dep_conv_pct"].fillna(0))
        + 0.30 * norm_col(merged["turnover_per_bettors"].fillna(0))
        + 0.25 * norm_col(merged["d7_pct"].fillna(0))
        + 0.15 * (100.0 - norm_col(merged["avg_risk_score"].fillna(50)))
    ).round(1)

    scatter_fig = px.scatter(
        merged,
        x="registrations",
        y="quality_index",
        size="turnover",
        color="channel",
        hover_data=["dep_conv_pct", "avg_first_deposit", "turnover_per_bettors", "d7_pct"],
        title="Матрица каналов: объём регистраций (X) vs Индекс качества (Y), размер = оборот",
    )
    st.plotly_chart(scatter_fig, use_container_width=True)

    # --- Tabs for the 4 Blocks ---
    tab1, tab2, tab3, tab4 = st.tabs(
        [
            "1. Acquisition",
            "2. Player Quality",
            "3. Retention (D1–D14)",
            "4. Fraud & Risk",
        ]
    )

    with tab1:
        c_left, c_right = st.columns(2)
        with c_left:
            fig = px.bar(
                perf_df.sort_values("dep_conv_pct", ascending=True),
                x="dep_conv_pct",
                y="channel",
                orientation="h",
                title="Конверсия в депозит (%)",
                text_auto=".2f",
            )
            st.plotly_chart(fig, use_container_width=True)
        with c_right:
            fig = px.bar(
                perf_df.sort_values("avg_first_deposit", ascending=True),
                x="avg_first_deposit",
                y="channel",
                orientation="h",
                title="Средний первый депозит (₽)",
                text_auto=".0f",
            )
            st.plotly_chart(fig, use_container_width=True)

        st.dataframe(
            perf_df[
                ["channel", "registrations", "depositors", "dep_conv_pct", "avg_first_deposit", "total_deposits"]
            ],
            use_container_width=True,
            hide_index=True,
        )

    with tab2:
        c_left, c_right = st.columns(2)
        with c_left:
            fig = px.bar(
                perf_df.sort_values("turnover_per_bettors", ascending=True),
                x="turnover_per_bettors",
                y="channel",
                orientation="h",
                title="Оборот на активного игрока (₽)",
                text_auto=".0f",
            )
            st.plotly_chart(fig, use_container_width=True)
        with c_right:
            fig = px.bar(
                perf_df.sort_values("freebet_share_pct", ascending=True),
                x="freebet_share_pct",
                y="channel",
                orientation="h",
                title="Доля фрибетов в обороте (%)",
                text_auto=".2f",
            )
            st.plotly_chart(fig, use_container_width=True)

        st.dataframe(
            perf_df[
                [
                    "channel", "bettors", "settled_slips", "slips_per_reg",
                    "turnover_per_bettors", "freebet_stake", "freebet_share_pct",
                    "bonus_amount", "roi_pct",
                ]
            ],
            use_container_width=True,
            hide_index=True,
        )

    with tab3:
        ret_melt = ret_df.melt(
            id_vars="channel",
            value_vars=["d1_pct", "d3_pct", "d7_pct", "d14_pct"],
            var_name="horizon",
            value_name="retention_pct",
        )
        fig = px.line(
            ret_melt,
            x="horizon",
            y="retention_pct",
            color="channel",
            markers=True,
            title="Кривые зрелого Retention по каналам (%)",
        )
        st.plotly_chart(fig, use_container_width=True)
        st.dataframe(ret_df.sort_values("d7_pct", ascending=False), use_container_width=True, hide_index=True)

    with tab4:
        f_col1, f_col2 = st.columns(2)
        with f_col1:
            fig = px.bar(
                perf_df.sort_values("avg_risk_score", ascending=False),
                x="channel",
                y="avg_risk_score",
                title="Средний risk_score по каналам",
                text_auto=".1f",
            )
            st.plotly_chart(fig, use_container_width=True)
        with f_col2:
            bonus_anom = perf_df[["channel", "bonus_before_dep_users", "bonus_no_dep_users", "blocked_pct"]]
            st.markdown("**Бонусные и статус-аномалии**")
            st.dataframe(bonus_anom, use_container_width=True, hide_index=True)

        # Повторяющиеся IP
        ip_sql = """
            SELECT
                s.ip_address,
                u.traffic_source AS channel,
                COUNT(DISTINCT s.user_id) AS users_count,
                COUNT(*) AS sessions_count,
                MIN(s.session_start) AS first_seen,
                MAX(s.session_start) AS last_seen
            FROM public.sessions s
            JOIN public.users u ON u.user_id = s.user_id
            WHERE s.ip_address IS NOT NULL
              AND u.traffic_source = ANY(%s)
            GROUP BY s.ip_address, u.traffic_source
            HAVING COUNT(DISTINCT s.user_id) >= %s
            ORDER BY users_count DESC
            LIMIT 200
        """
        ip_df = query_df(dsn, ip_sql, (sel_channels, shared_ip_threshold))
        st.markdown("**Повторяющиеся IP-адреса (сигнал для проверки)**")
        if ip_df.empty:
            st.info("Повторяющихся IP выше порога не найдено (в текущем дампе `sessions.ip_address` пуст).")
        else:
            st.dataframe(ip_df, use_container_width=True, hide_index=True)

        # Высокий риск / подозрительные группы
        risk_sql = f"""
            WITH {cohort_cte}
            SELECT
                channel,
                country_name,
                device_type,
                COUNT(*) AS users_cnt,
                ROUND(AVG(risk_score), 1) AS avg_risk,
                COUNT(*) FILTER (WHERE status = 'blocked') AS blocked_cnt
            FROM cohort
            GROUP BY channel, country_name, device_type
            HAVING AVG(risk_score) >= %s
            ORDER BY avg_risk DESC, users_cnt DESC
            LIMIT 100
        """
        risk_df = query_df(dsn, risk_sql, tuple(cohort_params) + (high_risk_threshold,))
        st.markdown("**Подозрительные группы (канал × страна × устройство)**")
        st.dataframe(risk_df, use_container_width=True, hide_index=True)

        # Структура ставок и аномалии (низкие кэфы / фрибеты)
        mix_sql = f"""
            WITH {cohort_cte}
            SELECT
                c.channel,
                COALESCE(sp.sport_name, 'Unknown') AS sport,
                bs.slip_type,
                bs.is_live,
                bs.is_freebet,
                COUNT(DISTINCT bs.slip_id) AS slips,
                ROUND(AVG(bs.total_odds), 2) AS avg_odds,
                ROUND(COALESCE(SUM(bs.total_stake), 0), 2) AS stake_sum
            FROM cohort c
            JOIN public.bet_slips bs ON bs.user_id = c.user_id
            LEFT JOIN public.bets b ON b.slip_id = bs.slip_id
            LEFT JOIN public.matches m ON m.match_id = b.match_id
            LEFT JOIN public.leagues l ON l.league_id = m.league_id
            LEFT JOIN public.sports sp ON sp.sport_id = l.sport_id
            WHERE bs.status IN ('won', 'lost', 'cashout')
            GROUP BY c.channel, sp.sport_name, bs.slip_type, bs.is_live, bs.is_freebet
            ORDER BY stake_sum DESC
            LIMIT 200
        """
        mix_df = query_df(dsn, mix_sql, tuple(cohort_params))
        st.markdown("**Структура ставок (микс)**")
        st.dataframe(mix_df, use_container_width=True, hide_index=True)


if __name__ == "__main__":
    main()