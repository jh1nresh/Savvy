#!/usr/bin/env python3
"""Unit and CLI smoke tests for scripts/asc-localize-metadata.py."""

from __future__ import annotations

import base64
import copy
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

IOS_ROOT = Path(__file__).resolve().parent.parent.parent
SCRIPT_PATH = IOS_ROOT / "scripts" / "asc-localize-metadata.py"
METADATA_PATH = IOS_ROOT / "docs" / "aso" / "metadata-master.json"


def _load_module():
    spec = importlib.util.spec_from_file_location("asc_localize_metadata", SCRIPT_PATH)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


def _make_clean_entry(locale: str = "en-US", wave: int = 1, status: str = "ready") -> dict:
    return {
        "wave": wave,
        "languageName": MOD.OFFICIAL_ASC_LOCALES.get(locale, locale),
        "inAppSupported": wave == 1,
        "status": status,
        "sourceLocale": "en-US",
        "appInfo": {
            "name": "Savvy: Food Map",
            "subtitle": "Turn Links Into Pins",
            "privacyPolicyUrl": "https://savvy.jeezlabs.io/privacy",
        },
        "version": {
            "promotionalText": "Save restaurants and cafes cleanly.",
            "keywords": "restaurant,cafe,wishlist,trip,bookmark",
            "description": "Private place memory app for saving restaurants and travel spots.",
            "whatsNew": "Faster extraction and map polish.",
            "marketingUrl": "https://app.savvy.jeezlabs.io",
            "supportUrl": "https://savvy.jeezlabs.io/support",
        },
        "notes": "",
    }


