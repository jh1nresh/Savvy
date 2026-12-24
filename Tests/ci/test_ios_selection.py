import importlib.util
import json
import os
import re
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("selection", ROOT / "scripts/select-ios-tests.py")
selection = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(selection)


class SelectionTests(unittest.TestCase):
    def test_docs_and_ci_tests_skip_macos_and_backend(self):
        plan = selection.select(["DESIGN.md", "docs/setup.md", "Tests/ci/test_agent_contracts.py"])
        self.assertEqual(plan["profile"], "non-ios")
        self.assertFalse(plan["run"])
        self.assertFalse(plan["units"])
        self.assertFalse(plan["ui"])
        self.assertFalse(plan["backend"])
        self.assertFalse(plan["save_contracts"])
        self.assertFalse(plan["evidence_rubric"])

    def test_backend_only_skips_macos_and_runs_backend(self):
        for path in ("backend/src/server.ts", "supabase/schema.sql", "supabase/migrations/20260815010000_places_provider_coordinates.sql"):
            plan = selection.select([path])
            self.assertEqual(plan["profile"], "non-ios", path)
            self.assertFalse(plan["run"], path)
            self.assertTrue(plan["backend"], path)
            self.assertFalse(plan["save_contracts"], path)
            self.assertFalse(plan["evidence_rubric"], path)

    def test_shared_contract_inputs_route_to_save_contracts(self):
        fixture_plan = selection.select(["fixtures/save-actions/example.json"])
        self.assertEqual(fixture_plan["profile"], "non-ios")
        self.assertFalse(fixture_plan["run"])
        self.assertTrue(fixture_plan["save_contracts"])

        vercel_plan = selection.select(["vercel.json"])
        self.assertEqual(vercel_plan["profile"], "non-ios")
        self.assertFalse(vercel_plan["run"])
        self.assertTrue(vercel_plan["save_contracts"])

        project_plan = selection.select(["project.yml"])
        self.assertEqual(project_plan["profile"], "full")
        self.assertTrue(project_plan["run"])
        self.assertTrue(project_plan["save_contracts"])

    def test_unit_test_only_runs_ios_units_without_ui(self):
        plan = selection.select(["Tests/SAVETests/LivePlanningSurfaceTests.swift"])
        self.assertEqual(plan["profile"], "unit")
        self.assertTrue(plan["run"])
        self.assertTrue(plan["units"])
        self.assertFalse(plan["ui"])
        self.assertEqual(plan["tests"], [])

    def test_live_map_and_onboarding_surfaces_scope_to_build_253_ui_suites(self):
        map_plan = selection.select(["Prototypes/DatePlanDemo/Main/LiveInteractiveMapSurface.swift"])
        self.assertEqual(map_plan["profile"], "live-map")
        self.assertEqual(map_plan["tests"], [selection.LIVE_PLANNING_UI])
        self.assertTrue(map_plan["units"])

        onboarding_plan = selection.select(["SAV-E/Views/Onboarding/OnboardingView.swift"])
        self.assertEqual(onboarding_plan["profile"], "onboarding")
        self.assertEqual(onboarding_plan["tests"], [selection.ONBOARDING_UI])

        both_plan = selection.select([
            "Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift",
            "SAV-E/Views/Onboarding/OnboardingInkCollectionWall.swift",
        ])
        self.assertEqual(both_plan["profile"], "live-map+onboarding")
        self.assertEqual(both_plan["tests"], selection.FULL)

    def test_saved_flow_regressions_are_in_a_selected_simulator_suite(self):
        path = "Tests/SAVEUITests/LivePlanningReviewUITests.swift"
        # This target has DEBUG on simulator, but not SAVVY_DATE_PLAN_PHONE_PREVIEW.
        source = (ROOT / path).read_text().split("#endif", 1)[0]
        classes = re.findall(r"^final class (\w+): SAVEUITestCase \{(.*?)^\}", source, re.M | re.S)
        for change in (path, "Prototypes/DatePlanDemo/Main/LivePlanningMapRoot.swift"):
            selected = selection.select([change])["tests"]
            reachable = {method for suite, body in classes if f"SAVEUITests/{suite}" in selected
                         for method in re.findall(r"^\s*func (test\w+)\(", body, re.M)}
            required = {
                "testSavedPickOpensMapWithHonestHoursAndActions",
                "testUnavailableSharedListsReturnToPersonalSavesAndCapture",
                "testPlaceVisitControlsLightGalleryAndPersist",
                "testPlaceVisitControlsAtAccessibilitySize",
            }
            self.assertFalse(required - reachable, f"{change} misses {sorted(required - reachable)}")

    def test_ci_workflow_edit_runs_all_gates(self):
        plan = selection.select([".github/workflows/ci.yml"])
        self.assertEqual(plan["profile"], "full")
        self.assertTrue(plan["run"])
        self.assertTrue(plan["units"])
        self.assertTrue(plan["ui"])
        self.assertTrue(plan["backend"])
        self.assertTrue(plan["save_contracts"])
        self.assertTrue(plan["evidence_rubric"])

    def test_unknown_or_shared_ios_paths_fail_closed_to_full_ios(self):
        for path in ("SAV-E/App/SaveApp.swift", "SAV-E/Models/Place.swift", "project.yml", "unknown.json"):
            plan = selection.select([path])
            self.assertEqual(plan["profile"], "full", path)
            self.assertTrue(plan["run"], path)
            self.assertEqual(plan["tests"], selection.FULL, path)

    def test_cli_fails_closed_on_invalid_base_sha(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            outputs = root / "outputs"
            summary = root / "summary"
            env = dict(
                os.environ,
                GITHUB_EVENT_NAME="pull_request",
                PR_BASE_SHA="not-a-sha",
                GITHUB_OUTPUT=str(outputs),
                GITHUB_STEP_SUMMARY=str(summary),
            )
            subprocess.run(
                ["python3", str(ROOT / "scripts/select-ios-tests.py"), "--output-dir", str(root)],
                cwd=ROOT,
                env=env,
                check=True,
                capture_output=True,
            )
            plan = json.loads((root / "ios-test-selection.json").read_text())
            self.assertEqual(plan["profile"], "full")
            self.assertTrue(plan["run"])
            self.assertTrue(plan["backend"])
            self.assertEqual(plan["tests"], selection.FULL)
            self.assertIn("run=true", outputs.read_text())
            self.assertIn("backend=true", outputs.read_text())

    def test_non_pr_runs_always_execute_full_coverage(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            env = dict(os.environ, GITHUB_EVENT_NAME="push", GITHUB_REF="refs/heads/main")
            env.pop("GITHUB_OUTPUT", None)
            env.pop("GITHUB_STEP_SUMMARY", None)
            subprocess.run(
                ["python3", str(ROOT / "scripts/select-ios-tests.py"), "--output-dir", str(root)],
                cwd=ROOT,
                env=env,
                check=True,
                capture_output=True,
            )
            plan = json.loads((root / "ios-test-selection.json").read_text())
            self.assertEqual(plan["profile"], "full")
            self.assertTrue(plan["run"])
            self.assertTrue(plan["backend"])
            self.assertTrue(plan["save_contracts"])
            self.assertTrue(plan["evidence_rubric"])


if __name__ == "__main__":
    unittest.main()
