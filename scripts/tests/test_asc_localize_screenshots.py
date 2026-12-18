#!/usr/bin/env python3
"""Unit tests for asc-localize-screenshots.py and docs/aso/screenshot-copy.json."""

from __future__ import annotations

import copy
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from PIL import Image

REPO_IOS_DIR = Path(__file__).resolve().parents[2]
SCRIPT_PATH = REPO_IOS_DIR / "scripts" / "asc-localize-screenshots.py"
COPY_JSON_PATH = REPO_IOS_DIR / "docs" / "aso" / "screenshot-copy.json"


def _load_module():
    spec = importlib.util.spec_from_file_location("asc_localize_screenshots", SCRIPT_PATH)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


class TestScreenshotCopyValidation(unittest.TestCase):
    def setUp(self) -> None:
        self.copy_data = MOD.load_copy_json(COPY_JSON_PATH)

    def test_official_asc_locale_count_is_39(self) -> None:
        self.assertEqual(len(MOD.OFFICIAL_ASC_LOCALES), 39)
        self.assertEqual(set(self.copy_data["locales"].keys()), MOD.OFFICIAL_ASC_LOCALES)

    def test_repo_copy_json_validates_cleanly(self) -> None:
        result = MOD.validate_copy_data(self.copy_data, wave="all", strict=True)
        self.assertTrue(result.ok, f"Unexpected validation errors: {result.errors}")
        self.assertEqual(result.checked_locales, 39)
        self.assertEqual(result.ready_locales, 39)
        self.assertEqual(result.pending_locales, 0)
        for code in MOD.OFFICIAL_ASC_LOCALES:
            self.assertEqual(self.copy_data["locales"][code]["status"], "ready")
            self.assertEqual(len(self.copy_data["locales"][code]["slides"]), 6)

    def test_wave1_strict_validation_passes(self) -> None:
        result = MOD.validate_copy_data(self.copy_data, wave="1", strict=True)
        self.assertTrue(result.ok, f"Wave 1 strict errors: {result.errors}")
        self.assertEqual(result.ready_locales, 8)
        self.assertEqual(result.pending_locales, 0)

    def test_strict_validation_rejects_pending_stub(self) -> None:
        broken = copy.deepcopy(self.copy_data)
        broken["locales"]["de-DE"]["status"] = "pending"
        non_strict = MOD.validate_copy_data(broken, wave="2", strict=False)
        self.assertTrue(non_strict.ok)
        self.assertEqual(non_strict.pending_locales, 1)
        strict = MOD.validate_copy_data(broken, wave="2", strict=True)
        self.assertFalse(strict.ok)
        self.assertTrue(any("strict mode requires 'ready'" in e for e in strict.errors))

    def test_invalid_locale_code_fails_validation(self) -> None:
        broken = copy.deepcopy(self.copy_data)
        broken["locales"]["zh-TW"] = copy.deepcopy(broken["locales"]["zh-Hant"])
        result = MOD.validate_copy_data(broken)
        self.assertFalse(result.ok)
        self.assertTrue(any("Invalid Apple ASC locale code: 'zh-TW'" in e for e in result.errors))

    def test_slide_count_out_of_bounds_fails(self) -> None:
        broken = copy.deepcopy(self.copy_data)
        broken["locales"]["en-US"]["slides"] = broken["locales"]["en-US"]["slides"] * 2  # 12 slides (> 10)
        result = MOD.validate_copy_data(broken, locales_filter=["en-US"])
        self.assertFalse(result.ok)
        self.assertTrue(any("outside Apple's 1-10 limit" in e for e in result.errors))

    def test_headline_budget_overflow_fails(self) -> None:
        broken = copy.deepcopy(self.copy_data)
        broken["locales"]["en-US"]["slides"][0]["headline"] = (
            "This headline is deliberately far too long for a 6.9 inch App Store screenshot frame"
        )
        result = MOD.validate_copy_data(broken, locales_filter=["en-US"])
        self.assertFalse(result.ok)
        self.assertTrue(any("exceeds budget" in e for e in result.errors))

    def test_cjk_subheadline_budget_overflow_fails(self) -> None:
        broken = copy.deepcopy(self.copy_data)
        broken["locales"]["zh-Hant"]["slides"][0]["subheadline"] = "這是一段故意超過四十二個字元限制的繁體中文副標題測試文字用來驗證驗證器會擋下來避免跑版重疊與裁切問題發生"
        result = MOD.validate_copy_data(broken, locales_filter=["zh-Hant"])
        self.assertFalse(result.ok)
        self.assertTrue(any("exceeds budget" in e for e in result.errors))

    def test_placeholder_marker_in_ready_locale_fails(self) -> None:
        broken = copy.deepcopy(self.copy_data)
        broken["locales"]["ja"]["slides"][1]["headline"] = "TODO: translate headline"
        result = MOD.validate_copy_data(broken, locales_filter=["ja"])
        self.assertFalse(result.ok)
        self.assertTrue(any("placeholder marker" in e for e in result.errors))


