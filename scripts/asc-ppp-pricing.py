#!/usr/bin/env python3
"""App Store Connect PPP (Purchasing Power Parity) pricing planner & updater for Savvy.

Safety invariants:
- 100% offline by default (--plan, --simulate, --export-csv, --dry-run require zero
  network calls and zero App Store Connect credentials).
- Live App Store Connect API v1 mutations (GET subscriptionPricePoints, POST
  subscriptionPrices) are strictly blocked unless BOTH --apply AND --confirm are
  explicitly passed.
- Credentials are read exclusively from environment variables:
  ASC_ISSUER_ID, ASC_KEY_ID, ASC_PRIVATE_KEY_PATH (never hardcoded or logged).
"""

from __future__ import annotations

import argparse
import base64
import csv
import datetime as dt
import json
import math
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import asdict, dataclass
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path
from typing import Any, Mapping, Sequence

ASC_API_BASE_URL = "https://api.appstoreconnect.apple.com"
DEFAULT_CONFIG_PATH = Path(__file__).resolve().parent / "ppp-tiers.json"
ISO3_RE = re.compile(r"^[A-Z]{3}$")
ISO_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


@dataclass(frozen=True)
class PricePoint:
    id: str
    territory: str
    customer_price: Decimal
    proceeds: Decimal | None = None
    proceeds_year2: Decimal | None = None


@dataclass(frozen=True)
class ProductPricingQuote:
    product_key: str
    product_id: str
    currency: str
    raw_target_local: Decimal
    rounded_target_local: Decimal
    final_local: Decimal
    usd_equivalent: Decimal
    usd_ratio: Decimal
    effective_floor_usd: Decimal
    effective_floor_local: Decimal
    floor_clamped: bool
    floor_reason: str | None
    ceiling_clamped: bool
    override_applied: bool


@dataclass(frozen=True)
class TerritoryPricingPlan:
    territory: str
    alpha2: str
    name: str
    tier_id: str
    tier_label: str
    tier_multiplier: Decimal
    currency: str
    currency_symbol: str
    decimals: int
    fx_per_usd: Decimal
    key_market: bool
    high_fx_volatility: bool
    annual: ProductPricingQuote
    monthly: ProductPricingQuote
    annual_savings_pct: int | None
    savings_guard_warning: str | None
    note: str


def _to_decimal(value: Any) -> Decimal:
    return Decimal(str(value))


def _quantize(value: Decimal, decimals: int) -> Decimal:
    if decimals <= 0:
        return value.quantize(Decimal("1"), rounding=ROUND_HALF_UP)
    fmt = Decimal("1." + ("0" * decimals))
    return value.quantize(fmt, rounding=ROUND_HALF_UP)


def load_config(config_path: Path = DEFAULT_CONFIG_PATH) -> dict[str, Any]:
    with config_path.open("r", encoding="utf-8") as fh:
        data = json.load(fh)
    required_keys = {"app", "products", "guardrails", "tiers", "rounding_rules", "currencies", "territories"}
    missing = required_keys - set(data.keys())
    if missing:
        raise ValueError(f"Invalid PPP config ({config_path}): missing keys {sorted(missing)}")
    return data


