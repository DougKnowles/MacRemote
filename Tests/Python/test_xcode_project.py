"""Checks the XcodeGen project against the package and the build scripts.

Runs without Xcode, xcodegen, or PyYAML. It checks files, plist keys, and
the resource-staging script. It does not compile or sign the app.
"""

from __future__ import annotations

import os
import plistlib
import re
import subprocess
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
PROJECT = ROOT / "project.yml"
PACKAGE = ROOT / "Package.swift"
STAGE = ROOT / "script" / "stage_xcode_resources.sh"
BUILD = ROOT / "script" / "build_and_run.sh"
PACKAGE_RELEASE = ROOT / "script" / "package_release.sh"
INFO = ROOT / "Xcode" / "Info.plist"
XCCONFIG = ROOT / "Xcode" / "Config" / "Project.xcconfig"
SIGNING_EXAMPLE = ROOT / "Xcode" / "Config" / "Signing.local.xcconfig.example"
GITIGNORE = ROOT / ".gitignore"

UPSTREAM_TEAM = "4W35M4UN6R"
PERSONAL_TEAM = "3C84LKEGJN"

# Files the build reads. A team ID here would ship in the generated project.
UNSIGNED_SOURCES = (
    PROJECT,
    XCCONFIG,
    INFO,
    STAGE,
    ROOT / "Xcode" / "BundleModule.swift",
    ROOT / "Xcode" / "AppMainStub.swift",
    ROOT / "Xcode" / "MacRemoteMain.c",
)


def heredoc(script: str, name: str) -> str:
    marker = f"<<{name}"
    start = script.index(marker) + len(marker)
    body = script[start:]
    end = body.index(f"\n{name}\n")
    return body[:end]


def plist_keys(xml: str) -> list[str]:
    return re.findall(r"<key>([^<]+)</key>", xml)


def usage_strings(xml: str) -> dict[str, str]:
    pairs = re.findall(
        r"<key>(NS\w+UsageDescription)</key>\s*<string>([^<]*)</string>",
        xml,
    )
    return dict(pairs)


