"""Regression tests for catalog extension and publication of offline examples."""
from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import drel_offline_packages as packages
import drel_reference as reference


class CatalogTests(unittest.TestCase):
    def setUp(self):
        self.copy = json.loads(reference.COPY.read_bytes())
        self.swift = [row["swift"] for row in json.loads(reference.CATALOG.read_bytes())["interfaces"]]
        self.mirror = json.loads((reference.SITE / "lab/v1/preconditions.json").read_bytes())

    def test_new_action_needs_host_and_localization_but_no_html_edits(self):
        entry = dict(self.swift[0], id="newAction", symbol="newAction",
                     usage="await window.BarkBridge.callNative('newAction', {});")
        self.swift.append(entry)
        self.mirror["interfaces"].append(dict(id=entry["id"], name=entry["name"], preconditions=[]))
        with self.assertRaisesRegex(ValueError, "bridge.json.*newAction"):
            reference.assemble(self.swift, self.copy, self.mirror)
        self.copy["interfaces"]["newAction"] = self.copy["interfaces"][self.swift[0]["id"]]
        with self.assertRaisesRegex(ValueError, "Store action list.*newAction"):
            reference.assemble(self.swift, self.copy, self.mirror)
        expected = reference.native_actions() | {"newAction"}
        with patch.object(reference, "native_actions", return_value=expected):
            result = reference.assemble(self.swift, self.copy, self.mirror)
        for path, options in [
            (reference.SITE / "docs/bridge/index.html", {}),
            (reference.SITE / "docs/zh/index.html", {"chinese": True}),
            (reference.ROOT / "skills/drel-app-development/SKILL.md", {"markdown": True}),
        ]:
            self.assertIn("newAction", reference.render_actions(path.read_text(), result, **options))

    def test_drift_in_field_and_example_metadata(self):
        self.swift[0]["parameters"].append({"name": "extra"})
        with self.assertRaisesRegex(ValueError, "English descriptions.*extra"):
            reference.assemble(self.swift, self.copy, self.mirror)
        self.swift[0]["parameters"].pop()
        self.swift[0]["examples"][0]["path"] = "/missing.html"
        with self.assertRaisesRegex(ValueError, "missing SDK Lab example"):
            reference.assemble(self.swift, self.copy, self.mirror)

    def test_manifest_scope_is_derived_from_framework(self):
        def cases(_, signature):
            if "controlledAction" in signature:
                return [('"share"', 'return .share'), ('"clipboard"', 'return .clipboard')]
            return [(".share", "return false"), (".clipboard", "return true")]

        table = {"share": {"access": "appSession"}, "clipboard": {"access": "always"}}
        reference.check_scopes(table, Path("/fixture"), cases)
        table["share"]["access"] = "always"
        with self.assertRaisesRegex(ValueError, "share: expected appSession"):
            reference.check_scopes(table, Path("/fixture"), cases)

    def test_stale_build_without_swiftc_fails(self):
        with patch.object(reference.shutil, "which", return_value=None):
            with self.assertRaisesRegex(ValueError, "swiftc"):
                reference.swift_catalog("changed")


class OfflineTests(unittest.TestCase):
    def setUp(self):
        packages.BUILD.mkdir(exist_ok=True)
        temp = tempfile.TemporaryDirectory(dir=packages.BUILD)
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def test_invalid_stage_and_symlink_never_replace_user_files(self):
        target = self.root / "keep"
        target.mkdir()
        marker = target / "data"
        marker.write_text("preserve")
        alias = self.root / "alias"
        alias.symlink_to(target, target_is_directory=True)
        for path in [packages.BUILD, packages.ROOT, alias, alias / "sub", self.root / ".." / "keep"]:
            with self.subTest(path=path), self.assertRaises(ValueError):
                packages.validate_stage(path)
        self.assertEqual(marker.read_text(), "preserve")

    def test_failed_build_preserves_previous_snapshot(self):
        stage = self.root / "stage"
        stage.mkdir()
        (stage / "index.html").write_text("preserve")
        with patch.object(packages, "build_example", side_effect=ValueError("missing asset")):
            with self.assertRaisesRegex(ValueError, "missing asset"):
                packages.build(stage, "offline")
        self.assertEqual((stage / "index.html").read_text(), "preserve")

    def test_cumulative_snapshots_and_reproducible_archives(self):
        stage = self.root / "stage"
        previous = {}
        for n, example in enumerate(packages.EXAMPLES, start=1):
            packages.build(stage, example.slug)
            index = json.loads((stage / "docs/offline/examples.json").read_bytes())["examples"]
            self.assertEqual([item["slug"] for item in index], [ex.slug for ex in packages.EXAMPLES[:n]])
            for item in index:
                content = (stage / "test" / item["slug"] / item["archive"]).read_bytes()
                self.assertEqual(content, previous.setdefault(item["slug"], content))


if __name__ == "__main__":
    unittest.main()