def apply_psychological_rounding(
    raw_amount: Decimal,
    rule: Mapping[str, Any],
    minimum_amount: Decimal | None = None,
) -> Decimal:
    """Apply currency-specific App Store psychological price rounding.

    When `minimum_amount` is provided, guarantees the returned rounded price is
    `>= minimum_amount` so arbitrage/FX floor guards are never rounded downward
    below the floor.
    """
    if raw_amount <= 0:
        raise ValueError(f"Price amount must be positive, got {raw_amount}")

    strategy = rule["strategy"]
    decimals = int(rule.get("decimals", 2))
    floor_val = minimum_amount if minimum_amount is not None else Decimal("0")

    if strategy == "decimal_suffix":
        suffix = _to_decimal(rule["suffix"])
        # Find integer part N such that N + suffix is closest to raw_amount.
        approx_n = int((raw_amount - suffix).to_integral_value(rounding=ROUND_HALF_UP))
        candidate = Decimal(max(0, approx_n)) + suffix
        if candidate < floor_val:
            min_n = math.ceil(float(floor_val - suffix))
            candidate = Decimal(max(0, min_n)) + suffix
        return _quantize(candidate, decimals)

    if strategy == "integer_ending":
        large_threshold = _to_decimal(rule["large_threshold"]) if "large_threshold" in rule else None
        if large_threshold is not None and max(raw_amount, floor_val) >= large_threshold:
            ending = int(rule["large_ending"])
            step = int(rule["large_step"])
        else:
            ending = int(rule["ending"])
            step = int(rule["step"])

        base_idx = int(((raw_amount - Decimal(ending)) / Decimal(step)).to_integral_value(rounding=ROUND_HALF_UP))
        candidate = Decimal(max(0, base_idx) * step + ending)
        if candidate <= 0:
            candidate = Decimal(ending if ending > 0 else step)
        if candidate < floor_val:
            min_idx = math.ceil((float(floor_val) - ending) / step)
            candidate = Decimal(max(0, min_idx) * step + ending)
        return _quantize(candidate, 0)

    if strategy == "integer_step":
        step = int(rule["step"])
        units = max(1, int((raw_amount / Decimal(step)).to_integral_value(rounding=ROUND_HALF_UP)))
        candidate = Decimal(units * step)
        if candidate < floor_val:
            min_units = max(1, math.ceil(float(floor_val) / step))
            candidate = Decimal(min_units * step)
        return _quantize(candidate, 0)

    if strategy == "integer_thousand_charm":
        small_threshold = _to_decimal(rule.get("small_threshold", 10000))
        if max(raw_amount, floor_val) < small_threshold:
            small_ending = int(rule.get("small_ending", 900))
            step = 1000
            idx = int(((raw_amount - Decimal(small_ending)) / Decimal(step)).to_integral_value(rounding=ROUND_HALF_UP))
            candidate = Decimal(max(0, idx) * step + small_ending)
            if candidate < floor_val:
                min_idx = math.ceil((float(floor_val) - small_ending) / step)
                candidate = Decimal(max(0, min_idx) * step + small_ending)
            return _quantize(candidate, 0)

        large_step = int(rule.get("large_step", 1000))
        # Prefer 9,000 / 5,000 / 0,000 charm endings on large-unit currencies (KRW/IDR/VND).
        # Build candidates around the nearest 10,000 block.
        block_size = large_step * 10
        base_block = int(raw_amount // Decimal(block_size)) * block_size
        offsets = (0, 5 * large_step, 9 * large_step)
        candidates: list[Decimal] = []
        for delta_block in (-block_size, 0, block_size, 2 * block_size):
            b = base_block + delta_block
            if b < 0:
                continue
            for off in offsets:
                val = Decimal(b + off)
                if val > 0:
                    candidates.append(val)
        # Filter for floor compliance first.
        compliant = [c for c in candidates if c >= floor_val]
        if not compliant:
            min_units = max(1, math.ceil(float(floor_val) / large_step))
            return _quantize(Decimal(min_units * large_step), 0)
        best = min(compliant, key=lambda c: (abs(c - raw_amount), -c))
        return _quantize(best, 0)

    raise ValueError(f"Unsupported rounding strategy: {strategy}")


def compute_annual_savings_pct(annual_price: Decimal, monthly_price: Decimal) -> int | None:
    """Mirror SavvyPaywallModels.savingsPercent(annualPrice:monthlyPrice:)."""
    if annual_price <= 0 or monthly_price <= 0:
        return None
    annualized_monthly = monthly_price * Decimal(12)
    if annualized_monthly <= annual_price:
        return None
    raw_pct = ((annualized_monthly - annual_price) / annualized_monthly) * Decimal(100)
    pct = int(raw_pct.to_integral_value(rounding=ROUND_HALF_UP))
    return pct if 0 < pct < 100 else None


def resolve_territory_meta(config: Mapping[str, Any], territory_code: str) -> dict[str, Any]:
    """Resolve an ISO-3166 alpha-3 territory from config or fall back to default_tier."""
    code = territory_code.strip().upper()
    if not ISO3_RE.match(code):
        raise ValueError(f"Invalid ISO-3166 alpha-3 territory code: {territory_code!r}")
    territories = config["territories"]
    if code in territories:
        meta = dict(territories[code])
        meta["territory"] = code
        return meta
    return {
        "territory": code,
        "alpha2": code[:2],
        "name": f"Territory {code} (default PPP tier)",
        "currency": config["app"].get("base_currency", "USD"),
        "tier": config["default_tier"],
        "key_market": False,
    }


def _compute_product_quote(
    config: Mapping[str, Any],
    territory_code: str,
    tier_multiplier: Decimal,
    currency_code: str,
    currency_meta: Mapping[str, Any],
    product_key: str,
    override_local: Decimal | None,
    is_high_fx_volatility: bool,
) -> ProductPricingQuote:
    product = config["products"][product_key]
    guardrails = config["guardrails"]
    base_usd = _to_decimal(product["base_usd"])
    fx_per_usd = _to_decimal(currency_meta["fx_per_usd"])
    decimals = int(currency_meta["decimals"])
    rounding_rule = config["rounding_rules"][currency_meta["rounding"]]

    min_ratio = _to_decimal(guardrails["min_usd_ratio"])
    max_ratio = _to_decimal(guardrails["max_usd_ratio"])
    abs_floor_key = "min_annual_usd" if product_key == "annual" else "min_monthly_usd"
    abs_floor_usd = _to_decimal(guardrails[abs_floor_key])

    effective_floor_usd = max(base_usd * min_ratio, abs_floor_usd)
    floor_tags = [f"arbitrage/COGS floor (${effective_floor_usd:.2f})"]
    if is_high_fx_volatility:
        fx_buf = _to_decimal(guardrails["fx_volatility_buffer_multiplier"])
        effective_floor_usd = (effective_floor_usd * fx_buf).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        floor_tags.append(f"high-FX buffer ({fx_buf}x)")

    effective_floor_local = (effective_floor_usd * fx_per_usd).quantize(
        Decimal("1" if decimals == 0 else "0.01"),
        rounding=ROUND_HALF_UP,
    )
    ceiling_local = (base_usd * max_ratio * fx_per_usd).quantize(
        Decimal("1" if decimals == 0 else "0.01"),
        rounding=ROUND_HALF_UP,
    )

    override_applied = override_local is not None
    if override_applied:
        raw_target_local = _quantize(override_local, decimals)
        rounded_target_local = raw_target_local
    else:
        raw_target_local = (base_usd * tier_multiplier * fx_per_usd).quantize(
            Decimal("0.01"), rounding=ROUND_HALF_UP
        )
        rounded_target_local = apply_psychological_rounding(raw_target_local, rounding_rule)

    final_local = rounded_target_local
    floor_clamped = False
    floor_reason: str | None = None
    ceiling_clamped = False

    if final_local < effective_floor_local:
        final_local = apply_psychological_rounding(
            effective_floor_local,
            rounding_rule,
            minimum_amount=effective_floor_local,
        )
        floor_clamped = True
        floor_reason = " + ".join(floor_tags)
    elif not override_applied and final_local > ceiling_local:
        # Never accidentally exceed max_usd_ratio on computed prices.
        final_local = apply_psychological_rounding(ceiling_local, rounding_rule)
        if final_local > ceiling_local:
            final_local = _quantize(ceiling_local, decimals)
        ceiling_clamped = True

    usd_equivalent = (final_local / fx_per_usd).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    usd_ratio = (usd_equivalent / base_usd).quantize(Decimal("0.001"), rounding=ROUND_HALF_UP)

    return ProductPricingQuote(
        product_key=product_key,
        product_id=product["product_id"],
        currency=currency_code,
        raw_target_local=raw_target_local,
        rounded_target_local=rounded_target_local,
        final_local=final_local,
        usd_equivalent=usd_equivalent,
        usd_ratio=usd_ratio,
        effective_floor_usd=effective_floor_usd,
        effective_floor_local=effective_floor_local,
        floor_clamped=floor_clamped,
        floor_reason=floor_reason,
        ceiling_clamped=ceiling_clamped,
        override_applied=override_applied,
    )


def compute_territory_plan(config: Mapping[str, Any], territory_code: str) -> TerritoryPricingPlan:
    """Compute annual & monthly PPP prices with psychological rounding and floor guards."""
    meta = resolve_territory_meta(config, territory_code)
    code = meta["territory"]
    tier_id = meta["tier"]
    tier = config["tiers"][tier_id]
    tier_multiplier = _to_decimal(tier["multiplier"])

    currency_code = meta["currency"]
    currency_meta = config["currencies"][currency_code]
    fx_per_usd = _to_decimal(currency_meta["fx_per_usd"])
    decimals = int(currency_meta["decimals"])
    symbol = currency_meta["symbol"]

    high_fx_set = set(config["guardrails"].get("high_fx_volatility_territories", []))
    is_high_fx = code in high_fx_set

    overrides = config.get("key_market_overrides", {})
    override = overrides.get(code)
    annual_override = _to_decimal(override["annual_local"]) if override and "annual_local" in override else None
    monthly_override = _to_decimal(override["monthly_local"]) if override and "monthly_local" in override else None

    annual_quote = _compute_product_quote(
        config=config,
        territory_code=code,
        tier_multiplier=tier_multiplier,
        currency_code=currency_code,
        currency_meta=currency_meta,
        product_key="annual",
        override_local=annual_override,
        is_high_fx_volatility=is_high_fx,
    )
    monthly_quote = _compute_product_quote(
        config=config,
        territory_code=code,
        tier_multiplier=tier_multiplier,
        currency_code=currency_code,
        currency_meta=currency_meta,
        product_key="monthly",
        override_local=monthly_override,
        is_high_fx_volatility=is_high_fx,
    )

    savings_pct = compute_annual_savings_pct(annual_quote.final_local, monthly_quote.final_local)
    min_sav = int(config["guardrails"]["min_annual_savings_pct"])
    max_sav = int(config["guardrails"]["max_annual_savings_pct"])
    savings_warning: str | None = None
    if savings_pct is None:
        savings_warning = "Annual price is not cheaper than 12x monthly"
    elif savings_pct < min_sav or savings_pct > max_sav:
        savings_warning = f"Annual savings {savings_pct}% outside target band [{min_sav}%, {max_sav}%]"

    note = override["note"] if override and "note" in override else tier["description"]

    return TerritoryPricingPlan(
        territory=code,
        alpha2=meta["alpha2"],
        name=meta["name"],
        tier_id=tier_id,
        tier_label=tier["label"],
        tier_multiplier=tier_multiplier,
        currency=currency_code,
        currency_symbol=symbol,
        decimals=decimals,
        fx_per_usd=fx_per_usd,
        key_market=bool(meta.get("key_market", False)),
        high_fx_volatility=is_high_fx,
        annual=annual_quote,
        monthly=monthly_quote,
        annual_savings_pct=savings_pct,
        savings_guard_warning=savings_warning,
        note=note,
    )


def build_plans(
    config: Mapping[str, Any],
    markets: str = "key",
    territories: Sequence[str] | None = None,
) -> list[TerritoryPricingPlan]:
    """Compute pricing plans for selected territories."""
    if territories:
        codes = [t.strip().upper() for t in territories if t.strip()]
    elif markets == "all":
        codes = sorted(config["territories"].keys())
    elif markets == "key":
        # Preserve priority order: US first, then launch markets, then global key markets.
        priority = [
            "USA", "TWN", "JPN", "KOR", "HKG", "SGP",
            "GBR", "DEU", "FRA", "NLD", "ESP", "ITA",
            "CAN", "AUS",
            "MEX", "BRA", "MYS", "THA",
            "IND", "IDN", "VNM", "PHL", "TUR",
        ]
        key_codes = [c for c, m in config["territories"].items() if m.get("key_market")]
        ordered = [c for c in priority if c in key_codes]
        remainder = sorted(set(key_codes) - set(ordered))
        codes = ordered + remainder
    else:
        raise ValueError(f"Unsupported markets selector: {markets!r}")

    return [compute_territory_plan(config, code) for code in codes]


def select_nearest_price_point(
    price_points: Sequence[PricePoint],
    target_local: Decimal,
    min_allowed_local: Decimal,
) -> PricePoint:
    """Select the nearest Apple subscriptionPricePoint without violating the floor guard.

    Never returns a price point below `min_allowed_local`. Ties break upward to
    preserve margin and prevent arbitrage.
    """
    if not price_points:
        raise ValueError("Cannot match price point: empty price_points list")

    compliant = [pp for pp in price_points if pp.customer_price >= min_allowed_local]
    if not compliant:
        highest = max(price_points, key=lambda pp: pp.customer_price)
        raise ValueError(
            f"All {len(price_points)} Apple price points for territory {highest.territory} "
            f"(max {highest.customer_price}) fall below arbitrage floor {min_allowed_local}"
        )

    return min(
        compliant,
        key=lambda pp: (abs(pp.customer_price - target_local), pp.customer_price < target_local, pp.customer_price),
    )


def format_local_price(amount: Decimal, symbol: str, decimals: int) -> str:
    if decimals <= 0:
        return f"{symbol}{int(amount):,}"
    return f"{symbol}{amount:,.{decimals}f}"


def run_revenue_simulation(
    config: Mapping[str, Any],
    commission_rate: float | None = None,
) -> dict[str, Any]:
    """Model US-equalized vs PPP-localized revenue, ARPU, and net proceeds after AI COGS."""
    assumptions = config["revenue_assumptions"]
    comm = Decimal(str(commission_rate if commission_rate is not None else assumptions["default_commission_rate"]))
    if not (Decimal("0") <= comm < Decimal("1")):
        raise ValueError(f"commission_rate must be in [0, 1), got {comm}")

    net_factor = Decimal("1") - comm
    annual_mix = _to_decimal(assumptions["annual_plan_mix_share"])
    monthly_mix = Decimal("1") - annual_mix
    total_impressions = _to_decimal(assumptions["baseline_monthly_paywall_impressions_total"])
    base_conv = _to_decimal(assumptions["baseline_us_conversion_rate"])
    ai_cogs_mo = _to_decimal(config["guardrails"]["estimated_ai_cogs_per_active_pro_month_usd"])
    # Assume average annual subscriber stays 12 months; monthly subscriber averages 4.5 months LTV.
    monthly_avg_retention_months = Decimal("4.5")

    base_annual_usd = _to_decimal(config["products"]["annual"]["base_usd"])
    base_monthly_usd = _to_decimal(config["products"]["monthly"]["base_usd"])
    all_plans = build_plans(config, markets="all")

    plans_by_tier: dict[str, list[TerritoryPricingPlan]] = {}
    for p in all_plans:
        plans_by_tier.setdefault(p.tier_id, []).append(p)

    tier_rows: list[dict[str, Any]] = []
    eq_total_subs = Decimal("0")
    ppp_total_subs = Decimal("0")
    eq_total_gross = Decimal("0")
    ppp_total_gross = Decimal("0")
    eq_total_net = Decimal("0")
    ppp_total_net = Decimal("0")
    eq_total_contrib = Decimal("0")
    ppp_total_contrib = Decimal("0")

    for tier_id, tier_meta in config["tiers"].items():
        tier_plans = plans_by_tier.get(tier_id, [])
        # Use key markets in tier when available so averages reflect real traffic hubs.
        weighted_plans = [p for p in tier_plans if p.key_market] or tier_plans
        avg_annual_usd = (
            sum((p.annual.usd_equivalent for p in weighted_plans), Decimal("0")) / Decimal(len(weighted_plans))
            if weighted_plans
            else base_annual_usd * _to_decimal(tier_meta["multiplier"])
        )
        avg_monthly_usd = (
            sum((p.monthly.usd_equivalent for p in weighted_plans), Decimal("0")) / Decimal(len(weighted_plans))
            if weighted_plans
            else base_monthly_usd * _to_decimal(tier_meta["multiplier"])
        )

        # Normalize VAT-inclusive Tier 1 gross prices to US ex-VAT parity so
        # simulation uplift reflects genuine PPP elasticity, not local VAT.
        effective_annual_usd = min(avg_annual_usd, base_annual_usd)
        effective_monthly_usd = min(avg_monthly_usd, base_monthly_usd)

        impressions = total_impressions * _to_decimal(assumptions["tier_traffic_share"][tier_id])
        eq_conv = base_conv * _to_decimal(assumptions["equalized_us_price_conversion_multiplier"][tier_id])
        ppp_conv = base_conv * _to_decimal(assumptions["ppp_localized_conversion_multiplier"][tier_id])

        eq_subs = impressions * eq_conv
        ppp_subs = impressions * ppp_conv

        # 12-month cohort LTV per acquired subscriber (gross & net of Apple commission and AI COGS).
        eq_gross_per_sub = annual_mix * base_annual_usd + monthly_mix * (base_monthly_usd * monthly_avg_retention_months)
        ppp_gross_per_sub = annual_mix * effective_annual_usd + monthly_mix * (
            effective_monthly_usd * monthly_avg_retention_months
        )

        avg_active_months = annual_mix * Decimal("12") + monthly_mix * monthly_avg_retention_months
        ai_cogs_per_sub = avg_active_months * ai_cogs_mo

        eq_gross = eq_subs * eq_gross_per_sub
        ppp_gross = ppp_subs * ppp_gross_per_sub
        eq_net = eq_gross * net_factor
        ppp_net = ppp_gross * net_factor
        eq_contrib = eq_net - (eq_subs * ai_cogs_per_sub)
        ppp_contrib = ppp_net - (ppp_subs * ai_cogs_per_sub)

        eq_total_subs += eq_subs
        ppp_total_subs += ppp_subs
        eq_total_gross += eq_gross
        ppp_total_gross += ppp_gross
        eq_total_net += eq_net
        ppp_total_net += ppp_net
        eq_total_contrib += eq_contrib
        ppp_total_contrib += ppp_contrib

        tier_rows.append(
            {
                "tier_id": tier_id,
                "label": tier_meta["label"],
                "storefront_count": len(tier_plans),
                "avg_annual_usd": float(effective_annual_usd.quantize(Decimal("0.01"))),
                "avg_monthly_usd": float(effective_monthly_usd.quantize(Decimal("0.01"))),
                "monthly_impressions": int(impressions),
                "equalized_subs": float(eq_subs.quantize(Decimal("0.1"))),
                "ppp_subs": float(ppp_subs.quantize(Decimal("0.1"))),
                "equalized_net_revenue_usd": float(eq_net.quantize(Decimal("0.01"))),
                "ppp_net_revenue_usd": float(ppp_net.quantize(Decimal("0.01"))),
                "net_revenue_uplift_pct": float(
                    (((ppp_net - eq_net) / eq_net) * Decimal("100")).quantize(Decimal("0.1"))
                    if eq_net > 0
                    else Decimal("0")
                ),
            }
        )

    eq_arpu = (eq_total_gross / eq_total_subs) if eq_total_subs > 0 else Decimal("0")
    ppp_arpu = (ppp_total_gross / ppp_total_subs) if ppp_total_subs > 0 else Decimal("0")
    net_uplift_pct = (((ppp_total_net - eq_total_net) / eq_total_net) * Decimal("100")) if eq_total_net > 0 else Decimal("0")
    contrib_uplift_pct = (
        (((ppp_total_contrib - eq_total_contrib) / eq_total_contrib) * Decimal("100"))
        if eq_total_contrib > 0
        else Decimal("0")
    )

    return {
        "commission_rate": float(comm),
        "annual_plan_mix_share": float(annual_mix),
        "monthly_impressions_total": int(total_impressions),
        "ai_cogs_per_active_pro_month_usd": float(ai_cogs_mo),
        "tiers": tier_rows,
        "summary": {
            "equalized_monthly_new_subs": float(eq_total_subs.quantize(Decimal("0.1"))),
            "ppp_monthly_new_subs": float(ppp_total_subs.quantize(Decimal("0.1"))),
            "subs_uplift_pct": float(
                (((ppp_total_subs - eq_total_subs) / eq_total_subs) * Decimal("100")).quantize(Decimal("0.1"))
                if eq_total_subs > 0
                else Decimal("0")
            ),
            "equalized_blended_ltv_arpu_usd": float(eq_arpu.quantize(Decimal("0.01"))),
            "ppp_blended_ltv_arpu_usd": float(ppp_arpu.quantize(Decimal("0.01"))),
            "equalized_monthly_cohort_gross_usd": float(eq_total_gross.quantize(Decimal("0.01"))),
            "ppp_monthly_cohort_gross_usd": float(ppp_total_gross.quantize(Decimal("0.01"))),
            "equalized_monthly_cohort_net_usd": float(eq_total_net.quantize(Decimal("0.01"))),
            "ppp_monthly_cohort_net_usd": float(ppp_total_net.quantize(Decimal("0.01"))),
            "net_revenue_uplift_pct": float(net_uplift_pct.quantize(Decimal("0.1"))),
            "equalized_post_ai_cogs_margin_usd": float(eq_total_contrib.quantize(Decimal("0.01"))),
            "ppp_post_ai_cogs_margin_usd": float(ppp_total_contrib.quantize(Decimal("0.01"))),
            "post_ai_cogs_margin_uplift_pct": float(contrib_uplift_pct.quantize(Decimal("0.1"))),
        },
    }


# ---------------------------------------------------------------------------
# App Store Connect API v1 JWT + Request Builders
# ---------------------------------------------------------------------------

def _b64url_encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _der_ecdsa_sig_to_raw(der_sig: bytes, coord_len: int = 32) -> bytes:
    """Convert ASN.1 DER ECDSA signature (r, s) into IEEE P1363 raw bytes (r || s) for ES256."""
    if len(der_sig) < 8 or der_sig[0] != 0x30:
        raise ValueError("Invalid DER ECDSA signature header")
    idx = 2
    if der_sig[1] & 0x80:
        len_bytes = der_sig[1] & 0x7F
        idx = 2 + len_bytes
    if der_sig[idx] != 0x02:
        raise ValueError("Expected ASN.1 INTEGER for r")
    r_len = der_sig[idx + 1]
    r_bytes = der_sig[idx + 2 : idx + 2 + r_len]
    idx = idx + 2 + r_len
    if der_sig[idx] != 0x02:
        raise ValueError("Expected ASN.1 INTEGER for s")
    s_len = der_sig[idx + 1]
    s_bytes = der_sig[idx + 2 : idx + 2 + s_len]

    r_int = int.from_bytes(r_bytes, "big")
    s_int = int.from_bytes(s_bytes, "big")
    return r_int.to_bytes(coord_len, "big") + s_int.to_bytes(coord_len, "big")


def generate_asc_jwt(
    issuer_id: str,
    key_id: str,
    private_key_path: Path,
    now_epoch: int | None = None,
    ttl_seconds: int = 1140,
) -> str:
    """Generate an App Store Connect API v1 ES256 JWT (exp <= 20 min per Apple spec)."""
    if not issuer_id or not key_id:
        raise ValueError("ASC_ISSUER_ID and ASC_KEY_ID must be non-empty")
    if not private_key_path.is_file():
        raise FileNotFoundError(f"ASC private key file not found: {private_key_path}")
    if ttl_seconds <= 0 or ttl_seconds > 1200:
        raise ValueError("Apple ASC JWT lifetime must be between 1 and 1200 seconds")

    iat = int(time.time()) if now_epoch is None else int(now_epoch)
    exp = iat + ttl_seconds
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    payload = {
        "iss": issuer_id,
        "iat": iat,
        "exp": exp,
        "aud": "appstoreconnect-v1",
    }

    header_b64 = _b64url_encode(json.dumps(header, separators=(",", ":"), sort_keys=True).encode("utf-8"))
    payload_b64 = _b64url_encode(json.dumps(payload, separators=(",", ":"), sort_keys=True).encode("utf-8"))
    signing_input = f"{header_b64}.{payload_b64}".encode("ascii")

    # Prefer cryptography library if installed; fall back cleanly to openssl CLI.
    try:
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import ec

        private_key = serialization.load_pem_private_key(private_key_path.read_bytes(), password=None)
        der_sig = private_key.sign(signing_input, ec.ECDSA(hashes.SHA256()))
        raw_sig = _der_ecdsa_sig_to_raw(der_sig, coord_len=32)
    except ImportError:
        proc = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", str(private_key_path)],
            input=signing_input,
            capture_output=True,
            check=True,
        )
        raw_sig = _der_ecdsa_sig_to_raw(proc.stdout, coord_len=32)

    return f"{header_b64}.{payload_b64}.{_b64url_encode(raw_sig)}"