class TestOfficialLocalesAndMasterFile(unittest.TestCase):
    EXPECTED_39_LOCALES = {
        "ar-SA",
        "ca",
        "cs",
        "da",
        "de-DE",
        "el",
        "en-AU",
        "en-CA",
        "en-GB",
        "en-US",
        "es-ES",
        "es-MX",
        "fi",
        "fr-CA",
        "fr-FR",
        "he",
        "hi",
        "hr",
        "hu",
        "id",
        "it",
        "ja",
        "ko",
        "ms",
        "nl-NL",
        "no",
        "pl",
        "pt-BR",
        "pt-PT",
        "ro",
        "ru",
        "sk",
        "sv",
        "th",
        "tr",
        "uk",
        "vi",
        "zh-Hans",
        "zh-Hant",
    }

    def test_all_39_official_asc_locale_codes(self):
        self.assertEqual(len(MOD.OFFICIAL_ASC_LOCALES), 39)
        self.assertEqual(set(MOD.OFFICIAL_ASC_LOCALES.keys()), self.EXPECTED_39_LOCALES)

    def test_wave_partition_covers_all_39_without_overlap(self):
        w1 = set(MOD.WAVE_LOCALES[1])
        w2 = set(MOD.WAVE_LOCALES[2])
        w3 = set(MOD.WAVE_LOCALES[3])
        self.assertEqual(len(w1), 8)
        self.assertEqual(len(w2), 12)
        self.assertEqual(len(w3), 19)
        self.assertEqual(w1 & w2, set())
        self.assertEqual(w1 & w3, set())
        self.assertEqual(w2 & w3, set())
        self.assertEqual(w1 | w2 | w3, self.EXPECTED_39_LOCALES)

    def test_master_metadata_validates_cleanly_zero_warnings(self):
        data = MOD.load_metadata(METADATA_PATH)
        self.assertEqual(data["app"]["appleId"], "6769216556")
        self.assertEqual(data["app"]["bundleId"], "com.wanderly.app")
        self.assertEqual(set(data["locales"].keys()), self.EXPECTED_39_LOCALES)

        report = MOD.validate_metadata(data, wave="all")
        self.assertEqual(report.checked_locales, 39)
        self.assertEqual(report.errors, [], f"Unexpected errors: {report.errors}")
        self.assertEqual(report.warnings, [], f"Unexpected warnings: {report.warnings}")

        # Verify ALL 39 locales across Wave 1, Wave 2, and Wave 3 are fully authored and ready.
        trademarks = ("instagram", "tiktok", "threads", "xiaohongshu", "google", "facebook")
        english_leaks = ("Savvy is your private place memory", "HOW SAVVY WORKS", "What's new in Savvy")
        for code in self.EXPECTED_39_LOCALES:
            entry = data["locales"][code]
            self.assertEqual(entry["status"], "ready", f"Locale {code} must be ready")
            self.assertTrue(entry["appInfo"]["name"])
            self.assertTrue(entry["appInfo"]["subtitle"])
            self.assertTrue(entry["version"]["keywords"])
            self.assertTrue(entry["version"]["promotionalText"])
            self.assertTrue(entry["version"]["description"])
            self.assertTrue(entry["version"]["whatsNew"])
            self.assertIn("50", entry["version"]["description"])
            self.assertIn("10", entry["version"]["description"])
            self.assertIn("7", entry["version"]["description"])
            self.assertIn("https://savvy.jeezlabs.io/privacy", entry["version"]["description"])
            self.assertIn("https://savvy.jeezlabs.io/terms", entry["version"]["description"])
            self.assertIn("https://savvy.jeezlabs.io/support", entry["version"]["description"])
            for field_val in (
                entry["appInfo"]["name"],
                entry["appInfo"]["subtitle"],
                entry["version"]["keywords"],
            ):
                low = field_val.casefold()
                for tm in trademarks:
                    self.assertNotIn(tm, low, f"Third-party trademark '{tm}' found in {code}")
            if not code.startswith("en-"):
                for leak in english_leaks:
                    self.assertNotIn(leak, entry["version"]["description"], f"English leak in {code}")

    def test_us_and_global_english_cross_localization_invariants(self):
        """Guard the 10-locale US cross-indexing stack and en-GB/en-AU/en-CA deduplication."""
        data = MOD.load_metadata(METADATA_PATH)

        us_english_cluster_locales = ("en-US", "es-MX", "fr-FR", "pt-BR", "vi", "ru", "ar-SA")
        us_native_cjk_locales = ("zh-Hant", "zh-Hans", "ko")

        # All 10 US-indexed locales must be densely packed (>= 95 chars in keywords).
        for code in us_english_cluster_locales + us_native_cjk_locales:
            kw = data["locales"][code]["version"]["keywords"]
            self.assertGreaterEqual(len(kw), 95, f"{code} keywords under-utilized ({len(kw)}/100)")

        # Secondary US-boosted locales must keep ASCII English clusters while preserving native visible copy.
        cluster_sets = {}
        for code in us_english_cluster_locales:
            kw = data["locales"][code]["version"]["keywords"]
            self.assertTrue(kw.isascii(), f"{code} US-indexed keywords must be ASCII English")
            cluster_sets[code] = set(kw.split(","))

        # Each cluster must be distinct and contribute broad total unique coverage (>= 90 unique terms).
        all_us_en_terms = set().union(*cluster_sets.values())
        self.assertGreaterEqual(len(all_us_en_terms), 90)
        for i, loc_a in enumerate(us_english_cluster_locales):
            for loc_b in us_english_cluster_locales[i + 1 :]:
                overlap = cluster_sets[loc_a] & cluster_sets[loc_b]
                self.assertLessEqual(
                    len(overlap),
                    4,
                    f"Excessive keyword overlap between {loc_a} and {loc_b}: {sorted(overlap)}",
                )

        # Global non-US English storefronts: en-GB must not duplicate en-AU or en-CA keywords.
        gb_kw = set(data["locales"]["en-GB"]["version"]["keywords"].split(","))
        au_kw = set(data["locales"]["en-AU"]["version"]["keywords"].split(","))
        ca_kw = set(data["locales"]["en-CA"]["version"]["keywords"].split(","))
        self.assertEqual(gb_kw & au_kw, set(), f"en-GB and en-AU duplicate keywords: {gb_kw & au_kw}")
        self.assertEqual(gb_kw & ca_kw, set(), f"en-GB and en-CA duplicate keywords: {gb_kw & ca_kw}")

    def test_invalid_and_missing_locale_codes_detected(self):
        data = MOD.load_metadata(METADATA_PATH)
        mutated = copy.deepcopy(data)
        del mutated["locales"]["uk"]
        mutated["locales"]["zh-TW"] = _make_clean_entry(locale="zh-TW", wave=3, status="stub")

        report = MOD.validate_metadata(mutated, wave="all")
        codes = {(e.locale, e.code) for e in report.errors}
        self.assertIn(("uk", "MISSING_OFFICIAL_LOCALE"), codes)
        self.assertIn(("zh-TW", "INVALID_LOCALE_CODE"), codes)


