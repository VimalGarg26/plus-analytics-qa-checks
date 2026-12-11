-- FJ Factor+ Dec 9 — customer-level Claire Future + Gross-held-style Net identity
-- WARNING: Decision headline (~+$10) comes from claire_grossheld_decision.py (aggregate
-- Gross PC2 held + Morpheus BAU52W). This SQL uses Erhan segment Gross/BAU path components;
-- arm means will NOT match the aggregate bridge exactly. Use for component diagnostics /
-- Welch on net_right_incl when warehouse Gross≈sheet Gross.
--
-- Fix vs Erhan as-is:
--   plus_future_claire: remaining = adj_aor - (0.53 + boxes_post), monthly × 0.85
--   net_right_incl: Gross - BAU_only - Plus_full - Future_claire + fees


    WITH params AS (
      SELECT 'factor_plus_holdout_and_benefit_reduction' AS exp_id, 'FJ' AS market, DATE('2026-12-09') AS cutoff_dt,
             '2026-W50' AS max_completed_wk, 0.95 AS alpha_mo, 3.00 AS b_ord, 4.0 AS cap_cycles,
             5.00 AS d_bau_steady, 'CADENCE_SPLIT_PLUS_ONLY' AS bias_mode, 24.9900 AS f_mo_future
    ),
    cal AS (
      SELECT DISTINCT calendar_date, hellofresh_week, hellofresh_running_week
      FROM glue.public_edw_base_grain_live.calendar_date
    ),
    cust_dedup AS (
      SELECT LOWER(TRIM(USER_ID)) AS customer_uuid, GROUP_ID, TIMESTAMP AS alloc_ts, TO_DATE(TIMESTAMP) AS alloc_date,
             ROW_NUMBER() OVER (PARTITION BY LOWER(TRIM(USER_ID)) ORDER BY TIMESTAMP ASC) AS rn
      FROM glue.public_statsig_metrics_live.exposures_deduplicated_enriched
      WHERE EXPERIMENT_ID = 'factor_plus_holdout_and_benefit_reduction' AND TO_DATE(TIMESTAMP) BETWEEN DATE '2026-10-26' AND DATE '2026-11-11'
    ),
    alloc AS (
      SELECT d.customer_uuid, 'factor_plus_holdout_and_benefit_reduction' AS experiment_id, CASE WHEN d.GROUP_ID = '7HZxREsX5rPzn7A7khEIzM' THEN 'test_2' WHEN d.GROUP_ID = '7HZxRCNUD9G53I2bJ9J5gK' THEN 'test_1' WHEN d.GROUP_ID = '7HZxRB8SaRwAKiug81NrXI' THEN 'control' END AS variation_name, CASE WHEN d.GROUP_ID = '7HZxREsX5rPzn7A7khEIzM' THEN FALSE WHEN d.GROUP_ID = '7HZxRCNUD9G53I2bJ9J5gK' THEN FALSE WHEN d.GROUP_ID = '7HZxRB8SaRwAKiug81NrXI' THEN TRUE END AS is_control,
             d.alloc_ts, d.alloc_date, c.hellofresh_week AS allocation_hf_week
      FROM cust_dedup d LEFT JOIN cal c ON d.alloc_date = c.calendar_date WHERE d.rn = 1
    ),
    hist_ts AS (
      SELECT LOWER(TRIM(h.customer_uuid)) AS customer_uuid, h.conversion_timestamp, h.prediction_after_x_weeks,
             MAX(h.prediction_timestamp) AS readout_ts
      FROM glue.morpheus.historical_predictions h CROSS JOIN params prm
      WHERE h.country = prm.market AND LOWER(TRIM(h.customer_uuid)) IN (SELECT customer_uuid FROM alloc) AND h.update_week >= '2026-W40'
      GROUP BY 1, 2, 3
    ),
    morph_latest AS (
      SELECT LOWER(TRIM(m.customer_uuid)) AS customer_uuid, m.conversion_type, m.conversion_week, m.conversion_timestamp,
             COALESCE(h.readout_ts, m.conversion_timestamp + MAKE_INTERVAL(0, 0, 0, CAST((m.prediction_after_x_weeks + 1) * 7 AS INT))) AS readout_ts,
             m.prediction_after_x_weeks AS x_weeks, m.cancelled_at_prediction,
             m.box_count_at_prediction AS b_at, m.box_count_prediction_52w AS raw_b_52w,
             m.discount_redeemed_at_prediction AS d_at, m.discount_redeemed_prediction_52w AS raw_d_52w
      FROM glue.morpheus.predictions m CROSS JOIN params prm
      LEFT JOIN hist_ts h ON LOWER(TRIM(m.customer_uuid)) = h.customer_uuid
        AND m.conversion_timestamp = h.conversion_timestamp AND m.prediction_after_x_weeks = h.prediction_after_x_weeks
      WHERE m.country = prm.market
        AND LOWER(TRIM(m.customer_uuid)) IN (SELECT customer_uuid FROM alloc)
      QUALIFY ROW_NUMBER() OVER (PARTITION BY LOWER(TRIM(m.customer_uuid)) ORDER BY m.conversion_timestamp DESC, m.prediction_after_x_weeks DESC) = 1
    ),
    raw_dedup AS (
      SELECT r.*, ROW_NUMBER() OVER (PARTITION BY r.customer_id, r.subscription_id, r.event_type, r.occur_time ORDER BY r._metadata_offset DESC) AS rn
      FROM glue.private_benefit_pass_live.public_customer_benefit_pass_v1__raw r CROSS JOIN params prm
      WHERE COALESCE(r.business_unit, 'FJ') = prm.market
    ),
    plus_sub AS (
      SELECT LOWER(TRIM(customer_id)) AS customer_uuid, subscription_id,
             MIN(CASE WHEN event_type = 'EVENT_TYPE_SUBSCRIPTION_ACTIVATED' THEN occur_time END) AS act_ts,
             MIN_BY(CASE WHEN event_type = 'EVENT_TYPE_SUBSCRIPTION_ACTIVATED' THEN subscription_activated.renewal_context.cadence_days END,
                    CASE WHEN event_type = 'EVENT_TYPE_SUBSCRIPTION_ACTIVATED' THEN occur_time END) AS cadence_days,
             MIN(CASE WHEN event_type = 'EVENT_TYPE_SUBSCRIPTION_DEACTIVATION_REQUESTED' THEN occur_time END) AS deact_req_ts,
             MIN(CASE WHEN event_type = 'EVENT_TYPE_SUBSCRIPTION_DEACTIVATED' THEN occur_time END) AS deact_ts
      FROM raw_dedup WHERE rn = 1 GROUP BY 1, 2 HAVING act_ts IS NOT NULL
    ),
    plus_at_readout AS (
      SELECT a.customer_uuid, p.subscription_id, p.cadence_days, p.act_ts,
             CASE WHEN p.deact_ts IS NOT NULL AND p.deact_ts <= COALESCE(m.readout_ts, CAST(prm.cutoff_dt AS TIMESTAMP) + INTERVAL 1 DAY - INTERVAL 1 SECOND) THEN 1 ELSE 0 END AS is_deactivated,
             CASE WHEN p.deact_req_ts IS NOT NULL AND p.deact_req_ts <= COALESCE(m.readout_ts, CAST(prm.cutoff_dt AS TIMESTAMP) + INTERVAL 1 DAY - INTERVAL 1 SECOND) THEN 1 ELSE 0 END AS is_deact_req
      FROM alloc a
      JOIN morph_latest m ON a.customer_uuid = m.customer_uuid
      JOIN plus_sub p ON a.customer_uuid = p.customer_uuid
       AND p.act_ts <= COALESCE(m.readout_ts, CAST(DATE('2026-12-09') AS TIMESTAMP) + INTERVAL 1 DAY - INTERVAL 1 SECOND)
       AND (p.deact_ts IS NULL OR p.deact_ts >= COALESCE(m.conversion_timestamp, CAST(a.alloc_date AS TIMESTAMP)) - INTERVAL 2 DAYS)
      CROSS JOIN params prm
      QUALIFY ROW_NUMBER() OVER (PARTITION BY a.customer_uuid ORDER BY p.act_ts DESC) = 1
    ),
    fin_fees AS (
      SELECT LOWER(TRIM(f.customer_uuid)) AS customer_uuid, f.benefit_pass_subscription_id AS subscription_id, f.occur_time,
             TRY_CAST(f.plan_price_excl_tax AS DOUBLE) AS plan_price_excl_tax, COALESCE(am.is_refunded, FALSE) AS is_refunded
      FROM glue.public_ffdp_finance_plus_membership_live.plus_membership_revenue_enriched f CROSS JOIN params prm
      LEFT JOIN (
        SELECT DISTINCT am.bob_entity_code, LOWER(TRIM(am.customer_uuid)) AS customer_uuid, am.benefit_pass_subscription_id, am.plus_order_id, am.is_refunded
        FROM glue.public_ffdp_finance_plus_membership_live.plus_membership_amortized_revenue_enriched am
        WHERE am.bob_entity_code = 'FJ'
      ) am ON f.bob_entity_code = am.bob_entity_code AND LOWER(TRIM(f.customer_uuid)) = am.customer_uuid
           AND f.benefit_pass_subscription_id = am.benefit_pass_subscription_id AND f.plus_order_id = am.plus_order_id
      WHERE f.bob_entity_code = prm.market
    ),
    cust_fee AS (
      SELECT pr.customer_uuid,
             SUM(CASE WHEN f.occur_time <= COALESCE(m.readout_ts, CAST(prm.cutoff_dt AS TIMESTAMP) + INTERVAL 1 DAY - INTERVAL 1 SECOND) AND NOT f.is_refunded THEN f.plan_price_excl_tax ELSE 0.0 END) AS actual_plus_fee
      FROM plus_at_readout pr JOIN morph_latest m ON pr.customer_uuid = m.customer_uuid
      LEFT JOIN fin_fees f ON pr.customer_uuid = f.customer_uuid AND pr.subscription_id = f.subscription_id
      CROSS JOIN params prm GROUP BY 1
    ),
    cust_plus_orders_ranked AS (
      SELECT a.customer_uuid, CAST(m.b_at AS DOUBLE) AS b_at, COALESCE(TRY_CAST(o.plus_discount_spend AS DOUBLE), 0.0) AS plus_disc,
             ROW_NUMBER() OVER (PARTITION BY a.customer_uuid ORDER BY o.order_create_date ASC, o.composite_order_id ASC) AS ord_rn
      FROM alloc a JOIN morph_latest m ON a.customer_uuid = m.customer_uuid
      JOIN growth_analytics__nonsensitive__live.benefits_transformed.plus_membership_orders o
        ON a.customer_uuid = LOWER(TRIM(o.customer_uuid)) AND o.bob_entity_code = 'FJ'
       AND o.order_create_date >= TO_DATE(COALESCE(m.conversion_timestamp, CAST(a.alloc_date AS TIMESTAMP))) - INTERVAL 2 DAYS
       AND o.order_create_date <= DATE '2026-12-09'
       AND LOWER(TRIM(o.customer_uuid)) IN (SELECT customer_uuid FROM alloc)
    ),
    cust_plus_orders AS (
      SELECT a.customer_uuid,
             COALESCE(SUM(r.plus_disc), 0.0) AS actual_plus_discount,
             COALESCE(SUM(CASE WHEN r.ord_rn <= r.b_at THEN r.plus_disc ELSE 0.0 END), 0.0) AS actual_plus_discount_bat,
             CAST(COALESCE(COUNT(r.ord_rn), 0) AS DOUBLE) AS boxes_post
      FROM alloc a LEFT JOIN cust_plus_orders_ranked r ON a.customer_uuid = r.customer_uuid GROUP BY 1
    ),
    mkt_6w_seg_econ AS (
      SELECT CASE WHEN w.is_plus_active THEN 'Plus' ELSE 'Non_Plus' END AS econ_seg,
             SUM(TRY_CAST(w.total_gross_revenue AS DOUBLE)) / NULLIF(SUM(w.orders), 0) AS mkt_gross_aov,
             1.0 - SUM(CASE WHEN w.is_cost_mature THEN TRY_CAST(w.total_direct_cost AS DOUBLE) ELSE 0.0 END)
                 / NULLIF(SUM(CASE WHEN w.is_cost_mature THEN TRY_CAST(w.total_revenue_from_costs AS DOUBLE) ELSE 0.0 END), 0) AS mkt_mature_mpc2_pct
      FROM growth_analytics__nonsensitive__live.benefits_transformed.plus_membership_metrics_customer_weekly w CROSS JOIN params prm
      WHERE w.bob_entity_code = prm.market
        AND w.metric_hf_week_cnt BETWEEN (SELECT MAX(hellofresh_running_week) - 7 FROM cal WHERE hellofresh_week = prm.max_completed_wk)
                                     AND (SELECT MAX(hellofresh_running_week) - 2 FROM cal WHERE hellofresh_week = prm.max_completed_wk)
      GROUP BY 1
    ),
    arm_seg_econ_raw AS (
      SELECT a.variation_name, CASE WHEN w.is_plus_active THEN 'Plus' ELSE 'Non_Plus' END AS econ_seg,
             SUM(w.orders) AS total_orders_seg, SUM(CASE WHEN w.is_cost_mature THEN w.orders ELSE 0 END) AS mature_orders_seg,
             SUM(TRY_CAST(w.total_gross_revenue AS DOUBLE)) / NULLIF(SUM(w.orders), 0) AS raw_gross_aov,
             1.0 - SUM(CASE WHEN w.is_cost_mature THEN TRY_CAST(w.total_direct_cost AS DOUBLE) ELSE 0.0 END)
                 / NULLIF(SUM(CASE WHEN w.is_cost_mature THEN TRY_CAST(w.total_revenue_from_costs AS DOUBLE) ELSE 0.0 END), 0) AS raw_mature_mpc2_pct
      FROM alloc a JOIN morph_latest m ON a.customer_uuid = m.customer_uuid
      JOIN growth_analytics__nonsensitive__live.benefits_transformed.plus_membership_metrics_customer_weekly w
        ON a.customer_uuid = LOWER(TRIM(w.customer_uuid)) AND w.bob_entity_code = 'FJ' AND w.metric_hf_week BETWEEN a.allocation_hf_week AND '2026-W50'
      GROUP BY 1, 2
    ),
    arm_seg_econ AS (
      SELECT r.variation_name, r.econ_seg,
             IF(r.total_orders_seg >= 100, r.raw_gross_aov, mk.mkt_gross_aov) AS gross_aov,
             IF(r.mature_orders_seg >= 100, r.raw_mature_mpc2_pct, mk.mkt_mature_mpc2_pct) AS mature_mpc2_pct
      FROM arm_seg_econ_raw r LEFT JOIN mkt_6w_seg_econ mk ON r.econ_seg = mk.econ_seg
    ),
    arm_dplus AS (
      SELECT a.variation_name,
             CASE WHEN w.plus_membership_cadence = 365 THEN 'Annual_365' WHEN w.plus_membership_cadence = 28 THEN 'Monthly_28' ELSE 'Other' END AS cadence_label,
             SUM(w.orders) AS post_act_orders,
             SUM(TRY_CAST(w.plus_discount_spend AS DOUBLE)) / NULLIF(SUM(w.orders), 0) AS d_plus_arm
      FROM alloc a JOIN morph_latest m ON a.customer_uuid = m.customer_uuid
      JOIN growth_analytics__nonsensitive__live.benefits_transformed.plus_membership_metrics_customer_weekly w
        ON a.customer_uuid = LOWER(TRIM(w.customer_uuid)) AND w.bob_entity_code = 'FJ'
       AND w.is_plus_active = TRUE AND w.orders > 0 AND w.metric_hf_week_cnt > w.plus_membership_activation_hf_week_cnt
       AND w.metric_hf_week BETWEEN a.allocation_hf_week AND '2026-W50'
      GROUP BY 1, 2
    ),
    cust_base AS (
      SELECT a.variation_name, a.customer_uuid, a.alloc_date, m.x_weeks, m.cancelled_at_prediction,
             CASE WHEN pr.customer_uuid IS NULL THEN 'Non_Plus' WHEN pr.cadence_days = 28 THEN 'Monthly_28' WHEN pr.cadence_days = 365 THEN 'Annual_365' ELSE 'Other' END AS plus_cadence,
             CASE WHEN pr.customer_uuid IS NULL THEN FALSE WHEN pr.cadence_days = 28 THEN (pr.is_deactivated = 0 AND pr.is_deact_req = 0) WHEN pr.cadence_days = 365 THEN (pr.is_deactivated = 0) ELSE FALSE END AS is_plus_active_at_readout,
             CAST(m.b_at AS DOUBLE) AS b_at, CAST(m.raw_b_52w AS DOUBLE) AS raw_b_52w,
             CASE
               WHEN prm.bias_mode = 'UNADJUSTED_0PCT' THEN CAST(m.raw_b_52w AS DOUBLE)
               WHEN m.cancelled_at_prediction = 0 AND pr.customer_uuid IS NOT NULL AND pr.cadence_days = 365 THEN CAST(m.raw_b_52w AS DOUBLE) * 1.1539
               WHEN m.cancelled_at_prediction = 0 AND pr.customer_uuid IS NOT NULL AND pr.cadence_days = 28  THEN CAST(m.raw_b_52w AS DOUBLE) * 1.0368
               WHEN m.cancelled_at_prediction = 0 AND pr.customer_uuid IS NOT NULL THEN CAST(m.raw_b_52w AS DOUBLE) * 1.1170
               ELSE CAST(m.raw_b_52w AS DOUBLE)
             END AS adj_aor_52w,
             CAST(m.d_at AS DOUBLE) AS d_at, CAST(m.raw_d_52w AS DOUBLE) AS raw_d_52w,
             COALESCE(cf.actual_plus_fee, 0.0) AS actual_plus_fee,
             COALESCE(cpo.actual_plus_discount, 0.0) AS actual_plus_discount,
             COALESCE(cpo.actual_plus_discount_bat, 0.0) AS actual_plus_discount_bat,
             CAST(COALESCE(cpo.boxes_post, 0) AS DOUBLE) AS boxes_post,
             CASE WHEN dp.post_act_orders >= 50 THEN dp.d_plus_arm ELSE IF(a.variation_name = 'test_1', 14.95, 19.75) END AS d_plus_arm_obs,
             COALESCE(se.gross_aov, se_np.gross_aov, mk_np.mkt_gross_aov) AS seg_gross_aov,
             COALESCE(se.mature_mpc2_pct, se_np.mature_mpc2_pct, mk_np.mkt_mature_mpc2_pct) AS seg_mpc2,
             prm.alpha_mo, prm.b_ord, prm.cap_cycles, prm.f_mo_future, prm.d_bau_steady
      FROM alloc a
      JOIN morph_latest m ON a.customer_uuid = m.customer_uuid
      LEFT JOIN plus_at_readout pr ON a.customer_uuid = pr.customer_uuid
      LEFT JOIN cust_fee cf ON a.customer_uuid = cf.customer_uuid
      LEFT JOIN cust_plus_orders cpo ON a.customer_uuid = cpo.customer_uuid
      LEFT JOIN arm_dplus dp ON a.variation_name = dp.variation_name
       AND dp.cadence_label = CASE WHEN pr.cadence_days = 365 THEN 'Annual_365' WHEN pr.cadence_days = 28 THEN 'Monthly_28' ELSE 'Other' END
      LEFT JOIN arm_seg_econ se ON a.variation_name = se.variation_name AND se.econ_seg = IF(pr.customer_uuid IS NOT NULL, 'Plus', 'Non_Plus')
      LEFT JOIN (SELECT variation_name, gross_aov, mature_mpc2_pct FROM arm_seg_econ WHERE econ_seg = 'Non_Plus') se_np ON a.variation_name = se_np.variation_name
      LEFT JOIN mkt_6w_seg_econ mk_np ON mk_np.econ_seg = 'Non_Plus'
      CROSS JOIN params prm
    ),
    cust_discounts AS (
      SELECT *,
             CASE WHEN boxes_post > 0 OR is_plus_active_at_readout THEN 0.53 + boxes_post ELSE 0.0 END AS boxes_to_date,
             GREATEST(0.0, adj_aor_52w - b_at) AS remaining_boxes_erhan,
             CASE WHEN raw_b_52w - b_at > 0.05
                  THEN GREATEST(0.0, raw_d_52w - d_at) * LEAST(2.0, GREATEST(0.0, adj_aor_52w - b_at) / (raw_b_52w - b_at))
                  ELSE GREATEST(0.0, adj_aor_52w - b_at) * d_bau_steady END AS scaled_remaining_bau_discount,
             CASE WHEN NOT is_plus_active_at_readout THEN 0.0
                  WHEN plus_cadence = 'Annual_365' THEN GREATEST(0.0, adj_aor_52w - b_at) * 1.00 * COALESCE(d_plus_arm_obs, 0.0)
                  WHEN plus_cadence = 'Monthly_28' THEN GREATEST(0.0, adj_aor_52w - b_at) * alpha_mo * COALESCE(d_plus_arm_obs, 0.0)
                  ELSE 0.0 END AS plus_future_erhan,
             CASE WHEN NOT is_plus_active_at_readout THEN 0.0
                  WHEN plus_cadence = 'Annual_365' THEN GREATEST(0.0, adj_aor_52w - (0.53 + boxes_post)) * 1.00 * COALESCE(d_plus_arm_obs, 0.0)
                  WHEN plus_cadence = 'Monthly_28' THEN GREATEST(0.0, adj_aor_52w - (0.53 + boxes_post)) * 0.85 * COALESCE(d_plus_arm_obs, 0.0)
                  ELSE 0.0 END AS plus_future_claire
      FROM cust_base
    ),
    cust_metrics AS (
      SELECT *,
             adj_aor_52w * seg_gross_aov * seg_mpc2 AS gross_clv_52w_adj,
             d_at + scaled_remaining_bau_discount AS obs_plus_scaled_bau_disc,
             actual_plus_discount_bat + plus_future_erhan AS plus_total_erhan,
             actual_plus_discount + plus_future_claire AS plus_total_claire,
             CASE WHEN NOT is_plus_active_at_readout OR plus_cadence <> 'Monthly_28' THEN 0.0
                  ELSE LEAST(remaining_boxes_erhan * alpha_mo * (f_mo_future / b_ord), cap_cycles * f_mo_future, plus_future_erhan)
             END AS projected_future_plus_fee_conservative
      FROM cust_discounts
    ),
    cust_final_52w AS (
      SELECT *,
             -- Erhan as-is Net (reference)
             gross_clv_52w_adj - (obs_plus_scaled_bau_disc + plus_future_erhan)
               + actual_plus_fee + projected_future_plus_fee_conservative AS net_erhan_incl,
             -- RIGHT identity (Claire Gross-held):
             -- Gross - BAU_only - Plus_realized_full - Plus_future_claire + fees
             -- BAU_only = obs_plus_scaled_bau_disc - actual_plus_discount_bat
             gross_clv_52w_adj
               - (obs_plus_scaled_bau_disc - actual_plus_discount_bat)
               - actual_plus_discount
               - plus_future_claire
               + actual_plus_fee + projected_future_plus_fee_conservative AS net_right_incl,
             gross_clv_52w_adj
               - (obs_plus_scaled_bau_disc - actual_plus_discount_bat)
               - actual_plus_discount
               - plus_future_claire AS net_right_excl
      FROM cust_metrics
    )

SELECT
  variation_name,
  COUNT(DISTINCT customer_uuid) AS n,
  AVG(actual_plus_discount) AS avg_plus_full,
  AVG(plus_future_erhan) AS avg_fut_erhan,
  AVG(plus_future_claire) AS avg_fut_claire,
  AVG(plus_total_erhan) AS avg_plus_erhan,
  AVG(plus_total_claire) AS avg_plus_claire,
  AVG(obs_plus_scaled_bau_disc - actual_plus_discount_bat) AS avg_bau_only,
  AVG(gross_clv_52w_adj) AS avg_gross,
  VAR_SAMP(gross_clv_52w_adj) AS var_gross,
  AVG(actual_plus_fee + projected_future_plus_fee_conservative) AS avg_fee,
  AVG(net_erhan_incl) AS avg_net_erhan,
  VAR_SAMP(net_erhan_incl) AS var_net_erhan,
  AVG(net_right_incl) AS avg_net_right,
  VAR_SAMP(net_right_incl) AS var_net_right,
  AVG(net_right_excl) AS avg_net_right_excl,
  VAR_SAMP(net_right_excl) AS var_net_right_excl
FROM cust_final_52w
GROUP BY 1
ORDER BY 1