def build_list_price_points_request(
    subscription_id: str,
    territory: str,
    limit: int = 200,
) -> dict[str, Any]:
    """Build exact ASC v1 GET /v1/subscriptions/{id}/pricePoints request descriptor."""
    query = urllib.parse.urlencode(
        {
            "filter[territory]": territory,
            "include": "territory",
            "limit": str(limit),
        }
    )
    return {
        "method": "GET",
        "path": f"/v1/subscriptions/{subscription_id}/pricePoints",
        "url": f"{ASC_API_BASE_URL}/v1/subscriptions/{subscription_id}/pricePoints?{query}",
    }


def build_create_subscription_price_payload(
    subscription_id: str,
    price_point_id: str,
    start_date: str | None = None,
    preserve_current_price: bool = True,
) -> dict[str, Any]:
    """Build exact ASC v1 POST /v1/subscriptionPrices JSON:API request body."""
    if start_date is not None and not ISO_DATE_RE.match(start_date):
        raise ValueError(f"start_date must be YYYY-MM-DD or None, got {start_date!r}")
    return {
        "data": {
            "type": "subscriptionPrices",
            "attributes": {
                "startDate": start_date,
                "preserveCurrentPrice": bool(preserve_current_price),
            },
            "relationships": {
                "subscription": {
                    "data": {
                        "type": "subscriptions",
                        "id": subscription_id,
                    }
                },
                "subscriptionPricePoint": {
                    "data": {
                        "type": "subscriptionPricePoints",
                        "id": price_point_id,
                    }
                },
            },
        }
    }