class TestScreenshotRenderingAndUploadManifest(unittest.TestCase):
    def test_device_spec_dimensions(self) -> None:
        self.assertEqual((MOD.DEVICE_SPECS["6.9"]["width"], MOD.DEVICE_SPECS["6.9"]["height"]), (1320, 2868))
        self.assertEqual((MOD.DEVICE_SPECS["6.9-alt"]["width"], MOD.DEVICE_SPECS["6.9-alt"]["height"]), (1290, 2796))
        self.assertEqual((MOD.DEVICE_SPECS["6.5"]["width"], MOD.DEVICE_SPECS["6.5"]["height"]), (1284, 2778))
        self.assertEqual(MOD.DEVICE_SPECS["6.9"]["asc_display_type"], "APP_IPHONE_67")
        self.assertEqual(MOD.DEVICE_SPECS["6.5"]["asc_display_type"], "APP_IPHONE_65")

    def test_placeholder_render_and_dry_run_upload_manifest_smoke(self) -> None:
        with tempfile.TemporaryDirectory(prefix="savvy-shots-test-") as tmp:
            out_dir = Path(tmp) / "rendered"
            manifest_path = Path(tmp) / "upload-manifest.json"

            # Render Latin + CJK (zh-Hant, ja, ko) across both 6.9" and 6.5"
            rc = MOD.main(
                [
                    "render",
                    "--copy",
                    str(COPY_JSON_PATH),
                    "--output-dir",
                    str(out_dir),
                    "--device",
                    "all",
                    "--locale",
                    "en-US,zh-Hant,ja,ko",
                    "--placeholder",
                    "--json",
                ]
            )
            self.assertEqual(rc, 0)

            expected_dims = {"6.9": (1320, 2868), "6.5": (1284, 2778)}
            for dev, dims in expected_dims.items():
                for loc in ("en-US", "zh-Hant", "ja", "ko"):
                    loc_dir = out_dir / dev / loc
                    pngs = sorted(loc_dir.glob("*.png"))
                    self.assertEqual(len(pngs), 6, f"Expected 6 PNGs in {loc_dir}")
                    # Verify real PNG dimensions and opaque RGB mode (Apple rejects alpha channels)
                    with Image.open(pngs[0]) as img:
                        self.assertEqual(img.format, "PNG")
                        self.assertEqual((img.width, img.height), dims)
                        self.assertEqual(img.mode, "RGB")

            # Build dry-run ASC v1 upload manifest
            rc_up = MOD.main(
                [
                    "upload",
                    "--input-dir",
                    str(out_dir),
                    "--app-id",
                    "6740000000",
                    "--version",
                    "1.0.1",
                    "--device",
                    "all",
                    "--locale",
                    "en-US,zh-Hant",
                    "--manifest-out",
                    str(manifest_path),
                ]
            )
            self.assertEqual(rc_up, 0)
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            self.assertEqual(manifest["mode"], "dry-run")
            self.assertEqual(manifest["errors"], [])
            self.assertEqual(manifest["totalSets"], 4)  # 2 devices x 2 locales
            self.assertEqual(manifest["totalScreenshots"], 24)  # 4 sets x 6 slides

            first_set = manifest["sets"][0]
            self.assertEqual(
                first_set["ensureSetRequest"]["endpoint"],
                "https://api.appstoreconnect.apple.com/v1/appScreenshotSets",
            )
            first_shot = first_set["screenshots"][0]
            self.assertEqual(len(first_shot["sourceFileChecksum"]), 32)
            self.assertGreater(first_shot["fileSize"], 10_000)
            self.assertEqual(
                first_shot["reserveRequest"]["body"]["data"]["attributes"]["fileSize"],
                first_shot["fileSize"],
            )
            self.assertTrue(
                first_shot["commitRequest"]["body"]["data"]["attributes"]["uploaded"]
            )

    def test_upload_rejects_wrong_dimensions_and_rgba(self) -> None:
        with tempfile.TemporaryDirectory(prefix="savvy-bad-shot-") as tmp:
            bad_dir = Path(tmp) / "6.9" / "en-US"
            bad_dir.mkdir(parents=True)
            # Wrong size AND RGBA alpha channel
            Image.new("RGBA", (800, 600), (255, 255, 255, 255)).save(bad_dir / "01-capture-anywhere.png")

            manifest = MOD.build_upload_manifest(
                input_dir=Path(tmp),
                app_id="6740000000",
                version_string="1.0.1",
                device_keys=["6.9"],
                locales_filter=["en-US"],
            )
            self.assertGreaterEqual(len(manifest["errors"]), 2)
            self.assertTrue(any("not valid for APP_IPHONE_67" in e for e in manifest["errors"]))
            self.assertTrue(any("rejects PNG alpha channels" in e for e in manifest["errors"]))

    def test_apply_without_confirm_is_blocked(self) -> None:
        with tempfile.TemporaryDirectory(prefix="savvy-safety-") as tmp:
            proc = subprocess.run(
                [
                    sys.executable,
                    str(SCRIPT_PATH),
                    "upload",
                    "--input-dir",
                    tmp,
                    "--apply",
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 2)
            self.assertIn("SAFETY BLOCK", proc.stderr)

    def test_cli_help_and_status_smoke(self) -> None:
        for subcmd in (["--help"], ["status", "--copy", str(COPY_JSON_PATH)], ["validate", "--copy", str(COPY_JSON_PATH)]):
            proc = subprocess.run(
                [sys.executable, str(SCRIPT_PATH), *subcmd],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, f"Subcommand {subcmd} failed: {proc.stderr}")

    def test_live_upload_replaces_existing_set_screenshots(self) -> None:
        with tempfile.TemporaryDirectory(prefix="savvy-live-mock-") as tmp:
            shot_dir = Path(tmp) / "6.9" / "en-US"
            shot_dir.mkdir(parents=True)
            key_file = Path(tmp) / "AuthKey_TEST.p8"
            key_file.write_text("DUMMY_KEY", encoding="utf-8")

            for name in ("01-capture-anywhere.png", "02-map-stamps.png"):
                Image.new("RGB", (1320, 2868), (255, 255, 255)).save(shot_dir / name)

            manifest = MOD.build_upload_manifest(
                input_dir=Path(tmp),
                app_id="6769216556",
                version_string="1.0.2",
                device_keys=["6.9"],
                locales_filter=["en-US"],
            )
            self.assertEqual(manifest["errors"], [])

            calls: list[tuple[str, str, dict | None]] = []
            next_shot_num = {"n": 0}
            set_shot_ids = ["old-shot-1", "old-shot-2"]

            def fake_asc_request(method: str, url: str, token: str, body: dict | None = None) -> dict:
                calls.append((method, url, body))
                if method == "GET" and "/appStoreVersionLocalizations?" in url:
                    return {"data": [{"id": "loc-en", "attributes": {"locale": "en-US"}}]}
                if method == "GET" and "/appStoreVersions?" in url:
                    return {
                        "data": [
                            {"id": "ver-live", "attributes": {"versionString": "1.0.1", "appStoreState": "READY_FOR_SALE"}},
                            {"id": "ver-edit", "attributes": {"versionString": "1.0.2", "appStoreState": "PREPARE_FOR_SUBMISSION"}},
                        ]
                    }
                if method == "GET" and "/appScreenshotSets?" in url:
                    return {"data": [{"id": "set-existing-67", "attributes": {"screenshotDisplayType": "APP_IPHONE_67"}}]}
                if method == "GET" and "/appScreenshotSets/set-existing-67/appScreenshots" in url:
                    # Simulate ASC returning newly uploaded shots out of order so step 5 triggers reorder PATCH.
                    returned = list(reversed(set_shot_ids)) if next_shot_num["n"] > 0 else list(set_shot_ids)
                    return {"data": [{"id": sid} for sid in returned]}
                if method == "DELETE" and "/v1/appScreenshots/old-shot-" in url:
                    deleted_id = url.rsplit("/", 1)[-1]
                    if deleted_id in set_shot_ids:
                        set_shot_ids.remove(deleted_id)
                    return {}
                if method == "POST" and url.endswith("/v1/appScreenshots"):
                    next_shot_num["n"] += 1
                    new_id = f"new-shot-{next_shot_num['n']}"
                    set_shot_ids.append(new_id)
                    return {
                        "data": {
                            "id": new_id,
                            "attributes": {"uploadOperations": []},
                        }
                    }
                if method == "PATCH":
                    return {"data": {}}
                raise AssertionError(f"Unexpected ASC call: {method} {url}")

            env = {
                "ASC_ISSUER_ID": "issuer-1",
                "ASC_KEY_ID": "KEY1234567",
                "ASC_PRIVATE_KEY_PATH": str(key_file),
            }
            with (
                mock.patch.dict(os.environ, env, clear=False),
                mock.patch.object(MOD, "_generate_asc_jwt", return_value="mock-jwt"),
                mock.patch.object(MOD, "_asc_request", side_effect=fake_asc_request),
                mock.patch.object(MOD, "_upload_binary_chunks", return_value=None) as mock_chunks,
            ):
                results = MOD.execute_live_upload(manifest)

            self.assertEqual(len(results), 1)
            self.assertEqual(results[0]["appScreenshotSetId"], "set-existing-67")
            self.assertEqual(results[0]["deletedExistingScreenshotIds"], ["old-shot-1", "old-shot-2"])
            self.assertEqual(results[0]["uploadedScreenshotIds"], ["new-shot-1", "new-shot-2"])
            self.assertEqual(mock_chunks.call_count, 2)

            # Verify DELETE happened before POST /v1/appScreenshots and reorder PATCH only includes new IDs
            methods_urls = [(m, u) for m, u, _ in calls]
            del_indices = [i for i, (m, u) in enumerate(methods_urls) if m == "DELETE"]
            post_indices = [i for i, (m, u) in enumerate(methods_urls) if m == "POST" and u.endswith("/v1/appScreenshots")]
            self.assertEqual(len(del_indices), 2)
            self.assertEqual(len(post_indices), 2)
            self.assertLess(max(del_indices), min(post_indices))
            reorder_call = [b for m, u, b in calls if m == "PATCH" and "/relationships/appScreenshots" in u]
            self.assertEqual(
                reorder_call[0],
                {"data": [{"type": "appScreenshots", "id": "new-shot-1"}, {"type": "appScreenshots", "id": "new-shot-2"}]},
            )

    def test_live_upload_refreshes_asc_jwt_before_expiry(self) -> None:
        with tempfile.TemporaryDirectory(prefix="savvy-jwt-refresh-") as tmp:
            root = Path(tmp)
            key_file = root / "AuthKey.p8"
            key_file.write_text("DUMMY", encoding="utf-8")
            img_path = root / "01.png"
            Image.new("RGB", (1320, 2868), (245, 245, 243)).save(img_path)

            manifest = {
                "appId": "6769216556",
                "version": "1.0.2",
                "sets": [
                    {
                        "locale": "en-US",
                        "device": "6.9",
                        "screenshotDisplayType": "APP_IPHONE_67",
                        "screenshots": [
                            {"order": 1, "fileName": "01.png", "filePath": str(img_path), "fileSize": img_path.stat().st_size, "sourceFileChecksum": "aaa"},
                            {"order": 2, "fileName": "02.png", "filePath": str(img_path), "fileSize": img_path.stat().st_size, "sourceFileChecksum": "bbb"},
                        ],
                    }
                ],
            }

            clock = {"now": 100.0}
            tokens_seen: list[str] = []
            next_shot = {"n": 0}
            issued = {"n": 0}

            def fake_jwt(*_args: object) -> str:
                issued["n"] += 1
                return f"jwt-{issued['n']}"

            def fake_asc_request(method: str, url: str, token: str, body: dict | None = None) -> dict:
                tokens_seen.append(token)
                if method == "GET" and "/appStoreVersions?" in url:
                    return {"data": [{"id": "ver-edit", "attributes": {"versionString": "1.0.2", "appStoreState": "PREPARE_FOR_SUBMISSION"}}]}
                if method == "GET" and "/appStoreVersionLocalizations?" in url:
                    return {"data": [{"id": "loc-en", "attributes": {"locale": "en-US"}}]}
                if method == "GET" and "/appScreenshotSets?" in url:
                    return {"data": []}
                if method == "POST" and url.endswith("/v1/appScreenshotSets"):
                    return {"data": {"id": "set-new"}}
                if method == "POST" and url.endswith("/v1/appScreenshots"):
                    next_shot["n"] += 1
                    if next_shot["n"] == 2:
                        clock["now"] += 601.0  # advance past 10m refresh threshold
                    return {"data": {"id": f"shot-{next_shot['n']}", "attributes": {"uploadOperations": []}}}
                if method == "PATCH":
                    return {"data": {}}
                if method == "GET" and "/appScreenshotSets/set-new/appScreenshots" in url:
                    return {"data": [{"id": "shot-1"}, {"id": "shot-2"}]}
                raise AssertionError(f"Unexpected ASC call: {method} {url}")

            env = {
                "ASC_ISSUER_ID": "issuer-1",
                "ASC_KEY_ID": "KEY1234567",
                "ASC_PRIVATE_KEY_PATH": str(key_file),
            }
            with (
                mock.patch.dict(os.environ, env, clear=False),
                mock.patch.object(MOD.time, "monotonic", side_effect=lambda: clock["now"]),
                mock.patch.object(MOD, "_generate_asc_jwt", side_effect=fake_jwt),
                mock.patch.object(MOD, "_asc_request", side_effect=fake_asc_request),
                mock.patch.object(MOD, "_upload_binary_chunks", return_value=None),
            ):
                MOD.execute_live_upload(manifest)

            self.assertEqual(issued["n"], 2)
            self.assertIn("jwt-1", tokens_seen)
            self.assertIn("jwt-2", tokens_seen)
            self.assertEqual(tokens_seen[-1], "jwt-2")

    def test_raw_dir_maps_39_locales_to_5_in_app_languages_and_renders_complex_scripts(self) -> None:
        with tempfile.TemporaryDirectory(prefix="savvy-raw-map-") as tmp:
            raw_dir = Path(tmp) / "raw"
            out_dir = Path(tmp) / "out"
            # Populate 5 native in-app language folders with distinct solid colors
            colors = {
                "en": (240, 240, 240),
                "zh-Hant": (235, 242, 248),
                "zh-Hans": (248, 238, 235),
                "ja": (238, 246, 238),
                "ko": (245, 238, 248),
            }
            for lang, rgb in colors.items():
                lang_dir = raw_dir / lang
                lang_dir.mkdir(parents=True)
                for slide in MOD.load_copy_json(COPY_JSON_PATH)["slideOrder"]:
                    Image.new("RGB", (1320, 2868), rgb).save(lang_dir / slide["rawFilename"])

            # Verify mapping for native CJK, English variants, and Wave 2/3 locales
            self.assertEqual(
                MOD.resolve_raw_capture(raw_dir, "zh-Hant", "01-capture-anywhere.png"),
                raw_dir / "zh-Hant" / "01-capture-anywhere.png",
            )
            self.assertEqual(
                MOD.resolve_raw_capture(raw_dir, "en-GB", "01-capture-anywhere.png"),
                raw_dir / "en" / "01-capture-anywhere.png",
            )
            self.assertEqual(
                MOD.resolve_raw_capture(raw_dir, "ar-SA", "01-capture-anywhere.png"),
                raw_dir / "en" / "01-capture-anywhere.png",
            )

            # Render RTL & complex scripts (ar-SA, he, hi, th) via --raw-dir without needing --wave all
            rc = MOD.main(
                [
                    "render",
                    "--copy",
                    str(COPY_JSON_PATH),
                    "--raw-dir",
                    str(raw_dir),
                    "--output-dir",
                    str(out_dir),
                    "--device",
                    "6.9",
                    "--locale",
                    "ar-SA,he,hi,th",
                ]
            )
            self.assertEqual(rc, 0)
            for loc in ("ar-SA", "he", "hi", "th"):
                pngs = sorted((out_dir / "6.9" / loc).glob("*.png"))
                self.assertEqual(len(pngs), 6)
                with Image.open(pngs[0]) as img:
                    self.assertEqual((img.width, img.height), (1320, 2868))
                    self.assertEqual(img.mode, "RGB")

    def test_live_upload_rejects_non_editable_requested_version(self) -> None:
        with tempfile.TemporaryDirectory(prefix="savvy-nonedit-") as tmp:
            key_file = Path(tmp) / "AuthKey_TEST.p8"
            key_file.write_text("DUMMY_KEY", encoding="utf-8")
            manifest = {
                "appId": "6769216556",
                "version": "1.0.1",
                "sets": [],
            }
            env = {
                "ASC_ISSUER_ID": "issuer-1",
                "ASC_KEY_ID": "KEY1234567",
                "ASC_PRIVATE_KEY_PATH": str(key_file),
            }
            with (
                mock.patch.dict(os.environ, env, clear=False),
                mock.patch.object(MOD, "_generate_asc_jwt", return_value="mock-jwt"),
                mock.patch.object(
                    MOD,
                    "_asc_request",
                    return_value={
                        "data": [
                            {"id": "ver-live", "attributes": {"versionString": "1.0.1", "appStoreState": "READY_FOR_SALE"}},
                        ]
                    },
                ),
            ):
                with self.assertRaises(RuntimeError) as ctx:
                    MOD.execute_live_upload(manifest)
            self.assertIn("non-editable state 'READY_FOR_SALE'", str(ctx.exception))


if __name__ == "__main__":
    unittest.main()
