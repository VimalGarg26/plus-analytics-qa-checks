#!/usr/bin/env python3
"""
FJ Factor+ Dec 9 — Claire Gross-held Net CLV+fee (RIGHT decision metric).

Identity
--------
Net CLV+fee = Gross PC2 (held)
            − BAU 52W
            − Plus realized to-date
            − Plus Future (Claire: remaining after boxes_to_date)
            + F+ fee

Plus Future (Claire, arm-level):
  boxes_to_date = before_plus_aor (0.53) + post_boxes
  remaining     = plus_adopter_aor_52w − boxes_to_date
  future/exp    = disc_per_box × remaining × survival × adoption

Approx 90% CI:
  Shift Erhan Welch CI on net_clv_52w_incl_fee by the Plus correction
  (Plus_erhan − Plus_claire), keeping Erhan's SE.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Dict, Optional, Tuple


# ---------------------------------------------------------------------------
# Dec 9 Strict 28d+ published inputs (Erhan FJ_Actuals + warehouse BAU)
# ---------------------------------------------------------------------------

BEFORE_PLUS_AOR = 0.53
SURVIVAL = 0.85  # Claire monthly survival on remaining boxes


@dataclass(frozen=True)
class ArmInputs:
    name: str
    gross_pc2: float
    bau_52w: float
    plus_realized: float
    disc_per_box: Optional[float]  # None for No F+ holdout leakage path
    adoption: float
    plus_adopter_aor: Optional[float]
    fee: float
    # Erhan published (for correction / CI shift)
    erhan_plus_total: float
    erhan_net_fee: float


ARMS: Dict[str, ArmInputs] = {
    "nof": ArmInputs(
        name="No F+",
        gross_pc2=326.5135,
        bau_52w=105.98,
        plus_realized=0.19,
        disc_per_box=None,
        adoption=0.001,
        plus_adopter_aor=None,
        fee=0.2345,
        erhan_plus_total=0.5003,
        erhan_net_fee=220.2678,
    ),
    "c5": ArmInputs(
        name="$5 Cap",
        gross_pc2=338.4926,
        bau_52w=108.35,
        plus_realized=4.77,
        disc_per_box=14.36085276,
        adoption=0.1163,
        plus_adopter_aor=9.753108348,
        fee=10.4077,
        erhan_plus_total=17.9982,
        erhan_net_fee=222.552,
    ),
    "c20": ArmInputs(
        name="$20 Cap",
        gross_pc2=352.877,
        bau_52w=112.08,
        plus_realized=8.19,
        disc_per_box=19.64783029,
        adoption=0.1386,
        plus_adopter_aor=10.04285714,
        fee=12.7233,
        erhan_plus_total=30.3463,
        erhan_net_fee=223.174,
    ),
}


# Erhan Welch results on net_clv_52w_incl_fee (Strict 28d+, warehouse regen)
# abs_diff is treatment − No F+; CI is 90% two-sided.
ERHAN_WELCH = {
    "c5": {"abs_diff": 2.48, "ci90_low": -4.87, "ci90_high": 9.84, "p_value": 0.58},
    "c20": {"abs_diff": 2.87, "ci90_low": -4.45, "ci90_high": 10.19, "p_value": 0.52},
}


def claire_plus_future(arm: ArmInputs) -> float:
    """Plus Future / exposed using Claire remaining-box formula."""
    if arm.disc_per_box is None or arm.plus_adopter_aor is None:
        # Holdout leakage — keep Erhan-scale stub used on Claire sheet
        return 0.31
    post_boxes = arm.plus_realized / (arm.adoption * arm.disc_per_box)
    boxes_to_date = BEFORE_PLUS_AOR + post_boxes
    remaining = max(0.0, arm.plus_adopter_aor - boxes_to_date)
    return arm.disc_per_box * remaining * SURVIVAL * arm.adoption


def claire_plus_total(arm: ArmInputs) -> float:
    return arm.plus_realized + claire_plus_future(arm)


def net_clv_fee_claire(arm: ArmInputs) -> float:
    """RIGHT Net CLV + fee (Claire Gross-held)."""
    return (
        arm.gross_pc2
        - arm.bau_52w
        - arm.plus_realized
        - claire_plus_future(arm)
        + arm.fee
    )


def plus_correction(treatment_key: str, control_key: str = "nof") -> float:
    """(Plus_erhan − Plus_claire)_T − (Plus_erhan − Plus_claire)_C."""
    t, c = ARMS[treatment_key], ARMS[control_key]
    gap_t = t.erhan_plus_total - claire_plus_total(t)
    gap_c = c.erhan_plus_total - claire_plus_total(c)
    return gap_t - gap_c


def approx_ci_right(treatment_key: str) -> Tuple[float, float, float]:
    """
    Return (point_delta, ci_low, ci_high) for treatment vs No F+.

    Point = Claire Gross-held Δ (preferred) — equivalently Erhan Δ + Plus correction.
    CI = Erhan Welch CI shifted by Plus correction (same SE).
    """
    t, c = ARMS[treatment_key], ARMS["nof"]
    point = net_clv_fee_claire(t) - net_clv_fee_claire(c)
    corr = plus_correction(treatment_key)
    w = ERHAN_WELCH[treatment_key]
    return point, w["ci90_low"] + corr, w["ci90_high"] + corr


def fmt_ci(lo: float, hi: float) -> str:
    return f"[{lo:+.2f}, {hi:+.2f}]"


def main() -> None:
    print("=" * 72)
    print("FJ Factor+ Dec 9 Strict 28d+ — RIGHT Net CLV+fee (Claire Gross-held)")
    print("=" * 72)

    nets = {k: net_clv_fee_claire(a) for k, a in ARMS.items()}
    print("\nArm-level bridge")
    print(f"{'Arm':<10} {'Plus Fut':>10} {'Plus Tot':>10} {'Net+fee':>10}")
    for k, a in ARMS.items():
        fut = claire_plus_future(a)
        tot = claire_plus_total(a)
        print(f"{a.name:<10} {fut:10.2f} {tot:10.2f} {nets[k]:10.2f}")

    print("\nDecision deltas vs No F+")
    print(f"{'Contrast':<18} {'Δ Net+fee':>10} {'Approx 90% CI':>22}")
    for key in ("c5", "c20"):
        point, lo, hi = approx_ci_right(key)
        print(f"{ARMS[key].name + ' vs No F+':<18} {point:+10.2f} {fmt_ci(lo, hi):>22}")

    d20 = nets["c20"] - nets["nof"]
    d5 = nets["c5"] - nets["nof"]
    print("\nHeadline (use these)")
    print(f"  $20 Cap: {d20:+.2f}   CI {fmt_ci(*approx_ci_right('c20')[1:])}")
    print(f"  $5 Cap:  {d5:+.2f}   CI {fmt_ci(*approx_ci_right('c5')[1:])}")
    print()
    print("Do not use Erhan published Net+fee Δ (~+$2.9) for the call.")


if __name__ == "__main__":
    main()