def build_dry_run_manifest(
    config: Mapping[str, Any],
    plans: Sequence[TerritoryPricingPlan],
    product_filter: str = "all",
    subscription_ids: Mapping[str, str] | None = None,
    start_date: str | None = None,
    preserve_current_price: bool = True,
) -> dict[str, Any]:
    """Build a complete offline ASC v1 API dry-run manifest without network or secrets."""
    sub_ids = dict(subscription_ids or {})
    product_keys = ["annual", "monthly"] if product_filter == "all" else [product_filter]
    operations: list[dict[str, Any]] = []

    for plan in plans:
        for pk in product_keys:
            quote = plan.annual if pk == "annual" else plan.monthly
            product_id = quote.product_id
            sub_id = sub_ids.get(pk) or f"<ASC_SUBSCRIPTION_ID:{product_id}>"
            synthetic_pp_id = f"dryrun:{product_id}:{plan.territory}:{quote.final_local}"
            get_req = build_list_price_points_request(sub_id, plan.territory)
            post_body = build_create_subscription_price_payload(
                subscription_id=sub_id,
                price_point_id=synthetic_pp_id,
                start_date=start_date,
                preserve_current_price=preserve_current_price,
            )
            operations.append(
                {
                    "territory": plan.territory,
                    "country": plan.name,
                    "tier": plan.tier_id,
                    "product_key": pk,
                    "product_id": product_id,
                    "currency": plan.currency,
                    "target_customer_price": str(quote.final_local),
                    "usd_equivalent": str(quote.usd_equivalent),
                    "usd_ratio": str(quote.usd_ratio),
                    "effective_floor_local": str(quote.effective_floor_local),
                    "floor_clamped": quote.floor_clamped,
                    "lookup_price_points_request": get_req,
                    "create_subscription_price_request": {
                        "method": "POST",
                        "path": "/v1/subscriptionPrices",
                        "url": f"{ASC_API_BASE_URL}/v1/subscriptionPrices",
                        "body": post_body,
                    },
                }
            )

    return {
        "mode": "dry_run",
        "generated_at_utc": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "app": config["app"],
        "product_filter": product_filter,
        "preserve_current_price": bool(preserve_current_price),
        "start_date": start_date,
        "operation_count": len(operations),
        "operations": operations,
    }


