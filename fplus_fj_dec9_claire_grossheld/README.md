# FJ Factor+ Dec 9 — Claire Gross-held Net CLV+fee (RIGHT decision metric)

**Owner:** Vimal Garg  
**Market / cut:** FJ · Strict 28d+ · readout 2026-12-09  
**Decision metric:** 52W Net CLV + F+ fee, ITT per exposed

## What is “right”

Erhan’s notebook Future Plus used Morpheus `box_count_at_prediction` (`b_at`), so boxes already delivered after prediction were still counted in **Future**. That overstated Plus total (~$30 vs ~$23 on $20 Cap) and understated Net CLV+fee Δ (~+$2.9 vs ~+$10).

**Correct identity (Claire Slack / Gross-held bridge):**

```text
Net CLV+fee =
  Gross PC2 (held from readout)
  − BAU 52W (Morpheus predicted discount path)
  − Plus realized to-date (ship + surcharge)
  − Plus Future on remaining boxes only
  + F+ fee
```

**Plus Future (Claire):**

```text
boxes_to_date = AOR before Plus (0.53) + post Plus boxes
remaining     = Morpheus adopter AOR − boxes_to_date
Future/exposed = (disc/box) × remaining × survival(0.85) × adoption
```

Do **not** use Erhan’s Net row after only patching Future inside his SQL identity — that path cancels (bat ↔ full ↔ Future) and still lands ~+$3–4.

## Outputs (Dec 9 Strict 28d+)

| Arm | Net CLV+fee | Δ vs No F+ | Approx 90% CI |
|---|---:|---:|---|
| No F+ | $220.27 | — | — |
| $5 Cap | $226.74 | **+$6.47** | [−0.69, +14.03] |
| $20 Cap | $230.27 | **+$10.00** | [**+$2.65**, **+$17.29**] |

CI approximation: Welch SE from Erhan `net_clv_52w_incl_fee`, point estimate shifted by Plus correction (`Plus_erhan − Plus_claire`).

## How to run

```bash
# Aggregate bridge + approx CI (no warehouse required; uses Dec 9 published inputs)
python claire_grossheld_decision.py

# Optional: customer-level SQL against Databricks (see sql/)
# databricks api post /api/2.0/sql/statements --profile <profile> --json @payload.json
```

## Files

| Path | Purpose |
|---|---|
| `claire_grossheld_decision.py` | RIGHT number + approx Welch CI |
| `sql/cte_erhan_as_is.sql` | Erhan 52W CTE (reference / buggy Future) |
| `sql/claire_grossheld_net.sql` | Customer-level RIGHT Net identity |
| `NOTES.md` | Bug explanation, why ~+$3 ≠ ~+$10 |

## Source links

- Claire method (Slack GDM): https://hellofresh.slack.com/archives/C0CQMLA8JBY/p1796762493944829
- Claire Gross-held sheet: https://docs.google.com/spreadsheets/d/1RhWyvAxC0a7J4Ih_TQzeirtoolCtKSOGZH5C7iR-FWY
- RIGHT + CI sheet: https://docs.google.com/spreadsheets/d/1fk1MRSHA34moNSAHpdnFNcU0c6tvqBUKbv27k1JhozA
- Erhan notebook (upstream): `hellofresh/growth-analytics` · `domains/cvo/factor_plus/ad-hocs/fplus_fj_actuals_and_breakeven_readout.ipynb`