class TestCharLimitsAndPlaceholders(unittest.TestCase):
    def test_exact_apple_char_limit_boundaries_pass(self):
        entry = _make_clean_entry()
        entry["appInfo"]["name"] = "A" * 30
        entry["appInfo"]["subtitle"] = "B" * 30
        entry["version"]["keywords"] = "k" * 100
        entry["version"]["promotionalText"] = "p" * 170
        entry["version"]["description"] = "d" * 4000
        entry["version"]["whatsNew"] = "w" * 4000

        errors, _ = MOD.validate_locale_entry("en-US", entry)
        self.assertEqual(errors, [])

    def test_one_char_over_apple_limits_fails_each_field(self):
        cases = [
            ("name", "A" * 31, 30),
            ("subtitle", "B" * 31, 30),
            ("keywords", "k" * 101, 100),
            ("promotionalText", "p" * 171, 170),
            ("description", "d" * 4001, 4000),
            ("whatsNew", "w" * 4001, 4000),
        ]
        for field, value, _limit in cases:
            with self.subTest(field=field):
                entry = _make_clean_entry()
                MOD.set_field_value(entry, field, value)
                errors, _ = MOD.validate_locale_entry("en-US", entry)
                self.assertTrue(
                    any(e.field == field and e.code == "CHAR_LIMIT_EXCEEDED" for e in errors),
                    f"Expected CHAR_LIMIT_EXCEEDED for {field}, got {errors}",
                )

    def test_untranslated_placeholders_rejected(self):
        for marker in ("TODO fix copy", "TBD", "[TRANSLATE HERE]", "Hello {{name}}", "<PLACEHOLDER>"):
            with self.subTest(marker=marker):
                entry = _make_clean_entry()
                entry["version"]["promotionalText"] = marker
                errors, _ = MOD.validate_locale_entry("en-US", entry)
                self.assertTrue(
                    any(e.code == "UNTRANSLATED_PLACEHOLDER" for e in errors),
                    f"Expected UNTRANSLATED_PLACEHOLDER for {marker!r}",
                )


class TestKeywordLinter(unittest.TestCase):
    def test_space_after_comma_and_fullwidth_comma_and_empty_token(self):
        entry = _make_clean_entry()
        entry["version"]["keywords"] = "restaurant, cafe,,wishlist，"
        errors, warnings = MOD.validate_locale_entry("en-US", entry)
        self.assertEqual(errors, [])
        warn_codes = {w.code for w in warnings}
        self.assertIn("KEYWORD_SPACE_AROUND_COMMA", warn_codes)
        self.assertIn("KEYWORD_FULLWIDTH_COMMA", warn_codes)
        self.assertIn("KEYWORD_EMPTY_TOKEN", warn_codes)

    def test_duplicate_keyword_within_keywords(self):
        entry = _make_clean_entry()
        entry["version"]["keywords"] = "cafe,trip,Cafe,wishlist"
        _, warnings = MOD.validate_locale_entry("en-US", entry)
        self.assertTrue(any(w.code == "KEYWORD_DUPLICATE_INTERNAL" for w in warnings))

    def test_keyword_duplicates_name_or_subtitle_latin_and_cjk(self):
        # Latin overlap
        entry = _make_clean_entry()
        entry["appInfo"]["name"] = "Savvy: Food Map"
        entry["appInfo"]["subtitle"] = "Turn Links Into Pins"
        entry["version"]["keywords"] = "restaurant,map,pins,cafe"
        _, warnings = MOD.validate_locale_entry("en-US", entry)
        dup_msgs = [w.message for w in warnings if w.code == "KEYWORD_DUPLICATES_NAME_OR_SUBTITLE"]
        self.assertEqual(len(dup_msgs), 2)

        # CJK overlap
        zh_entry = _make_clean_entry(locale="zh-Hant", wave=1)
        zh_entry["appInfo"]["name"] = "Savvy：美食旅遊口袋地圖"
        zh_entry["appInfo"]["subtitle"] = "截圖與連結一鍵存成私藏好店"
        zh_entry["version"]["keywords"] = "餐廳,美食,咖啡廳"
        _, zh_warnings = MOD.validate_locale_entry("zh-Hant", zh_entry)
        self.assertTrue(
            any(w.code == "KEYWORD_DUPLICATES_NAME_OR_SUBTITLE" and "美食" in w.message for w in zh_warnings)
        )

    def test_subtitle_duplicates_name(self):
        entry = _make_clean_entry()
        entry["appInfo"]["name"] = "Savvy: Travel Map"
        entry["appInfo"]["subtitle"] = "Best Travel Pins"
        _, warnings = MOD.validate_locale_entry("en-US", entry)
        self.assertTrue(any(w.code == "SUBTITLE_DUPLICATES_NAME" for w in warnings))