class AppStoreConnectClient:
    """Minimal stdlib HTTP client for live App Store Connect API v1 operations."""

    def __init__(self, issuer_id: str, key_id: str, private_key_path: Path, timeout_seconds: int = 30):
        self.issuer_id = issuer_id
        self.key_id = key_id
        self.private_key_path = private_key_path
        self.timeout_seconds = timeout_seconds

    def _headers(self) -> dict[str, str]:
        token = generate_asc_jwt(self.issuer_id, self.key_id, self.private_key_path)
        return {
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        }

    def request_json(self, method: str, url: str, body: Mapping[str, Any] | None = None) -> dict[str, Any]:
        payload_bytes = json.dumps(body).encode("utf-8") if body is not None else None
        req = urllib.request.Request(url=url, data=payload_bytes, headers=self._headers(), method=method)
        try:
            with urllib.request.urlopen(req, timeout=self.timeout_seconds) as resp:
                raw = resp.read().decode("utf-8")
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as exc:
            err_body = exc.read().decode("utf-8", errors="replace")
            raise RuntimeError(f"ASC API {method} {url} failed ({exc.code}): {err_body}") from exc

    def resolve_app_id(self, bundle_id: str) -> str:
        qs = urllib.parse.urlencode({"filter[bundleId]": bundle_id})
        data = self.request_json("GET", f"{ASC_API_BASE_URL}/v1/apps?{qs}")
        apps = data.get("data", [])
        if not apps:
            raise RuntimeError(f"No App Store Connect app found for bundleId={bundle_id}")
        return apps[0]["id"]

    def resolve_subscription_ids(self, app_id: str, product_ids: Sequence[str]) -> dict[str, str]:
        url = f"{ASC_API_BASE_URL}/v1/apps/{app_id}/subscriptionGroups?include=subscriptions&limit=50"
        found: dict[str, str] = {}
        while url:
            data = self.request_json("GET", url)
            for item in data.get("included", []):
                if item.get("type") == "subscriptions":
                    pid = item.get("attributes", {}).get("productId")
                    if pid in product_ids:
                        found[pid] = item["id"]
            url = data.get("links", {}).get("next")
        return found

    def list_price_points(self, subscription_id: str, territory: str) -> list[PricePoint]:
        req_desc = build_list_price_points_request(subscription_id, territory, limit=200)
        url: str | None = req_desc["url"]
        points: list[PricePoint] = []
        while url:
            data = self.request_json("GET", url)
            for item in data.get("data", []):
                attrs = item.get("attributes", {})
                rel_territory = (
                    item.get("relationships", {}).get("territory", {}).get("data", {}).get("id") or territory
                )
                points.append(
                    PricePoint(
                        id=item["id"],
                        territory=rel_territory,
                        customer_price=_to_decimal(attrs["customerPrice"]),
                        proceeds=_to_decimal(attrs["proceeds"]) if "proceeds" in attrs else None,
                        proceeds_year2=_to_decimal(attrs["proceedsYear2"]) if "proceedsYear2" in attrs else None,
                    )
                )
            url = data.get("links", {}).get("next")
        return points

    def create_subscription_price(
        self,
        subscription_id: str,
        price_point_id: str,
        start_date: str | None = None,
        preserve_current_price: bool = True,
    ) -> dict[str, Any]:
        payload = build_create_subscription_price_payload(
            subscription_id=subscription_id,
            price_point_id=price_point_id,
            start_date=start_date,
            preserve_current_price=preserve_current_price,
        )
        return self.request_json("POST", f"{ASC_API_BASE_URL}/v1/subscriptionPrices", body=payload)


