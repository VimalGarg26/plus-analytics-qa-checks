# Why Erhan ~+$2.9 ≠ Claire Gross-held ~+$10

## The bug

Erhan Future Plus:

```text
remaining = adj_aor_52w − b_at     -- b_at = Morpheus box_count_at_prediction
Future    = remaining × d_plus × α
```

Boxes already delivered after `b_at` (post-Plus) are still inside Future. Claire replaces `b_at` with **boxes_to_date = before + post**.

## Why “fix Future in Erhan Net SQL” still gives ~+$3–4

Erhan Net:

```text
Net ≈ Gross − (BAU_path + Future)
```

BAU_path already embeds bat-truncated Plus via `d_at`. A SQL “fix” that (a) shrinks Future and (b) subtracts full realized Plus **cancels** on the same post-box dollars → Net barely moves.

## Why Gross-held gives ~+$10

Hold Gross PC2 and BAU52W fixed; replace Plus total only:

```text
Erhan Plus total ($20) ≈ $30.35
Claire Plus total      ≈ $23.25
ΔPlus                  ≈ $7.10
Erhan Net+fee Δ        ≈ +$2.90
RIGHT Δ                ≈ +$2.90 + $7.10 ≈ +$10
```

## What to ship to stakeholders

Use `claire_grossheld_decision.py` output:

- **$20 Cap: +$10.00** (approx 90% CI [+$2.65, +$17.29])
- **$5 Cap: +$6.47** (approx 90% CI [−0.69, +$14.03])