class TestTranslationAndRetry(unittest.TestCase):
    def test_prompt_packet_contains_strict_rules_and_feedback(self):
        data = MOD.load_metadata(METADATA_PATH)
        packet = MOD.build_translation_prompt_packet(
            data, "de-DE", source_locale="en-US", feedback=["[name] too long"]
        )
        self.assertEqual(packet["locale"], "de-DE")
        self.assertEqual(packet["languageName"], "German")
        self.assertEqual(packet["limits"], MOD.FIELD_LIMITS)
        self.assertIn("name: <= 30", packet["userPrompt"])
        self.assertIn("[name] too long", packet["userPrompt"])
        self.assertIn("50 confirmed saved places", packet["userPrompt"])

    def test_live_translate_retries_on_char_limit_violation(self):
        data = MOD.load_metadata(METADATA_PATH)
        bad_first = {
            "name": "Savvy: Viel Zu Langer Deutscher App Name Ueber Dreissig",
            "subtitle": "Links als Karten-Pins",
            "promotionalText": "Speichere Restaurants und Cafes.",
            "keywords": "restaurant,cafe,reise,liste",
            "description": "Deine private Orte-Erinnerung.",
            "whatsNew": "Schnellere Extraktion.",
        }
        good_second = {
            "name": "Savvy: Food & Reise Karte",
            "subtitle": "Links als echte Pins",
            "promotionalText": "Speichere Restaurants und Cafes ohne Chaos.",
            "keywords": "restaurant,cafe,wunschliste,trip,notiz,guide",
            "description": "Deine private Orte-Erinnerung fuer unterwegs.",
            "whatsNew": "Schnellere Extraktion und Karten-Updates.",
        }

        with mock.patch.object(MOD, "_call_gemini_json", side_effect=[bad_first, good_second]) as mocked:
            updated = MOD.translate_locale_live(
                data,
                target_locale="de-DE",
                source_locale="en-US",
                provider="gemini",
                api_key="test-key",
                max_retries=3,
            )
            self.assertEqual(mocked.call_count, 2)
            # Second call must include retry feedback about 'name'
            second_packet = mocked.call_args_list[1].args[0]
            self.assertIn("[name]", second_packet["userPrompt"])
            self.assertEqual(updated["status"], "translated")
            self.assertEqual(updated["appInfo"]["name"], good_second["name"])