# ---------------------------------------------------------------------------
# Rendering & Export Helpers
# ---------------------------------------------------------------------------

def render_plan_table(config: Mapping[str, Any], plans: Sequence[TerritoryPricingPlan]) -> str:
    app = config["app"]
    annual_meta = config["products"]["annual"]
    monthly_meta = config["products"]["monthly"]
    guards = config["guardrails"]

    lines: list[str] = []
    lines.append(f"Savvy PPP Pricing Plan — {app['name']} ({app['bundle_id']})")
    lines.append(
        f"Base Storefront: {app['base_territory']} | "
        f"{annual_meta['product_id']}=${annual_meta['base_usd']}/yr (7d free trial) | "
        f"{monthly_meta['product_id']}=${monthly_meta['base_usd']}/mo"
    )
    lines.append(
        f"Floor Guard: >= {int(Decimal(str(guards['min_usd_ratio'])) * 100)}% of US base "
        f"(min ${guards['min_annual_usd']}/yr, ${guards['min_monthly_usd']}/mo; "
        f"{guards['fx_volatility_buffer_multiplier']}x FX buffer on high-volatility markets)"
    )
    lines.append("")

    header = (
        f"{'ISO3':<5} {'Country':<22} {'Tier':<10} {'Curr':<4} "
        f"{'Annual':>12} {'(USD)':>8} {'Monthly':>10} {'(USD)':>7} "
        f"{'vs US':>6} {'Save':>5} {'Guard':<14}"
    )
    lines.append(header)
    lines.append("-" * len(header))

    tier_short = {
        "tier_1_anchor": "T1 Anchor",
        "tier_2_developed_asia_eu": "T2 DevAsia",
        "tier_3_growth_core": "T3 Growth",
        "tier_4_emerging_upper": "T4 UpperEM",
        "tier_5_emerging_value": "T5 ValueEM",
    }

    for p in plans:
        ann_str = format_local_price(p.annual.final_local, p.currency_symbol, p.decimals)
        mo_str = format_local_price(p.monthly.final_local, p.currency_symbol, p.decimals)
        ratio_pct = int((p.annual.usd_ratio * Decimal("100")).to_integral_value(rounding=ROUND_HALF_UP))
        ratio_str = f"{ratio_pct}%"
        save_str = f"{p.annual_savings_pct}%" if p.annual_savings_pct is not None else "n/a"
        flags: list[str] = []
        if p.annual.override_applied:
            flags.append("tuned")
        if p.annual.floor_clamped or p.monthly.floor_clamped:
            flags.append("FLOOR")
        if p.high_fx_volatility:
            flags.append("FX+")
        guard_str = ",".join(flags) if flags else "ok"
        country_disp = p.name[:21] + "…" if len(p.name) > 22 else p.name
        lines.append(
            f"{p.territory:<5} {country_disp:<22} {tier_short.get(p.tier_id, p.tier_id):<10} {p.currency:<4} "
            f"{ann_str:>12} ${p.annual.usd_equivalent:>6.2f} {mo_str:>10} ${p.monthly.usd_equivalent:>5.2f} "
            f"{ratio_str:>6} {save_str:>5} {guard_str:<14}"
        )

    lines.append("-" * len(header))
    lines.append(f"Storefronts shown: {len(plans)} (total mapped in config: {len(config['territories'])})")
    return "\n".join(lines)


