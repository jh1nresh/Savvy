#!/usr/bin/env python3
"""Unit and offline CLI smoke tests for asc-ppp-pricing.py and ppp-tiers.json."""

from __future__ import annotations

import base64
import copy
import csv
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from decimal import Decimal
from pathlib import Path

SCRIPTS_DIR = Path(__file__).resolve().parent.parent
SCRIPT_PATH = SCRIPTS_DIR / "asc-ppp-pricing.py"
CONFIG_PATH = SCRIPTS_DIR / "ppp-tiers.json"


def _load_pricing_module():
    spec = importlib.util.spec_from_file_location("asc_ppp_pricing", SCRIPT_PATH)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


ppp = _load_pricing_module()


def _b64url_decode(segment: str) -> bytes:
    padding = "=" * (-len(segment) % 4)
    return base64.urlsafe_b64decode(segment + padding)


class TestPPPConfigAndTierMapping(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.config = ppp.load_config(CONFIG_PATH)

    def test_savvy_storekit_products_and_policy_match_codebase(self) -> None:
        self.assertEqual(self.config["app"]["bundle_id"], "com.wanderly.app")
        self.assertEqual(self.config["app"]["subscription_group"], "Savvy Pro")
        self.assertEqual(self.config["app"]["free_tier"]["saved_place_limit"], 15)
        self.assertEqual(self.config["app"]["free_tier"]["daily_ai_limit"], 10)

        annual = self.config["products"]["annual"]
        self.assertEqual(annual["product_id"], "savvy.pro.annual")
        self.assertEqual(annual["duration"], "P1Y")
        self.assertEqual(Decimal(str(annual["base_usd"])), Decimal("39.99"))
        self.assertEqual(annual["intro_offer"]["type"], "FREE_TRIAL")
        self.assertEqual(annual["intro_offer"]["duration"], "P7D")

        monthly = self.config["products"]["monthly"]
        self.assertEqual(monthly["product_id"], "savvy.pro.monthly")
        self.assertEqual(monthly["duration"], "P1M")
        self.assertEqual(Decimal(str(monthly["base_usd"])), Decimal("6.99"))
        self.assertIsNone(monthly["intro_offer"])

    def test_all_175_apple_territories_valid_and_savings_healthy(self) -> None:
        plans = ppp.build_plans(self.config, markets="all")
        self.assertEqual(len(plans), 175)
        codes = {p.territory for p in plans}
        self.assertEqual(len(codes), 175)
        self.assertIn("XKS", codes)  # Kosovo official Apple ASC code

        for plan in plans:
            self.assertRegex(plan.territory, r"^[A-Z]{3}$")
            self.assertIn(plan.currency, self.config["currencies"])
            self.assertIn(plan.tier_id, self.config["tiers"])
            self.assertGreater(plan.annual.final_local, Decimal("0"))
            self.assertGreater(plan.monthly.final_local, Decimal("0"))
            self.assertGreaterEqual(plan.annual.final_local, plan.annual.effective_floor_local)
            self.assertGreaterEqual(plan.monthly.final_local, plan.monthly.effective_floor_local)
            self.assertIsNotNone(plan.annual_savings_pct)
            self.assertIsNone(
                plan.savings_guard_warning,
                msg=f"{plan.territory} triggered savings warning: {plan.savings_guard_warning}",
            )

    def test_required_key_markets_explicitly_tuned(self) -> None:
        required_key_markets = {
            "USA", "TWN", "HKG", "JPN", "KOR", "SGP",
            "GBR", "DEU", "FRA", "NLD", "ESP", "ITA",
            "CAN", "AUS", "MEX", "BRA", "IND", "THA",
            "MYS", "IDN", "VNM", "PHL", "TUR",
        }
        plans = {p.territory: p for p in ppp.build_plans(self.config, markets="key")}
        self.assertTrue(required_key_markets.issubset(plans.keys()))

        # AI-COGS-optimized key market parity & regional progression
        self.assertEqual(plans["USA"].annual.final_local, Decimal("39.99"))
        self.assertEqual(plans["USA"].monthly.final_local, Decimal("6.99"))
        self.assertEqual(plans["TWN"].annual.final_local, Decimal("690"))
        self.assertEqual(plans["TWN"].monthly.final_local, Decimal("120"))
        self.assertEqual(plans["JPN"].annual.final_local, Decimal("3800"))
        self.assertEqual(plans["JPN"].monthly.final_local, Decimal("700"))
        self.assertEqual(plans["KOR"].annual.final_local, Decimal("39000"))
        self.assertEqual(plans["KOR"].monthly.final_local, Decimal("6900"))
        self.assertEqual(plans["SGP"].annual.final_local, Decimal("39.98"))
        self.assertEqual(plans["SGP"].monthly.final_local, Decimal("6.98"))
        self.assertEqual(plans["HKG"].annual.final_local, Decimal("228"))
        self.assertEqual(plans["HKG"].monthly.final_local, Decimal("38"))

        # Emerging T4/T5 key markets remain genuinely localized (~43%-52% US) and above $16.99 floor
        for code in ("MEX", "BRA", "MYS", "THA", "IND", "IDN", "VNM", "PHL", "TUR"):
            ratio = plans[code].annual.usd_ratio
            self.assertGreaterEqual(ratio, Decimal("0.42"), msg=f"{code} below 42% floor ratio: {ratio}")
            self.assertLessEqual(ratio, Decimal("0.55"), msg=f"{code} above emerging band: {ratio}")
            self.assertGreaterEqual(plans[code].annual.usd_equivalent, Decimal("16.99"))

    def test_simulation_post_ai_cogs_contribution_uplift_healthy(self) -> None:
        sim = ppp.run_revenue_simulation(self.config, commission_rate=0.15)
        self.assertGreaterEqual(sim["summary"]["net_revenue_uplift_pct"], 15.0)
        self.assertGreaterEqual(sim["summary"]["post_ai_cogs_margin_uplift_pct"], 7.0)

    def test_unlisted_iso3_uses_default_tier_and_invalid_code_raises(self) -> None:
        fallback = ppp.compute_territory_plan(self.config, "ZZZ")
        self.assertEqual(fallback.tier_id, self.config["default_tier"])
        self.assertEqual(fallback.currency, "USD")
        self.assertGreaterEqual(fallback.annual.final_local, fallback.annual.effective_floor_local)

        for bad_code in ("", "US", "123", "U$A", "USA1"):
            with self.assertRaises(ValueError):
                ppp.resolve_territory_meta(self.config, bad_code)


class TestPsychologicalRoundingAndFloorGuards(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.config = ppp.load_config(CONFIG_PATH)
        cls.rules = cls.config["rounding_rules"]

    def test_rounding_strategies(self) -> None:
        self.assertEqual(ppp.apply_psychological_rounding(Decimal("18.23"), self.rules["charm_99"]), Decimal("17.99"))
        self.assertEqual(ppp.apply_psychological_rounding(Decimal("39.90"), self.rules["charm_99"]), Decimal("39.99"))
        self.assertEqual(ppp.apply_psychological_rounding(Decimal("39.60"), self.rules["charm_98"]), Decimal("39.98"))
        self.assertEqual(ppp.apply_psychological_rounding(Decimal("79.55"), self.rules["charm_90"]), Decimal("79.90"))
        self.assertEqual(ppp.apply_psychological_rounding(Decimal("231"), self.rules["int_ending_8"]), Decimal("228"))
        self.assertEqual(ppp.apply_psychological_rounding(Decimal("58"), self.rules["int_ending_9"]), Decimal("59"))
        self.assertEqual(ppp.apply_psychological_rounding(Decimal("612"), self.rules["int_ending_9"]), Decimal("599"))
        self.assertEqual(ppp.apply_psychological_rounding(Decimal("487"), self.rules["int_step_10"]), Decimal("490"))
        self.assertEqual(ppp.apply_psychological_rounding(Decimal("3840"), self.rules["int_step_100"]), Decimal("3800"))
        self.assertEqual(
            ppp.apply_psychological_rounding(Decimal("6820"), self.rules["int_step_1000_charm"]),
            Decimal("6900"),
        )
        self.assertEqual(
            ppp.apply_psychological_rounding(Decimal("248400"), self.rules["int_step_1000_charm"]),
            Decimal("249000"),
        )

    def test_rounding_respects_minimum_floor_without_rounding_down(self) -> None:
        # Without minimum, 13.10 -> 12.99; with minimum 13.05 it must bump UP to 13.99.
        rounded = ppp.apply_psychological_rounding(
            Decimal("13.10"),
            self.rules["charm_99"],
            minimum_amount=Decimal("13.05"),
        )
        self.assertEqual(rounded, Decimal("13.99"))

    def test_arbitrage_floor_clamps_unsafe_override_and_applies_high_fx_buffer(self) -> None:
        cfg = copy.deepcopy(self.config)
        # Inject an artificially low override for Turkey (high-FX volatility territory).
        cfg["key_market_overrides"]["TUR"] = {
            "annual_local": 150.00,
            "monthly_local": 25.00,
            "note": "unsafe synthetic test override",
        }
        plan = ppp.compute_territory_plan(cfg, "TUR")
        self.assertTrue(plan.high_fx_volatility)
        self.assertTrue(plan.annual.floor_clamped)
        self.assertTrue(plan.monthly.floor_clamped)
        self.assertIn("high-FX buffer", plan.annual.floor_reason or "")
        # Floor = 16.99 * 1.15 = 19.54 USD -> * 34.5 = 674.13 TRY -> charm_99 >= 674.13 => 674.99
        self.assertGreaterEqual(plan.annual.final_local, plan.annual.effective_floor_local)
        self.assertGreaterEqual(plan.annual.usd_equivalent, Decimal("19.54"))
        self.assertGreaterEqual(plan.monthly.final_local, plan.monthly.effective_floor_local)

    def test_tier_multiplier_below_floor_is_clamped_up(self) -> None:
        cfg = copy.deepcopy(self.config)
        cfg["tiers"]["tier_5_emerging_value"]["multiplier"] = 0.15  # $6/yr raw target — well below $16.99 floor
        plan = ppp.compute_territory_plan(cfg, "KEN")  # USD-billed Tier 5 without override
        self.assertTrue(plan.annual.floor_clamped)
        self.assertTrue(plan.monthly.floor_clamped)
        self.assertGreaterEqual(plan.annual.final_local, Decimal("16.99"))
        self.assertGreaterEqual(plan.monthly.final_local, Decimal("2.99"))


class TestNearestApplePricePointMatcher(unittest.TestCase):
    def test_picks_nearest_compliant_price_point_never_below_floor(self) -> None:
        points = [
            ppp.PricePoint(id="pp_390", territory="TWN", customer_price=Decimal("390")),
            ppp.PricePoint(id="pp_420", territory="TWN", customer_price=Decimal("420")),
            ppp.PricePoint(id="pp_490", territory="TWN", customer_price=Decimal("490")),
            ppp.PricePoint(id="pp_590", territory="TWN", customer_price=Decimal("590")),
        ]
        # Target 430, but floor is 450: 420 is closer to 430, yet MUST be skipped for 490!
        matched = ppp.select_nearest_price_point(points, target_local=Decimal("430"), min_allowed_local=Decimal("450"))
        self.assertEqual(matched.id, "pp_490")
        self.assertEqual(matched.customer_price, Decimal("490"))

    def test_equidistant_tie_breaks_upward(self) -> None:
        points = [
            ppp.PricePoint(id="pp_low", territory="USA", customer_price=Decimal("17.99")),
            ppp.PricePoint(id="pp_high", territory="USA", customer_price=Decimal("19.99")),
        ]
        matched = ppp.select_nearest_price_point(points, target_local=Decimal("18.99"), min_allowed_local=Decimal("12.99"))
        self.assertEqual(matched.id, "pp_high")

    def test_all_points_below_floor_fails_closed(self) -> None:
        points = [
            ppp.PricePoint(id="pp_1", territory="TUR", customer_price=Decimal("199.99")),
            ppp.PricePoint(id="pp_2", territory="TUR", customer_price=Decimal("299.99")),
        ]
        with self.assertRaises(ValueError):
            ppp.select_nearest_price_point(points, target_local=Decimal("549.99"), min_allowed_local=Decimal("515.00"))


class TestASCPayloadsAndJWT(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.config = ppp.load_config(CONFIG_PATH)

    def test_asc_v1_request_and_payload_builders(self) -> None:
        get_req = ppp.build_list_price_points_request("sub_123", "TWN", limit=200)
        self.assertEqual(get_req["method"], "GET")
        self.assertEqual(get_req["path"], "/v1/subscriptions/sub_123/pricePoints")
        self.assertIn("filter%5Bterritory%5D=TWN", get_req["url"])
        self.assertIn("include=territory", get_req["url"])
        self.assertIn("limit=200", get_req["url"])

        post_body = ppp.build_create_subscription_price_payload(
            subscription_id="sub_123",
            price_point_id="pp_twn_490",
            start_date="2026-12-22",
            preserve_current_price=True,
        )
        data = post_body["data"]
        self.assertEqual(data["type"], "subscriptionPrices")
        self.assertEqual(data["attributes"]["startDate"], "2026-12-22")
        self.assertTrue(data["attributes"]["preserveCurrentPrice"])
        self.assertEqual(data["relationships"]["subscription"]["data"], {"type": "subscriptions", "id": "sub_123"})
        self.assertEqual(
            data["relationships"]["subscriptionPricePoint"]["data"],
            {"type": "subscriptionPricePoints", "id": "pp_twn_490"},
        )

    def test_dry_run_manifest_structure(self) -> None:
        plans = ppp.build_plans(self.config, territories=["USA", "TWN"])
        manifest = ppp.build_dry_run_manifest(self.config, plans, product_filter="all")
        self.assertEqual(manifest["mode"], "dry_run")
        self.assertEqual(manifest["operation_count"], 4)
        self.assertEqual(len(manifest["operations"]), 4)
        op_pairs = {(op["territory"], op["product_id"]) for op in manifest["operations"]}
        self.assertEqual(
            op_pairs,
            {
                ("USA", "savvy.pro.annual"),
                ("USA", "savvy.pro.monthly"),
                ("TWN", "savvy.pro.annual"),
                ("TWN", "savvy.pro.monthly"),
            },
        )

    def test_es256_jwt_generation_with_ephemeral_p256_key(self) -> None:
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import ec
        from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature

        private_key = ec.generate_private_key(ec.SECP256R1())
        pem = private_key.private_bytes(
            encoding=serialization.Encoding.PEM,
            format=serialization.PrivateFormat.PKCS8,
            encryption_algorithm=serialization.NoEncryption(),
        )
        with tempfile.TemporaryDirectory() as tmpdir:
            key_path = Path(tmpdir) / "ephemeral_test.p8"
            key_path.write_bytes(pem)
            token = ppp.generate_asc_jwt(
                issuer_id="11111111-2222-3333-4444-555555555555",
                key_id="TESTKEY123",
                private_key_path=key_path,
                now_epoch=1700000000,
                ttl_seconds=1140,
            )

        parts = token.split(".")
        self.assertEqual(len(parts), 3)
        header = json.loads(_b64url_decode(parts[0]))
        payload = json.loads(_b64url_decode(parts[1]))
        raw_sig = _b64url_decode(parts[2])

        self.assertEqual(header, {"alg": "ES256", "kid": "TESTKEY123", "typ": "JWT"})
        self.assertEqual(payload["iss"], "11111111-2222-3333-4444-555555555555")
        self.assertEqual(payload["aud"], "appstoreconnect-v1")
        self.assertEqual(payload["iat"], 1700000000)
        self.assertEqual(payload["exp"], 1700001140)
        self.assertEqual(len(raw_sig), 64)

        # Cryptographically verify signature against ephemeral public key.
        r = int.from_bytes(raw_sig[:32], "big")
        s = int.from_bytes(raw_sig[32:], "big")
        der_sig = encode_dss_signature(r, s)
        signing_input = f"{parts[0]}.{parts[1]}".encode("ascii")
        private_key.public_key().verify(der_sig, signing_input, ec.ECDSA(hashes.SHA256()))


class TestCLIOfflineAndSafetyGates(unittest.TestCase):
    def _clean_env(self) -> dict[str, str]:
        env = dict(os.environ)
        for key in ("ASC_ISSUER_ID", "ASC_KEY_ID", "ASC_PRIVATE_KEY_PATH"):
            env.pop(key, None)
        return env

    def _run_cli(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT_PATH), *args],
            capture_output=True,
            text=True,
            env=self._clean_env(),
            check=False,
        )

    def test_help_and_plan_and_simulate_run_offline(self) -> None:
        res_help = self._run_cli("--help")
        self.assertEqual(res_help.returncode, 0, res_help.stderr)
        self.assertIn("--apply", res_help.stdout)
        self.assertIn("--confirm", res_help.stdout)

        res_plan = self._run_cli("--plan", "--markets", "key")
        self.assertEqual(res_plan.returncode, 0, res_plan.stderr)
        self.assertIn("savvy.pro.annual", res_plan.stdout)
        self.assertIn("savvy.pro.monthly", res_plan.stdout)
        self.assertIn("NT$690", res_plan.stdout)
        self.assertIn("Revenue / ARPU Simulation", res_plan.stdout)

        res_sim = self._run_cli("--simulate", "--commission-rate", "0.15")
        self.assertEqual(res_sim.returncode, 0, res_sim.stderr)
        self.assertIn("Blended 12m Cohort ARPU", res_sim.stdout)

    def test_export_csv_and_dry_run_json_offline(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            csv_path = Path(tmpdir) / "ppp.csv"
            json_path = Path(tmpdir) / "manifest.json"

            res_csv = self._run_cli("--export-csv", str(csv_path), "--markets", "all")
            self.assertEqual(res_csv.returncode, 0, res_csv.stderr)
            with csv_path.open("r", encoding="utf-8") as fh:
                rows = list(csv.DictReader(fh))
            self.assertEqual(len(rows), 175)

            res_dry = self._run_cli("--dry-run", "--territories", "USA,TWN,JPN", "--output-json", str(json_path))
            self.assertEqual(res_dry.returncode, 0, res_dry.stderr)
            manifest = json.loads(json_path.read_text(encoding="utf-8"))
            self.assertEqual(manifest["mode"], "dry_run")
            self.assertEqual(manifest["operation_count"], 6)

    def test_apply_without_confirm_is_blocked(self) -> None:
        res = self._run_cli("--apply", "--territories", "TWN")
        self.assertEqual(res.returncode, 2)
        self.assertIn("--confirm", res.stderr)

    def test_confirm_without_apply_stays_offline(self) -> None:
        res = self._run_cli("--confirm", "--territories", "TWN")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("NT$690", res.stdout)

    def test_apply_and_confirm_without_credentials_fails_before_network(self) -> None:
        res = self._run_cli("--apply", "--confirm", "--territories", "TWN")
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("ASC_ISSUER_ID", res.stderr)


if __name__ == "__main__":
    unittest.main()