class XcodeProjectContractTests(unittest.TestCase):
    def test_generator_inputs_exist(self) -> None:
        for path in (
            PROJECT,
            PACKAGE,
            STAGE,
            INFO,
            XCCONFIG,
            SIGNING_EXAMPLE,
            ROOT / "docs" / "XCODE.md",
            ROOT / "Xcode" / "BundleModule.swift",
            ROOT / "Xcode" / "AppMainStub.swift",
            ROOT / "Xcode" / "MacRemoteMain.c",
        ):
            self.assertTrue(path.is_file(), path)
        self.assertTrue(os.access(STAGE, os.X_OK), "stage script must be executable")

    def test_package_excludes_xcode_project_files(self) -> None:
        manifest = PACKAGE.read_text()
        exclude = manifest.split("exclude:", 1)[1].split("sources:", 1)[0]
        self.assertIn('"project.yml"', exclude)
        self.assertIn('"Xcode"', exclude)
        sources = manifest.split("sources:", 1)[1].split("resources:", 1)[0]
        self.assertNotIn("Xcode", sources)

    def test_generated_project_and_local_signing_are_gitignored(self) -> None:
        ignored = GITIGNORE.read_text()
        self.assertIn("MacRemote.xcodeproj/", ignored)
        self.assertIn("Xcode/Config/Signing.local.xcconfig", ignored)
        self.assertFalse((ROOT / "Xcode" / "Config" / "Signing.local.xcconfig").exists())

    def test_shared_config_does_not_select_a_team(self) -> None:
        for path in UNSIGNED_SOURCES:
            text = path.read_text()
            self.assertNotIn(UPSTREAM_TEAM, text, path)
            self.assertNotIn(PERSONAL_TEAM, text, path)
        example = SIGNING_EXAMPLE.read_text()
        self.assertNotIn(UPSTREAM_TEAM, example)
        self.assertIn(f"DEVELOPMENT_TEAM = {PERSONAL_TEAM}", example)
        self.assertNotIn("?=", example)
        config = XCCONFIG.read_text()
        include = '#include? "Signing.local.xcconfig"'
        self.assertIn(include, config)
        self.assertIn("CODE_SIGN_STYLE = Automatic", config)
        self.assertIn("MACREMOTE_BUNDLE_IDENTIFIER = com.macstories.MacRemote", config)
        self.assertIn("MARKETING_VERSION = 1.3.1", config)
        self.assertIn("CURRENT_PROJECT_VERSION = 1", config)
        assignments = [
            line
            for line in config.splitlines()
            if line.strip() and not line.lstrip().startswith("//") and not line.lstrip().startswith("#")
        ]
        include_at = config.index(include)
        for line in assignments:
            self.assertLess(config.index(line), include_at, line)
        self.assertTrue(config.rstrip().endswith(include))
        for path in (ROOT / "Xcode").rglob("*"):
            if path.suffix not in {".xcconfig", ".example"} and not path.name.endswith(".xcconfig.example"):
                continue
            for line in path.read_text().splitlines():
                stripped = line.strip()
                if not stripped or stripped.startswith("//"):
                    continue
                self.assertNotIn("?=", line, path)
                self.assertNotIn("+=", line, path)
                self.assertNotIn(":=", line, path)
        self.assertNotIn("?=", PROJECT.read_text())

    def test_project_paths_exist(self) -> None:
        spec = PROJECT.read_text()
        paths = re.findall(r"(?:^|\s)path:\s*(\S+)\s*$", spec, re.MULTILINE)
        self.assertGreaterEqual(len(paths), 8)
        for relative in paths:
            self.assertTrue((ROOT / relative).exists(), relative)
        for source in ("App", "Models", "Services", "Stores", "Support", "Views"):
            self.assertIn(f"path: {source}\n", spec)
        self.assertIn('excludes:\n          - "Fixtures/**"', spec)
        self.assertIn('/bin/bash "${SRCROOT}/script/stage_xcode_resources.sh"', spec)
        self.assertEqual(spec.count('/bin/bash "${SRCROOT}/script/stage_xcode_resources.sh"'), 2)
        self.assertIn("entry-point-function-name", spec)
        self.assertIn("MacRemote_main", spec)
        self.assertIn("-force_load", spec)
        self.assertIn("link: false", spec)
        self.assertIn("ENABLE_APP_SANDBOX: NO", spec)
        self.assertNotIn("com.apple.security.app-sandbox", spec)
        self.assertNotIn("4W35M4UN6R", spec)
        self.assertIn('SWIFT_VERSION: "6.0"', spec)
        self.assertIn('MACOSX_DEPLOYMENT_TARGET: "26.0"', spec)
        self.assertIn("SWIFT_APPROACHABLE_CONCURRENCY: NO", spec)
        self.assertIn("TEST_HOST:", spec)

    def test_info_plist_covers_both_build_scripts(self) -> None:
        xcode_plist = plistlib.loads(INFO.read_bytes())
        for script in (BUILD, PACKAGE_RELEASE):
            xml = heredoc(script.read_text(), "PLIST")
            for key in plist_keys(xml):
                self.assertIn(key, xcode_plist, f"{script.name} key {key}")
            for key, value in usage_strings(xml).items():
                self.assertEqual(xcode_plist[key], value, key)
        self.assertEqual(xcode_plist["CFBundleName"], "MacRemote")
        self.assertEqual(xcode_plist["CFBundleIconName"], "AppIcon")
        self.assertEqual(xcode_plist["CFBundleIconFile"], "AppIcon")
        self.assertEqual(xcode_plist["CFBundlePackageType"], "APPL")
        self.assertEqual(xcode_plist["NSPrincipalClass"], "NSApplication")
        self.assertEqual(
            xcode_plist["LSApplicationCategoryType"],
            "public.app-category.utilities",
        )
        self.assertIs(xcode_plist["NSHighResolutionCapable"], True)
        self.assertEqual(xcode_plist["CFBundleIdentifier"], "$(PRODUCT_BUNDLE_IDENTIFIER)")
        self.assertEqual(
            xcode_plist["LSMinimumSystemVersion"],
            "$(MACOSX_DEPLOYMENT_TARGET)",
        )

    def test_stage_script_matches_release_resources(self) -> None:
        syntax = subprocess.run(
            ["bash", "-n", str(STAGE)],
            cwd=ROOT,
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(syntax.returncode, 0, syntax.stderr)

        listed = subprocess.run(
            [
                "bash",
                "-c",
                'source "$1"; printf "%s\\n" "${LOOSE_RESOURCES[@]}"',
                "bash",
                str(STAGE),
            ],
            cwd=ROOT,
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(listed.returncode, 0, listed.stderr)
        loose = [line for line in listed.stdout.splitlines() if line]

        def root_from(env: dict[str, str]) -> subprocess.CompletedProcess[str]:
            return subprocess.run(
                [
                    "bash",
                    "-c",
                    'source "$1"; printf "%s" "$ROOT"',
                    "bash",
                    str(STAGE),
                ],
                cwd=ROOT,
                text=True,
                capture_output=True,
                check=False,
                env=env,
            )

        from_checkout = root_from({k: v for k, v in os.environ.items() if k != "SRCROOT"})
        self.assertEqual(from_checkout.returncode, 0, from_checkout.stderr)
        self.assertEqual(Path(from_checkout.stdout).resolve(), ROOT.resolve())
        from_srcroot = root_from({**os.environ, "SRCROOT": str(ROOT)})
        self.assertEqual(from_srcroot.returncode, 0, from_srcroot.stderr)
        self.assertEqual(Path(from_srcroot.stdout).resolve(), ROOT.resolve())
        ignored_srcroot = root_from({**os.environ, "SRCROOT": "/tmp/not-the-macremote-checkout"})
        self.assertEqual(ignored_srcroot.returncode, 0, ignored_srcroot.stderr)
        self.assertEqual(Path(ignored_srcroot.stdout).resolve(), ROOT.resolve())
        stage_code = "\n".join(
            line for line in STAGE.read_text().splitlines() if not line.lstrip().startswith("#")
        )
        self.assertIn("SRCROOT", stage_code)
        self.assertIn('"$ROOT/Shaders/default.metallib"', stage_code)
        self.assertNotIn(".build/", stage_code)
        self.assertNotIn("DerivedData", stage_code)
        release = PACKAGE_RELEASE.read_text()
        loop = release.split("for resource in", 1)[1].split("do", 1)[0]
        expected = re.findall(r"\b[\w.]+\b", loop)
        expected = [name for name in expected if "." in name]
        self.assertEqual(loose, expected)
        for name in loose:
            self.assertTrue((ROOT / "Resources" / name).is_file(), name)
            self.assertGreater((ROOT / "Resources" / name).stat().st_size, 0, name)
        self.assertGreater((ROOT / "LICENSE").stat().st_size, 0)

        text = STAGE.read_text()
        for relative in (
            "Shaders/default.metallib",
            "Widget/MacRemoteWidget.html",
            "Resources/ConnectedAppIcons",
            "Resources/Skills",
        ):
            self.assertIn(relative, text)
            self.assertTrue((ROOT / relative).exists(), relative)
        for staged in (
            "Skills/macremote/SKILL.md",
            "ConnectedAppIcons/MANIFEST.json",
            "ConnectedAppIcons/THIRD-PARTY-NOTICES.md",
        ):
            self.assertIn(staged, text)
        self.assertTrue((ROOT / "Resources/Skills/macremote/SKILL.md").is_file())
        self.assertTrue((ROOT / "Resources/ConnectedAppIcons/MANIFEST.json").is_file())
        self.assertTrue((ROOT / "Resources/ConnectedAppIcons/THIRD-PARTY-NOTICES.md").is_file())
        for forbidden in ("AppIcon.icon", "Widget/test"):
            self.assertNotIn(f'copy_required "$ROOT/{forbidden}"', text)
        code = "\n".join(
            line for line in text.splitlines() if not line.lstrip().startswith("#")
        )
        self.assertIn("refusing to stage the managed helper", code)
        self.assertNotIn("cloudflared/", code)
        self.assertNotIn("CloudflaredHelper", code)

    def test_doc_names_the_generate_command_and_local_team(self) -> None:
        doc = (ROOT / "docs" / "XCODE.md").read_text()
        self.assertIn("brew install xcodegen && xcodegen generate", doc)
        self.assertIn(PERSONAL_TEAM, doc)
        self.assertNotIn(UPSTREAM_TEAM, doc)
        app = PROJECT.read_text().split("\n  MacRemote:\n", 1)[1].split("\n  MacRemoteTests:\n", 1)[0]
        self.assertNotIn("path: App", app)
        self.assertIn("AppMainStub.swift", app)
        self.assertIn("MacRemoteMain.c", app)

    def test_xcode_entry_point_calls_renamed_main(self) -> None:
        source = (ROOT / "Xcode" / "MacRemoteMain.c").read_text()
        self.assertIn("MacRemote_main(argc, argv)", source)
        accessor = (ROOT / "Xcode" / "BundleModule.swift").read_text()
        self.assertIn("MacRemote_MacRemote.bundle", accessor)
        self.assertIn("resourceURL", accessor)
        self.assertIn("BundleToken: NSObject", accessor)


if __name__ == "__main__":
    unittest.main()