def render_simulation_report(sim: Mapping[str, Any]) -> str:
    lines: list[str] = []
    lines.append("")
    lines.append(
        f"Revenue / ARPU Simulation (Model Assumptions — Apple Commission: {int(sim['commission_rate'] * 100)}%, "
        f"Annual Mix: {int(sim['annual_plan_mix_share'] * 100)}%, "
        f"AI COGS: ${sim['ai_cogs_per_active_pro_month_usd']:.2f}/active Pro mo)"
    )
    header = (
        f"{'Tier':<42} {'Avg Yr$':>8} {'Eq Subs':>9} {'PPP Subs':>9} "
        f"{'Eq Net$':>11} {'PPP Net$':>11} {'Uplift':>8}"
    )
    lines.append(header)
    lines.append("-" * len(header))
    for row in sim["tiers"]:
        lines.append(
            f"{row['label'][:42]:<42} ${row['avg_annual_usd']:>7.2f} "
            f"{row['equalized_subs']:>9.1f} {row['ppp_subs']:>9.1f} "
            f"${row['equalized_net_revenue_usd']:>10,.2f} ${row['ppp_net_revenue_usd']:>10,.2f} "
            f"{row['net_revenue_uplift_pct']:>+7.1f}%"
        )
    s = sim["summary"]
    lines.append("-" * len(header))
    lines.append(
        f"{'TOTAL / BLENDED':<42} {'':>8} "
        f"{s['equalized_monthly_new_subs']:>9.1f} {s['ppp_monthly_new_subs']:>9.1f} "
        f"${s['equalized_monthly_cohort_net_usd']:>10,.2f} ${s['ppp_monthly_cohort_net_usd']:>10,.2f} "
        f"{s['net_revenue_uplift_pct']:>+7.1f}%"
    )
    lines.append(
        f"Blended 12m Cohort ARPU: ${s['equalized_blended_ltv_arpu_usd']:.2f} (US-equalized) -> "
        f"${s['ppp_blended_ltv_arpu_usd']:.2f} (PPP) | "
        f"New Paid Subs Uplift: {s['subs_uplift_pct']:+.1f}% | "
        f"Post-AI-COGS Contribution Uplift: {s['post_ai_cogs_margin_uplift_pct']:+.1f}%"
    )
    return "\n".join(lines)


def export_plan_csv(plans: Sequence[TerritoryPricingPlan], output_path: Path) -> Path:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    fieldnames = [
        "territory",
        "alpha2",
        "country",
        "tier",
        "key_market",
        "currency",
        "fx_per_usd",
        "annual_product_id",
        "annual_local",
        "annual_usd",
        "annual_ratio_vs_us",
        "annual_floor_clamped",
        "monthly_product_id",
        "monthly_local",
        "monthly_usd",
        "monthly_ratio_vs_us",
        "monthly_floor_clamped",
        "annual_savings_pct",
        "high_fx_volatility",
        "override_applied",
        "note",
    ]
    with output_path.open("w", encoding="utf-8", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames)
        writer.writeheader()
        for p in plans:
            writer.writerow(
                {
                    "territory": p.territory,
                    "alpha2": p.alpha2,
                    "country": p.name,
                    "tier": p.tier_id,
                    "key_market": str(p.key_market).lower(),
                    "currency": p.currency,
                    "fx_per_usd": str(p.fx_per_usd),
                    "annual_product_id": p.annual.product_id,
                    "annual_local": str(p.annual.final_local),
                    "annual_usd": str(p.annual.usd_equivalent),
                    "annual_ratio_vs_us": str(p.annual.usd_ratio),
                    "annual_floor_clamped": str(p.annual.floor_clamped).lower(),
                    "monthly_product_id": p.monthly.product_id,
                    "monthly_local": str(p.monthly.final_local),
                    "monthly_usd": str(p.monthly.usd_equivalent),
                    "monthly_ratio_vs_us": str(p.monthly.usd_ratio),
                    "monthly_floor_clamped": str(p.monthly.floor_clamped).lower(),
                    "annual_savings_pct": "" if p.annual_savings_pct is None else str(p.annual_savings_pct),
                    "high_fx_volatility": str(p.high_fx_volatility).lower(),
                    "override_applied": str(p.annual.override_applied or p.monthly.override_applied).lower(),
                    "note": p.note,
                }
            )
    return output_path


def _read_asc_credentials_from_env() -> tuple[str, str, Path]:
    issuer_id = os.environ.get("ASC_ISSUER_ID", "").strip()
    key_id = os.environ.get("ASC_KEY_ID", "").strip()
    key_path_str = os.environ.get("ASC_PRIVATE_KEY_PATH", "").strip()
    missing = [
        name
        for name, val in [
            ("ASC_ISSUER_ID", issuer_id),
            ("ASC_KEY_ID", key_id),
            ("ASC_PRIVATE_KEY_PATH", key_path_str),
        ]
        if not val
    ]
    if missing:
        raise RuntimeError(
            f"Missing required environment variables for live ASC API calls: {', '.join(missing)}"
        )
    key_path = Path(key_path_str).expanduser()
    if not key_path.is_file():
        raise RuntimeError(f"ASC_PRIVATE_KEY_PATH does not point to an existing file: {key_path}")
    return issuer_id, key_id, key_path