class TestPushPayloadBuilderAndJWT(unittest.TestCase):
    def test_dry_run_push_plan_post_and_patch_payloads(self):
        data = MOD.load_metadata(METADATA_PATH)
        plan = MOD.build_push_plan(
            data,
            wave="1",
            app_info_id="INFO-123",
            version_id="VER-456",
            existing_app_info_ids={"en-US": "LOC-INFO-EN"},
            existing_version_ids={"en-US": "LOC-VER-EN"},
        )
        self.assertEqual(plan["mode"], "dry-run")
        self.assertEqual(plan["appId"], "6769216556")
        self.assertEqual(plan["pushLocaleCount"], 8)
        self.assertEqual(plan["skippedLocaleCount"], 0)

        by_locale = {op["locale"]: op for op in plan["operations"]}

        # Existing en-US must use PATCH without locale/relationships
        en_info = by_locale["en-US"]["appInfoLocalization"]
        self.assertEqual(en_info["method"], "PATCH")
        self.assertTrue(en_info["endpoint"].endswith("/v1/appInfoLocalizations/LOC-INFO-EN"))
        self.assertEqual(en_info["body"]["data"]["id"], "LOC-INFO-EN")
        self.assertNotIn("locale", en_info["body"]["data"]["attributes"])
        self.assertNotIn("relationships", en_info["body"]["data"])

        en_ver = by_locale["en-US"]["appStoreVersionLocalization"]
        self.assertEqual(en_ver["method"], "PATCH")
        self.assertTrue(en_ver["endpoint"].endswith("/v1/appStoreVersionLocalizations/LOC-VER-EN"))
        self.assertIn("whatsNew", en_ver["body"]["data"]["attributes"])

        # New zh-Hant must use POST with locale and relationships
        zh_info = by_locale["zh-Hant"]["appInfoLocalization"]
        self.assertEqual(zh_info["method"], "POST")
        self.assertTrue(zh_info["endpoint"].endswith("/v1/appInfoLocalizations"))
        self.assertEqual(zh_info["body"]["data"]["attributes"]["locale"], "zh-Hant")
        self.assertEqual(zh_info["body"]["data"]["relationships"]["appInfo"]["data"]["id"], "INFO-123")

        zh_ver = by_locale["zh-Hant"]["appStoreVersionLocalization"]
        self.assertEqual(zh_ver["method"], "POST")
        self.assertTrue(zh_ver["endpoint"].endswith("/v1/appStoreVersionLocalizations"))
        self.assertEqual(zh_ver["body"]["data"]["attributes"]["locale"], "zh-Hant")
        self.assertEqual(
            zh_ver["body"]["data"]["relationships"]["appStoreVersion"]["data"]["id"], "VER-456"
        )

    def test_skip_whats_new_flag_omits_field(self):
        data = MOD.load_metadata(METADATA_PATH)
        plan = MOD.build_push_plan(data, locales=["en-US"], skip_whats_new=True)
        ver_attrs = plan["operations"][0]["appStoreVersionLocalization"]["body"]["data"]["attributes"]
        self.assertNotIn("whatsNew", ver_attrs)

    def test_push_plan_skips_stubs_and_rejects_invalid_ready_locale(self):
        data = MOD.load_metadata(METADATA_PATH)
        # All 39 locales are ready in metadata-master.json
        plan_all = MOD.build_push_plan(data, wave="all")
        self.assertEqual(plan_all["pushLocaleCount"], 39)
        self.assertEqual(plan_all["skippedLocaleCount"], 0)

        # Fixture copy with Wave 2 set to stub verifies stub-skipping behavior
        stubbed = copy.deepcopy(data)
        for code in MOD.WAVE_LOCALES[2]:
            stubbed["locales"][code]["status"] = "stub"
        plan_w2 = MOD.build_push_plan(stubbed, wave="2")
        self.assertEqual(plan_w2["pushLocaleCount"], 0)
        self.assertEqual(plan_w2["skippedLocaleCount"], 12)

        broken = copy.deepcopy(data)
        broken["locales"]["en-US"]["appInfo"]["name"] = "X" * 35
        with self.assertRaises(ValueError):
            MOD.build_push_plan(broken, locales=["en-US"])

    def test_generate_asc_jwt_with_ephemeral_key(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            key_path = Path(tmpdir) / "ephemeral_p256.p8"
            subprocess.run(
                ["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(key_path)],
                check=True,
                capture_output=True,
            )
            token = MOD.generate_asc_jwt("ISSUER-TEST", "KEY12345", key_path, ttl_seconds=600)
            parts = token.split(".")
            self.assertEqual(len(parts), 3)

            def _decode_part(segment: str) -> dict:
                padded = segment + "=" * (-len(segment) % 4)
                return json.loads(base64.urlsafe_b64decode(padded).decode("utf-8"))

            header = _decode_part(parts[0])
            claims = _decode_part(parts[1])
            self.assertEqual(header["alg"], "ES256")
            self.assertEqual(header["kid"], "KEY12345")
            self.assertEqual(header["typ"], "JWT")
            self.assertEqual(claims["iss"], "ISSUER-TEST")
            self.assertEqual(claims["aud"], "appstoreconnect-v1")
            self.assertEqual(claims["exp"] - claims["iat"], 600)

            with self.assertRaises(ValueError):
                MOD.generate_asc_jwt("ISSUER-TEST", "KEY12345", key_path, ttl_seconds=1201)

    def test_select_editable_app_info_skips_live_ready_for_sale(self):
        infos_state = [
            {"id": "INFO-LIVE", "attributes": {"state": "READY_FOR_SALE"}},
            {"id": "INFO-EDIT", "attributes": {"state": "PREPARE_FOR_SUBMISSION"}},
        ]
        self.assertEqual(MOD.select_editable_app_info_id(infos_state, "6769216556"), "INFO-EDIT")

        infos_appstore_state = [
            {"id": "INFO-LIVE", "attributes": {"appStoreState": "READY_FOR_DISTRIBUTION"}},
            {"id": "INFO-EDIT-2", "attributes": {"appStoreState": "PREPARE_FOR_SUBMISSION"}},
        ]
        self.assertEqual(
            MOD.select_editable_app_info_id(infos_appstore_state, "6769216556"), "INFO-EDIT-2"
        )

        with self.assertRaises(RuntimeError) as ctx:
            MOD.select_editable_app_info_id(
                [{"id": "INFO-LIVE", "attributes": {"state": "READY_FOR_SALE"}}],
                "6769216556",
            )
        self.assertIn("--app-info-id", str(ctx.exception))

    def test_execute_live_push_picks_editable_app_info_and_creates_out_parents(self):
        data = MOD.load_metadata(METADATA_PATH)
        calls: list[tuple[str, str]] = []

        def fake_asc_request(method: str, url: str, token: str, body=None):
            calls.append((method, url))
            if method == "GET" and "/appInfos?" in url:
                return {
                    "data": [
                        {"id": "INFO-LIVE", "attributes": {"state": "READY_FOR_SALE"}},
                        {"id": "INFO-EDIT", "attributes": {"state": "PREPARE_FOR_SUBMISSION"}},
                    ]
                }
            if method == "GET" and "/appStoreVersions?" in url:
                return {
                    "data": [
                        {"id": "VER-LIVE", "attributes": {"appStoreState": "READY_FOR_SALE"}},
                        {"id": "VER-EDIT", "attributes": {"appStoreState": "PREPARE_FOR_SUBMISSION"}},
                    ]
                }
            if method == "GET" and "/appInfos/INFO-EDIT/appInfoLocalizations" in url:
                return {"data": [{"id": "LOC-INFO-EN", "attributes": {"locale": "en-US"}}]}
            if method == "GET" and "/appStoreVersions/VER-EDIT/appStoreVersionLocalizations" in url:
                return {"data": [{"id": "LOC-VER-EN", "attributes": {"locale": "en-US"}}]}
            if method in ("POST", "PATCH"):
                return {"data": {"id": "LOC-RESULT"}}
            raise AssertionError(f"Unexpected ASC call: {method} {url}")

        with tempfile.TemporaryDirectory() as tmpdir:
            nested_out = Path(tmpdir) / "nested" / "dir" / "live-result.json"
            with (
                mock.patch.object(MOD, "_resolve_live_asc_credentials", return_value=("ISS", "KEY", Path("/tmp/k.p8"))),
                mock.patch.object(MOD, "generate_asc_jwt", return_value="fake.jwt.token"),
                mock.patch.object(MOD, "_asc_request", side_effect=fake_asc_request),
            ):
                rc = MOD.main(
                    [
                        "push",
                        "--locale",
                        "en-US",
                        "--locale",
                        "zh-Hant",
                        "--out",
                        str(nested_out),
                        "--apply",
                        "--confirm",
                    ]
                )
            self.assertEqual(rc, 0)
            self.assertTrue(nested_out.is_file())
            saved = json.loads(nested_out.read_text(encoding="utf-8"))
            self.assertEqual(saved["mode"], "live")
            self.assertEqual(saved["appInfoId"], "INFO-EDIT")
            self.assertEqual(saved["versionId"], "VER-EDIT")
            self.assertEqual(saved["pushLocaleCount"], 2)
            # Confirm we never queried INFO-LIVE
            self.assertFalse(any("INFO-LIVE" in url for _, url in calls))
            self.assertTrue(any("INFO-EDIT/appInfoLocalizations" in url for _, url in calls))


class TestCLISmoke(unittest.TestCase):
    def _run(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT_PATH), *args],
            cwd=str(IOS_ROOT),
            text=True,
            capture_output=True,
            check=False,
        )

    def test_help_and_validate_and_status_cli(self):
        res_help = self._run("--help")
        self.assertEqual(res_help.returncode, 0, res_help.stderr)
        self.assertIn("validate", res_help.stdout)
        self.assertIn("push", res_help.stdout)

        res_val = self._run("validate", "--strict", "--json")
        self.assertEqual(res_val.returncode, 0, res_val.stderr)
        payload = json.loads(res_val.stdout)
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["checkedLocales"], 39)
        self.assertEqual(payload["errorCount"], 0)
        self.assertEqual(payload["warningCount"], 0)

        res_stat = self._run("status", "--json")
        self.assertEqual(res_stat.returncode, 0, res_stat.stderr)
        stat = json.loads(res_stat.stdout)
        self.assertEqual(stat["totalLocales"], 39)
        self.assertEqual(stat["ready"], 39)
        self.assertEqual(stat["stub"], 0)
        self.assertEqual(stat["percentComplete"], 100.0)
        self.assertEqual(stat["waves"]["1"]["ready"], 8)
        self.assertEqual(stat["waves"]["2"]["ready"], 12)
        self.assertEqual(stat["waves"]["3"]["ready"], 19)

    def test_translate_dry_run_export_cli(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            # With --overwrite, Wave 2 exports all 12 structured prompt packets
            res = self._run(
                "translate", "--wave", "2", "--dry-run", "--overwrite", "--export-dir", tmpdir
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            manifest = json.loads((Path(tmpdir) / "manifest.json").read_text(encoding="utf-8"))
            self.assertEqual(len(manifest), 12)
            de_packet = json.loads((Path(tmpdir) / "de-DE.prompt.json").read_text(encoding="utf-8"))
            self.assertEqual(de_packet["locale"], "de-DE")
            self.assertEqual(de_packet["limits"]["keywords"], 100)

        # Without --overwrite, stubbed locales in a temp copy are selected cleanly
        with tempfile.TemporaryDirectory() as tmpdir:
            stub_master = copy.deepcopy(MOD.load_metadata(METADATA_PATH))
            stub_master["locales"]["de-DE"]["status"] = "stub"
            stub_path = Path(tmpdir) / "stub-master.json"
            stub_path.write_text(json.dumps(stub_master, ensure_ascii=False), encoding="utf-8")
            out_dir = Path(tmpdir) / "packets"
            res_stub = self._run(
                "translate",
                "--file",
                str(stub_path),
                "--wave",
                "2",
                "--dry-run",
                "--export-dir",
                str(out_dir),
            )
            self.assertEqual(res_stub.returncode, 0, res_stub.stderr)
            stub_manifest = json.loads((out_dir / "manifest.json").read_text(encoding="utf-8"))
            self.assertEqual([item["locale"] for item in stub_manifest], ["de-DE"])

    def test_push_dry_run_and_apply_confirm_guard_cli(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            out_w1 = Path(tmpdir) / "push-plan-w1.json"
            res_w1 = self._run("push", "--wave", "1", "--out", str(out_w1))
            self.assertEqual(res_w1.returncode, 0, res_w1.stderr)
            plan_w1 = json.loads(out_w1.read_text(encoding="utf-8"))
            self.assertEqual(plan_w1["mode"], "dry-run")
            self.assertEqual(plan_w1["pushLocaleCount"], 8)

            out_all = Path(tmpdir) / "push-plan-all39.json"
            res_all = self._run("push", "--wave", "all", "--out", str(out_all))
            self.assertEqual(res_all.returncode, 0, res_all.stderr)
            plan_all = json.loads(out_all.read_text(encoding="utf-8"))
            self.assertEqual(plan_all["mode"], "dry-run")
            self.assertEqual(plan_all["pushLocaleCount"], 39)
            self.assertEqual(plan_all["skippedLocaleCount"], 0)

        # Safety guard: --apply without --confirm must fail with exit code 2
        res_apply_only = self._run("push", "--wave", "1", "--apply")
        self.assertEqual(res_apply_only.returncode, 2)
        self.assertIn("--confirm", res_apply_only.stderr)

        # Safety guard: --confirm without --apply must fail with exit code 2
        res_confirm_only = self._run("push", "--wave", "1", "--confirm")
        self.assertEqual(res_confirm_only.returncode, 2)
        self.assertIn("--apply", res_confirm_only.stderr)


if __name__ == "__main__":
    unittest.main()