def apply_live_pricing(
    config: Mapping[str, Any],
    plans: Sequence[TerritoryPricingPlan],
    product_filter: str,
    bundle_id: str,
    app_id: str | None,
    annual_sub_id: str | None,
    monthly_sub_id: str | None,
    start_date: str | None,
    preserve_current_price: bool,
) -> list[dict[str, Any]]:
    """Execute live ASC v1 GET subscriptionPricePoints + POST subscriptionPrices."""
    issuer_id, key_id, key_path = _read_asc_credentials_from_env()
    client = AppStoreConnectClient(issuer_id=issuer_id, key_id=key_id, private_key_path=key_path)

    resolved_app_id = app_id or client.resolve_app_id(bundle_id)
    product_keys = ["annual", "monthly"] if product_filter == "all" else [product_filter]
    needed_product_ids = [config["products"][pk]["product_id"] for pk in product_keys]

    sub_id_map: dict[str, str] = {}
    if annual_sub_id:
        sub_id_map[config["products"]["annual"]["product_id"]] = annual_sub_id
    if monthly_sub_id:
        sub_id_map[config["products"]["monthly"]["product_id"]] = monthly_sub_id

    missing_pids = [pid for pid in needed_product_ids if pid not in sub_id_map]
    if missing_pids:
        resolved = client.resolve_subscription_ids(resolved_app_id, missing_pids)
        sub_id_map.update(resolved)

    still_missing = [pid for pid in needed_product_ids if pid not in sub_id_map]
    if still_missing:
        raise RuntimeError(f"Could not find ASC subscriptions for product IDs: {', '.join(still_missing)}")

    results: list[dict[str, Any]] = []
    for plan in plans:
        for pk in product_keys:
            quote = plan.annual if pk == "annual" else plan.monthly
            sub_id = sub_id_map[quote.product_id]
            points = client.list_price_points(sub_id, plan.territory)
            matched = select_nearest_price_point(
                price_points=points,
                target_local=quote.final_local,
                min_allowed_local=quote.effective_floor_local,
            )
            resp = client.create_subscription_price(
                subscription_id=sub_id,
                price_point_id=matched.id,
                start_date=start_date,
                preserve_current_price=preserve_current_price,
            )
            results.append(
                {
                    "territory": plan.territory,
                    "product_id": quote.product_id,
                    "target_local": str(quote.final_local),
                    "matched_apple_price": str(matched.customer_price),
                    "price_point_id": matched.id,
                    "created_subscription_price_id": resp.get("data", {}).get("id"),
                }
            )
    return results


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Savvy App Store Connect PPP Pricing Planner & Updater. "
            "Runs 100% offline / dry-run by default; live ASC mutations require BOTH --apply and --confirm."
        )
    )
    parser.add_argument(
        "--config",
        type=Path,
        default=DEFAULT_CONFIG_PATH,
        help="Path to ppp-tiers.json (default: %(default)s)",
    )
    parser.add_argument(
        "--plan",
        action="store_true",
        help="Print per-territory PPP pricing table and revenue/ARPU assumptions (100%% offline).",
    )
    parser.add_argument(
        "--simulate",
        action="store_true",
        help="Run offline US-equalized vs PPP revenue/ARPU elasticity simulation (100%% offline).",
    )
    parser.add_argument(
        "--export-csv",
        type=Path,
        metavar="PATH",
        help="Export computed per-territory PPP schedule to CSV (100%% offline).",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Build exact ASC v1 API payloads (GET pricePoints, POST subscriptionPrices) without sending (default safe mode).",
    )
    parser.add_argument(
        "--apply",
        action="store_true",
        help="Execute live ASC API v1 calls. Refuses to run unless --confirm is ALSO passed.",
    )
    parser.add_argument(
        "--confirm",
        action="store_true",
        help="Explicit second safety confirmation required with --apply for live ASC API mutations.",
    )
    parser.add_argument(
        "--markets",
        choices=("key", "all"),
        default="key",
        help="Storefront selection scope: 'key' (Savvy tuned markets) or 'all' (175 Apple storefronts). Default: %(default)s.",
    )
    parser.add_argument(
        "--territories",
        type=str,
        default=None,
        help="Comma-separated ISO-3166 alpha-3 territory codes (overrides --markets), e.g. USA,TWN,JPN,KOR.",
    )
    parser.add_argument(
        "--product",
        choices=("all", "annual", "monthly"),
        default="all",
        help="Subscription product filter (savvy.pro.annual, savvy.pro.monthly, or all). Default: %(default)s.",
    )
    parser.add_argument(
        "--bundle-id",
        type=str,
        default=None,
        help="App bundle ID for live ASC resolution (default: from ppp-tiers.json).",
    )
    parser.add_argument("--app-id", type=str, default=None, help="Optional ASC App ID (skips bundleId lookup).")
    parser.add_argument(
        "--annual-subscription-id",
        type=str,
        default=None,
        help="Optional ASC Subscription ID for savvy.pro.annual.",
    )
    parser.add_argument(
        "--monthly-subscription-id",
        type=str,
        default=None,
        help="Optional ASC Subscription ID for savvy.pro.monthly.",
    )
    parser.add_argument(
        "--start-date",
        type=str,
        default=None,
        help="Optional scheduled effective date (YYYY-MM-DD) for POST /v1/subscriptionPrices (default: immediate/null).",
    )
    parser.add_argument(
        "--preserve-current-price",
        dest="preserve_current_price",
        action="store_true",
        default=True,
        help="Set preserveCurrentPrice=true to grandfather existing subscribers (default: true).",
    )
    parser.add_argument(
        "--no-preserve-current-price",
        dest="preserve_current_price",
        action="store_false",
        help="Set preserveCurrentPrice=false in POST /v1/subscriptionPrices.",
    )
    parser.add_argument(
        "--commission-rate",
        type=float,
        default=None,
        help="Apple commission rate for simulation (default: 0.15 Small Business Program; 0.30 standard).",
    )
    parser.add_argument(
        "--output-json",
        type=Path,
        default=None,
        help="Write dry-run ASC API manifest or live apply receipt JSON to PATH.",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)

    # Hard double-lock safety gate for live ASC API mutation.
    if args.apply and not args.confirm:
        print(
            "ERROR: Refusing to mutate live App Store Connect pricing without explicit confirmation.\n"
            "Pass BOTH --apply AND --confirm (with ASC_ISSUER_ID, ASC_KEY_ID, ASC_PRIVATE_KEY_PATH set) "
            "to execute live API calls, or use --dry-run / --plan for offline previews.",
            file=sys.stderr,
        )
        return 2

    if args.start_date is not None and not ISO_DATE_RE.match(args.start_date):
        print(f"ERROR: --start-date must match YYYY-MM-DD, got {args.start_date!r}", file=sys.stderr)
        return 2

    config = load_config(args.config)
    territories_list = [t.strip() for t in args.territories.split(",") if t.strip()] if args.territories else None
    plans = build_plans(config, markets=args.markets, territories=territories_list)

    explicit_mode = any([args.plan, args.simulate, args.export_csv is not None, args.dry_run, args.apply])
    show_plan = args.plan or not explicit_mode

    if show_plan:
        print(render_plan_table(config, plans))
        sim = run_revenue_simulation(config, commission_rate=args.commission_rate)
        print(render_simulation_report(sim))
    elif args.simulate:
        sim = run_revenue_simulation(config, commission_rate=args.commission_rate)
        print(render_simulation_report(sim))

    if args.export_csv is not None:
        out_csv = export_plan_csv(plans, args.export_csv)
        print(f"Exported {len(plans)} territory PPP rows to {out_csv}")

    if args.dry_run or (not args.apply and args.output_json is not None and not args.simulate and not args.plan):
        sub_ids: dict[str, str] = {}
        if args.annual_subscription_id:
            sub_ids["annual"] = args.annual_subscription_id
        if args.monthly_subscription_id:
            sub_ids["monthly"] = args.monthly_subscription_id
        manifest = build_dry_run_manifest(
            config=config,
            plans=plans,
            product_filter=args.product,
            subscription_ids=sub_ids,
            start_date=args.start_date,
            preserve_current_price=args.preserve_current_price,
        )
        if args.output_json is not None:
            args.output_json.parent.mkdir(parents=True, exist_ok=True)
            args.output_json.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
            print(
                f"DRY-RUN: Wrote {manifest['operation_count']} ASC v1 API payloads "
                f"(0 live requests sent) to {args.output_json}"
            )
        else:
            print(json.dumps(manifest, indent=2))

    if args.apply and args.confirm:
        bundle_id = args.bundle_id or config["app"]["bundle_id"]
        results = apply_live_pricing(
            config=config,
            plans=plans,
            product_filter=args.product,
            bundle_id=bundle_id,
            app_id=args.app_id,
            annual_sub_id=args.annual_subscription_id,
            monthly_sub_id=args.monthly_subscription_id,
            start_date=args.start_date,
            preserve_current_price=args.preserve_current_price,
        )
        receipt = {
            "mode": "live_applied",
            "applied_at_utc": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "count": len(results),
            "results": results,
        }
        if args.output_json is not None:
            args.output_json.parent.mkdir(parents=True, exist_ok=True)
            args.output_json.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(receipt, indent=2))

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
