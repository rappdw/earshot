"""Tests for apple_config.py. Synthetic trees and dicts only: no network, no sleeps."""
import json
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import apple_config as ac

HERE = Path(__file__).resolve().parent

PROJECT_YML = """name: Earshot
targets:
  EarshotiOS:
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios
        CODE_SIGN_ENTITLEMENTS: iOS/Support/EarshotiOS.entitlements
  EarshotShare:
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios.share
        CODE_SIGN_ENTITLEMENTS: iOS/Support/EarshotShare.entitlements
  EarshotMac:
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac
        CODE_SIGN_ENTITLEMENTS: macOS/Support/EarshotMac.entitlements
"""
XCCONFIG = ('EARSHOT_BUNDLE_ID_PREFIX = com.example\nDEVELOPMENT_TEAM =\n'
            '#include? "local.xcconfig"\n')
EXAMPLE = "EARSHOT_BUNDLE_ID_PREFIX = com.example\nDEVELOPMENT_TEAM = ABCDE12345\n"
MAC_KEYS = sorted(ac.ALLOWED_ENTITLEMENTS["macOS"])
MAC_GROUP = ac.APP_ID_PREFIX + "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac"
MAC_BUNDLE = "com.example.earshot.mac"
IOS_KEYCHAIN_GROUP = ac.APP_ID_PREFIX + "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios"
IOS_APP_GROUP = "group.$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios"


def mac_source() -> dict:
    data = {k: True for k in MAC_KEYS}
    data[ac.KEYCHAIN_GROUPS] = [MAC_GROUP]
    return data


def ios_source() -> dict:
    return {ac.KEYCHAIN_GROUPS: [IOS_KEYCHAIN_GROUP], ac.APP_GROUPS: [IOS_APP_GROUP]}


def manifest(reasons):
    return {
        "NSPrivacyTracking": False,
        "NSPrivacyTrackingDomains": [],
        "NSPrivacyCollectedDataTypes": [],
        "NSPrivacyAccessedAPITypes": [{
            "NSPrivacyAccessedAPIType": ac.FILE_TIMESTAMP,
            "NSPrivacyAccessedAPITypeReasons": list(reasons),
        }],
    }


def put(path: Path, text: str):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def put_plist(path: Path, data: dict):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("wb") as f:
        plistlib.dump(data, f)


def share_info(rule) -> dict:
    attributes = {} if rule is None else {"NSExtensionActivationRule": rule}
    return {"EarshotAppGroup": IOS_APP_GROUP, "NSExtension": {"NSExtensionAttributes": attributes}}


def make_tree(tmp) -> Path:
    root = Path(tmp)
    apps = root / "apps"
    put(apps / "project.yml", PROJECT_YML)
    put(apps / "Earshot.xcconfig", XCCONFIG)
    put(apps / "local.xcconfig.example", EXAMPLE)
    put_plist(apps / ac.ENTITLEMENT_FILES["iOS"], ios_source())
    put_plist(apps / ac.ENTITLEMENT_FILES["iOSShare"], ios_source())
    put_plist(apps / ac.ENTITLEMENT_FILES["macOS"], mac_source())
    put_plist(apps / ac.MANIFESTS["iOS"], manifest(["C617.1"]))
    put_plist(apps / ac.MANIFESTS["iOSShare"], manifest(["C617.1"]))
    put_plist(apps / ac.MANIFESTS["macOS"], manifest(["C617.1", "3B52.1"]))
    put_plist(apps / "iOS/Support/Info.plist", {"ITSAppUsesNonExemptEncryption": False})
    put_plist(apps / ac.SHARE_INFO_PLIST, share_info(ac.SHARE_ACTIVATION_RULE))
    put(apps / "Shared/Sources/A.swift", "import Foundation\n")
    put(apps / "EarshotCore/Sources/EarshotCore/B.swift", "import Foundation\n")
    return root


class TreeTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = make_tree(self._tmp.name)
        self.apps = self.root / "apps"

    def problems(self):
        return ac.check_tree(self.root, use_git=False)

    def assertProblem(self, *needles):
        found = self.problems()
        self.assertTrue(
            any(all(n in p for n in needles) for p in found),
            f"no problem mentioning {needles}: {found}")

    def ios_entitlements(self, platform, mutate):
        path = self.apps / ac.ENTITLEMENT_FILES[platform]
        with path.open("rb") as f:
            data = plistlib.load(f)
        mutate(data)
        put_plist(path, data)

    def mac_entitlements(self, mutate):
        path = self.apps / ac.ENTITLEMENT_FILES["macOS"]
        with path.open("rb") as f:
            data = plistlib.load(f)
        mutate(data)
        put_plist(path, data)

    def manifest_edit(self, platform, mutate):
        path = self.apps / ac.MANIFESTS[platform]
        with path.open("rb") as f:
            data = plistlib.load(f)
        mutate(data)
        put_plist(path, data)

    def append(self, rel, text):
        p = self.apps / rel
        p.write_text(p.read_text() + text)

    def test_valid_tree_passes(self):
        self.assertEqual(self.problems(), [])

    def share_rule(self, rule, extra=None):
        data = share_info(rule)
        data["NSExtension"]["NSExtensionAttributes"].update(extra or {})
        put_plist(self.apps / ac.SHARE_INFO_PLIST, data)

    def test_committed_rule_matches_the_pin(self):
        with (ac.ROOT / "apps" / ac.SHARE_INFO_PLIST).open("rb") as f:
            info = plistlib.load(f)
        rule = info["NSExtension"]["NSExtensionAttributes"]["NSExtensionActivationRule"]
        self.assertEqual(rule, ac.SHARE_ACTIVATION_RULE)
        self.assertNotIn("TRUEPREDICATE", rule)

    def test_share_rule_changed_fails(self):
        self.share_rule(ac.SHARE_ACTIVATION_RULE.replace("== 1", "== 2", 1))
        self.assertProblem(ac.SHARE_INFO_PLIST, "not the committed rule")

    def test_share_rule_dictionary_fails(self):
        self.share_rule({"NSExtensionActivationSupportsWebURLWithMaxCount": 1})
        self.assertProblem(ac.SHARE_INFO_PLIST, "not a predicate string")

    def test_share_rule_truepredicate_fails(self):
        self.share_rule("TRUEPREDICATE")
        self.assertProblem(ac.SHARE_INFO_PLIST, "TRUEPREDICATE")

    def test_share_rule_missing_fails(self):
        self.share_rule(None)
        self.assertProblem(ac.SHARE_INFO_PLIST, "NSExtensionActivationRule")

    def test_share_rule_extra_attribute_fails(self):
        self.share_rule(ac.SHARE_ACTIVATION_RULE, {"NSExtensionActivationDictionaryVersion": 2})
        self.assertProblem(ac.SHARE_INFO_PLIST, "only NSExtensionActivationRule")

    def test_share_info_missing_fails(self):
        (self.apps / ac.SHARE_INFO_PLIST).unlink()
        self.assertProblem(ac.SHARE_INFO_PLIST, "missing")

    def group_problem(self, value):
        self.mac_entitlements(lambda d: d.__setitem__(ac.KEYCHAIN_GROUPS, value))
        self.assertProblem(ac.KEYCHAIN_GROUPS, "EarshotMac.entitlements")

    def test_mac_keychain_group_passes(self):
        self.assertEqual(self.problems(), [])

    def test_mac_keychain_group_wrong_value_fails(self):
        self.group_problem([ac.APP_ID_PREFIX + "com.example.other"])

    def test_mac_keychain_group_wildcard_fails(self):
        self.group_problem([ac.APP_ID_PREFIX + "*"])

    def test_mac_keychain_group_second_value_fails(self):
        self.group_problem([MAC_GROUP, ac.APP_ID_PREFIX + "com.example.shared"])

    def test_mac_keychain_group_not_a_list_fails(self):
        self.group_problem(MAC_GROUP)

    def test_mac_keychain_group_empty_list_fails(self):
        self.group_problem([])

    def test_mac_keychain_group_true_fails(self):
        self.group_problem(True)

    def test_mac_keychain_group_without_prefix_fails(self):
        self.group_problem(["$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac"])

    def test_ios_groups_pass(self):
        self.assertEqual(self.problems(), [])

    def test_ios_keychain_group_wrong_value_fails(self):
        for platform, file in (("iOS", "EarshotiOS.entitlements"), ("iOSShare", "EarshotShare.entitlements")):
            with self.subTest(platform):
                self.ios_entitlements(platform, lambda d: d.__setitem__(
                    ac.KEYCHAIN_GROUPS, [ac.APP_ID_PREFIX + "com.example.other"]))
                self.assertProblem(ac.KEYCHAIN_GROUPS, file, "the iPhone app's group")
                self.ios_entitlements(platform, lambda d: d.__setitem__(ac.KEYCHAIN_GROUPS, [IOS_KEYCHAIN_GROUP]))
                self.assertEqual(self.problems(), [])

    def test_ios_keychain_group_missing_fails(self):
        self.ios_entitlements("iOS", lambda d: d.pop(ac.KEYCHAIN_GROUPS))
        self.assertProblem(ac.KEYCHAIN_GROUPS, "is missing", "EarshotiOS.entitlements")

    def test_ios_app_group_wrong_value_fails(self):
        for value in (["group.com.example.other"], ["group.*"], IOS_APP_GROUP, [], True,
                      [IOS_KEYCHAIN_GROUP], ["$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios"]):
            with self.subTest(value=value):
                self.ios_entitlements("iOS", lambda d: d.__setitem__(ac.APP_GROUPS, value))
                self.assertProblem(ac.APP_GROUPS, "EarshotiOS.entitlements", "the iPhone app's group")
                self.ios_entitlements("iOS", lambda d: d.__setitem__(ac.APP_GROUPS, [IOS_APP_GROUP]))

    def test_ios_app_group_missing_fails(self):
        self.ios_entitlements("iOS", lambda d: d.pop(ac.APP_GROUPS))
        self.assertProblem(ac.APP_GROUPS, "is missing", "EarshotiOS.entitlements")

    def test_ios_app_group_second_value_fails(self):
        self.ios_entitlements("iOS", lambda d: d.__setitem__(
            ac.APP_GROUPS, [IOS_APP_GROUP, "group.com.example.shared"]))
        self.assertProblem(ac.APP_GROUPS, "EarshotiOS.entitlements")

    def test_ios_keychain_group_second_value_fails(self):
        self.ios_entitlements("iOS", lambda d: d.__setitem__(
            ac.KEYCHAIN_GROUPS, [IOS_KEYCHAIN_GROUP, ac.APP_ID_PREFIX + "com.example.shared"]))
        self.assertProblem(ac.KEYCHAIN_GROUPS, "EarshotiOS.entitlements")

    def test_share_groups_must_match_the_app(self):
        self.ios_entitlements("iOSShare", lambda d: d.__setitem__(ac.APP_GROUPS, ["group.com.example.share"]))
        self.assertProblem(ac.APP_GROUPS, "EarshotShare.entitlements")
        self.ios_entitlements("iOSShare", lambda d: d.__setitem__(ac.APP_GROUPS, [IOS_APP_GROUP]))
        # the extension's own app id is not the app's group
        self.ios_entitlements("iOSShare", lambda d: d.__setitem__(
            ac.KEYCHAIN_GROUPS, [ac.APP_ID_PREFIX + "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios.share"]))
        self.assertProblem(ac.KEYCHAIN_GROUPS, "EarshotShare.entitlements")

    def test_share_missing_group_fails(self):
        self.ios_entitlements("iOSShare", lambda d: d.pop(ac.APP_GROUPS))
        self.assertProblem(ac.APP_GROUPS, "is missing", "EarshotShare.entitlements")

    def test_share_extra_entitlement_fails(self):
        self.ios_entitlements("iOSShare", lambda d: d.update({"com.apple.security.network.client": True}))
        self.assertProblem("EarshotShare.entitlements", "network.client", "not allowed")
        self.ios_entitlements("iOSShare", lambda d: d.pop("com.apple.security.network.client"))
        self.ios_entitlements("iOSShare", lambda d: d.update({"aps-environment": "production"}))
        self.assertProblem("EarshotShare.entitlements", "aps-environment")

    def test_ios_extra_entitlement_fails(self):
        self.ios_entitlements("iOS", lambda d: d.update({"com.apple.developer.associated-domains": ["x"]}))
        self.assertProblem("EarshotiOS.entitlements", "associated-domains")

    def test_share_entitlements_not_wired_fails(self):
        text = "\n".join(l for l in PROJECT_YML.splitlines() if "EarshotShare.entitlements" not in l)
        put(self.apps / "project.yml", text + "\n")
        self.assertProblem("CODE_SIGN_ENTITLEMENTS", "EarshotShare.entitlements")

    def test_missing_share_entitlements_fails(self):
        (self.apps / ac.ENTITLEMENT_FILES["iOSShare"]).unlink()
        self.assertProblem("EarshotShare.entitlements", "missing")

    def test_ios_groups_follow_project_yml(self):
        put(self.apps / "project.yml", PROJECT_YML.replace(
            "earshot.ios\n", "earshot.phone\n"))
        self.assertProblem(ac.KEYCHAIN_GROUPS, "EarshotiOS.entitlements")
        self.assertProblem(ac.APP_GROUPS, "EarshotShare.entitlements")
        for platform in ("iOS", "iOSShare"):
            self.ios_entitlements(platform, lambda d: d.update({
                ac.KEYCHAIN_GROUPS: [ac.APP_ID_PREFIX + "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.phone"],
                ac.APP_GROUPS: ["group.$(EARSHOT_BUNDLE_ID_PREFIX).earshot.phone"]}))
        self.assertEqual(self.problems(), [])

    def test_ios_bundle_id_missing_fails(self):
        text = "\n".join(l for l in PROJECT_YML.splitlines() if not l.endswith(").earshot.ios"))
        put(self.apps / "project.yml", text + "\n")
        self.assertProblem("cannot find EarshotiOS's PRODUCT_BUNDLE_IDENTIFIER")

    def test_mac_keychain_group_follows_project_yml(self):
        put(self.apps / "project.yml", PROJECT_YML.replace(
            "earshot.mac\n", "earshot.desk\n"))
        self.assertProblem(ac.KEYCHAIN_GROUPS, "EarshotMac.entitlements")
        self.mac_entitlements(lambda d: d.__setitem__(
            ac.KEYCHAIN_GROUPS, [ac.APP_ID_PREFIX + "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.desk"]))
        self.assertEqual(self.problems(), [])

    def test_mac_without_keychain_group_fails(self):
        self.mac_entitlements(lambda d: d.pop(ac.KEYCHAIN_GROUPS))
        self.assertProblem(ac.KEYCHAIN_GROUPS, "missing", "EarshotMac.entitlements")

    def test_mac_bundle_id_missing_fails(self):
        text = "\n".join(l for l in PROJECT_YML.splitlines()
                         if "earshot.mac" not in l)
        put(self.apps / "project.yml", text + "\n")
        self.assertProblem("cannot find EarshotMac's PRODUCT_BUNDLE_IDENTIFIER")

    def test_repository_tree_passes(self):
        self.assertEqual(ac.check_tree(ac.ROOT), [])

    def test_icloud_entitlement_fails(self):
        self.mac_entitlements(lambda d: d.update({"com.apple.developer.icloud-services": ["CloudKit"]}))
        self.assertProblem("EarshotMac.entitlements")

    def test_ubiquity_entitlement_fails(self):
        put_plist(self.apps / ac.ENTITLEMENT_FILES["iOS"],
                  {"com.apple.developer.ubiquity-kvstore-identifier": "x"})
        self.assertProblem("EarshotiOS.entitlements", "ubiquity")

    def test_cloudkit_in_project_yml_fails(self):
        self.append("project.yml", "# CloudKit\n")
        self.assertProblem("project.yml")

    def test_icloud_in_xcconfig_fails(self):
        self.append("Earshot.xcconfig", "// iCloud\n")
        self.assertProblem("Earshot.xcconfig")

    def test_ubiquitous_container_in_info_plist_fails(self):
        put_plist(self.apps / "iOS/Support/Info.plist", {"NSUbiquitousContainers": {}})
        self.assertProblem("iOS/Support/Info.plist")

    def test_cloudkit_import_fails(self):
        put(self.apps / "Shared/Sources/A.swift", "import CloudKit\n")
        self.assertProblem("A.swift")

    def test_ubiquity_api_in_core_fails(self):
        put(self.apps / "EarshotCore/Sources/EarshotCore/B.swift",
            "let s = NSUbiquitousKeyValueStore.default\n")
        self.assertProblem("B.swift")

    def test_unlisted_entitlement_fails(self):
        self.mac_entitlements(lambda d: d.update({"com.apple.security.files.downloads.read-write": True}))
        self.assertProblem("files.downloads.read-write")

    def test_entitlement_false_value_fails(self):
        self.mac_entitlements(lambda d: d.update({"com.apple.security.network.client": False}))
        self.assertProblem("network.client", "true")

    def test_ios_entitlement_fails(self):
        self.ios_entitlements("iOS", lambda d: d.update({"com.apple.security.network.client": True}))
        self.assertProblem("EarshotiOS.entitlements", "network.client")

    def test_mac_without_sandbox_fails(self):
        self.mac_entitlements(lambda d: d.pop("com.apple.security.app-sandbox"))
        self.assertProblem("app-sandbox")

    def test_extra_entitlements_file_fails(self):
        put_plist(self.apps / "Shared/Extra.entitlements", {})
        self.assertProblem("Extra.entitlements")

    def test_entitlements_not_wired_fails(self):
        text = "\n".join(l for l in PROJECT_YML.splitlines() if "EarshotMac.entitlements" not in l)
        put(self.apps / "project.yml", text + "\n")
        self.assertProblem("CODE_SIGN_ENTITLEMENTS", "EarshotMac.entitlements")

    def test_sandbox_build_setting_fails(self):
        self.append("project.yml", "        ENABLE_APP_SANDBOX: YES\n")
        self.assertProblem("project.yml", "ENABLE_APP_SANDBOX")

    def test_xcodegen_entitlements_key_fails(self):
        self.append("project.yml", "    entitlements:\n      path: x\n")
        self.assertProblem("project.yml", "entitlements:")

    def test_missing_manifest_fails(self):
        (self.apps / ac.MANIFESTS["macOS"]).unlink()
        self.assertProblem("macOS/App/PrivacyInfo.xcprivacy", "missing")

    def test_tracking_true_fails(self):
        self.manifest_edit("iOS", lambda d: d.update({"NSPrivacyTracking": True}))
        self.assertProblem("iOS/App/PrivacyInfo.xcprivacy", "NSPrivacyTracking")

    def test_collected_data_fails(self):
        self.manifest_edit("macOS", lambda d: d.update({"NSPrivacyCollectedDataTypes": [{"x": 1}]}))
        self.assertProblem("macOS/App/PrivacyInfo.xcprivacy", "NSPrivacyCollectedDataTypes")

    def test_tracking_domain_fails(self):
        self.manifest_edit("iOS", lambda d: d.update({"NSPrivacyTrackingDomains": ["a.example.invalid"]}))
        self.assertProblem("iOS/App/PrivacyInfo.xcprivacy", "NSPrivacyTrackingDomains")

    def test_missing_tracking_key_fails(self):
        self.manifest_edit("iOS", lambda d: d.pop("NSPrivacyTracking"))
        self.assertProblem("iOS/App/PrivacyInfo.xcprivacy", "NSPrivacyTracking")

    def test_share_manifest_missing_fails(self):
        (self.apps / ac.MANIFESTS["iOSShare"]).unlink()
        self.assertProblem("iOS/Share/PrivacyInfo.xcprivacy", "missing")

    def test_share_manifest_wrong_reasons_fails(self):
        self.manifest_edit("iOSShare", lambda d: d["NSPrivacyAccessedAPITypes"][0][
            "NSPrivacyAccessedAPITypeReasons"].append("3B52.1"))
        self.assertProblem("iOS/Share/PrivacyInfo.xcprivacy", "reasons")

    def test_share_manifest_tracking_fails(self):
        self.manifest_edit("iOSShare", lambda d: d.update({"NSPrivacyTracking": True}))
        self.assertProblem("iOS/Share/PrivacyInfo.xcprivacy", "NSPrivacyTracking")

    def test_second_share_manifest_fails(self):
        put_plist(self.apps / "iOS/Share/Other/PrivacyInfo.xcprivacy", manifest(["C617.1"]))
        self.assertProblem("unexpected privacy manifest")

    def test_icloud_in_share_info_plist_fails(self):
        put_plist(self.apps / "iOS/Support/EarshotShare-Info.plist",
                  {"EarshotAppGroup": IOS_APP_GROUP, "NSUbiquitousContainers": {}})
        self.assertProblem("iOS/Support/EarshotShare-Info.plist", "forbidden service name")

    def test_wrong_timestamp_reasons_fails(self):
        self.manifest_edit("iOS", lambda d: d["NSPrivacyAccessedAPITypes"][0][
            "NSPrivacyAccessedAPITypeReasons"].append("3B52.1"))
        self.assertProblem("iOS/App/PrivacyInfo.xcprivacy", "reasons")

    def test_team_in_project_yml_fails(self):
        self.append("project.yml", "        DEVELOPMENT_TEAM: ABCDE12345\n")
        self.assertProblem("project.yml", "team")

    def test_literal_bundle_id_fails(self):
        put(self.apps / "project.yml", PROJECT_YML.replace(
            "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios", "com.example.earshot.ios"))
        self.assertProblem("project.yml", "bundle id")

    def test_include_not_last_fails(self):
        self.append("Earshot.xcconfig", "OTHER = 1\n")
        self.assertProblem("Earshot.xcconfig", "include")

    def test_example_missing_key_fails(self):
        put(self.apps / "local.xcconfig.example", "EARSHOT_BUNDLE_ID_PREFIX = com.example\n")
        self.assertProblem("local.xcconfig.example", "DEVELOPMENT_TEAM")

    @unittest.skipUnless(shutil.which("git"), "git not installed")
    def test_unignored_generated_project_fails(self):
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        put(self.root / ".gitignore", "")
        found = ac.check_tree(self.root, use_git=True)
        self.assertTrue(any("apps/Earshot.xcodeproj/project.pbxproj" in p for p in found), found)


class SwiftScanTests(unittest.TestCase):
    """Rules over the Swift sources: direct logging and synchronizable Keychain items."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = make_tree(self._tmp.name)
        self.apps = self.root / "apps"

    def problems(self):
        return ac.check_tree(self.root, use_git=False)

    def swift(self, rel, text):
        put(self.apps / rel, text)
        return self.problems()

    def refused(self, rel, text, label):
        found = self.swift(rel, text)
        self.assertTrue(any(label in p and rel in p for p in found), f"{label} not reported: {found}")

    def allowed(self, rel, text):
        self.assertEqual(self.swift(rel, text), [])


class LoggingTests(SwiftScanTests):
    LABEL = "direct logging"

    def test_print_in_mac_is_refused(self):
        self.refused("macOS/App/A.swift", 'func f() { print("x") }\n', self.LABEL)

    def test_nslog_in_shared_is_refused(self):
        self.refused("Shared/Sources/A.swift", 'NSLog("x")\n', self.LABEL)

    def test_os_log_is_refused(self):
        self.refused("iOS/App/A.swift", 'os_log("x")\n', self.LABEL)

    def test_logger_is_refused(self):
        self.refused("macOS/App/A.swift",
                     'let l = Logger(subsystem: "s", category: "c")\n', self.LABEL)

    def test_logger_in_core_is_refused(self):
        self.refused("EarshotCore/Sources/EarshotCore/B.swift", 'debugPrint (1)\n', self.LABEL)

    def test_oslogsink_may_use_logger(self):
        self.allowed("Shared/Sources/OSLogSink.swift",
                     'let l = Logger(subsystem: "s", category: "c")\n')

    def test_other_shared_file_named_oslogsink_is_not_exempt(self):
        self.refused("macOS/App/OSLogSink.swift", 'let l = Logger(subsystem: "s", category: "c")\n',
                     self.LABEL)

    def test_applogger_and_fingerprint_are_allowed(self):
        self.allowed("Shared/Sources/A.swift",
                     'let l = AppLogger(category: "c", sink: s)\nlet f = fingerprint(x)\n'
                     'AppLogger.app("capture").info("x")\n')

    def test_repository_tree_has_no_direct_logging(self):
        found = ac.check_tree(ac.ROOT)
        self.assertEqual([p for p in found if self.LABEL in p], [])


class SynchronizableTests(SwiftScanTests):
    LABEL = "forbidden API"
    PATH = "Shared/Sources/K.swift"

    def test_dictionary_literal_true_is_refused(self):
        self.refused(self.PATH, "let q = [kSecAttrSynchronizable: true]\n", self.LABEL)

    def test_as_string_literal_true_is_refused(self):
        self.refused(self.PATH, "let q: [String: Any] = [kSecAttrSynchronizable as String: true]\n", self.LABEL)

    def test_subscript_assignment_true_is_refused(self):
        self.refused(self.PATH, "q[kSecAttrSynchronizable as String] = true\n", self.LABEL)

    def test_subscript_assignment_cf_boolean_is_refused(self):
        self.refused(self.PATH, "q[kSecAttrSynchronizable as String] = kCFBooleanTrue\n", self.LABEL)

    def test_any_is_refused(self):
        self.refused(self.PATH, "q[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny\n", self.LABEL)

    def test_false_is_allowed(self):
        self.allowed(self.PATH, "let q = [kSecAttrSynchronizable as String: false]\n"
                     "q[kSecAttrSynchronizable as String] = false\n")

    def test_read_back_comparison_is_allowed(self):
        self.allowed(self.PATH, "let ok = query[kSecAttrSynchronizable as String] as? Bool == false\n")


class DebugOnlyTests(SwiftScanTests):
    LABEL = "debug-only symbol outside #if DEBUG"
    MAC = "macOS/App/Spike.swift"

    def test_symbol_inside_if_debug_is_allowed(self):
        self.allowed(self.MAC, "#if DEBUG\nstruct CaptureSpikeView {}\n#endif\n")

    def test_symbol_outside_if_debug_is_refused(self):
        self.refused(self.MAC, "struct CaptureSpikeView {}\n", self.LABEL)

    def test_symbol_after_endif_is_refused(self):
        self.refused(self.MAC, "#if DEBUG\n#endif\nlet t = TestTonePlayer()\n", self.LABEL)

    def test_symbol_in_else_branch_is_refused(self):
        self.refused(self.MAC, "#if DEBUG\n#else\nlet m = CaptureSpikeModel()\n#endif\n", self.LABEL)

    def test_not_debug_condition_is_refused(self):
        self.refused(self.MAC, "#if !DEBUG\nlet m = CaptureSpikeModel()\n#endif\n", self.LABEL)

    def test_debug_and_os_condition_is_allowed(self):
        self.allowed(self.MAC, "#if os(macOS) && DEBUG\nlet m = CaptureSpikeModel()\n#endif\n")

    def test_debug_or_condition_is_refused(self):
        self.refused(self.MAC, "#if DEBUG || os(iOS)\nlet m = CaptureSpikeModel()\n#endif\n", self.LABEL)

    def test_nested_if_inside_debug_is_allowed(self):
        self.allowed(self.MAC, "#if DEBUG\n#if os(macOS)\nlet m = CaptureSpikeModel()\n#endif\n"
                     "let n = TestTonePlayer()\n#endif\n")

    def test_window_id_string_outside_debug_is_refused(self):
        self.refused(self.MAC, 'let id = "capture-spike"\n', self.LABEL)

    def test_debug_command_menu_outside_debug_is_refused(self):
        self.refused(self.MAC, 'CommandMenu("Debug") { }\n', self.LABEL)

    def test_shared_sources_are_scanned(self):
        self.refused("Shared/Sources/S.swift", "let b = OpenCaptureSpikeButton()\n", self.LABEL)

    def test_tests_folder_is_not_scanned(self):
        self.allowed("macOS/Tests/X.swift", "let b = CaptureSpikeView()\n")

    def test_anchor_without_symbols_is_refused(self):
        found = self.swift("macOS/App/EarshotMacApp.swift", "import SwiftUI\n")
        self.assertTrue(any("no debug-only symbol found" in p for p in found), found)

    def test_anchor_with_symbols_inside_debug_is_allowed(self):
        self.allowed("macOS/App/EarshotMacApp.swift",
                     "#if DEBUG\nWindow(\"x\", id: \"capture-spike\") { }\n#endif\n")

    def test_repository_has_no_debug_only_problems(self):
        self.assertEqual(ac.check_debug_only(ac.ROOT), [])


class DebugMarkerTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.dir = Path(self._tmp.name) / "MacOS"

    def binary(self, rel, marker):
        path = self.dir / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"\x00\x01junk" + (ac.DEBUG_BINARY_MARKER if marker else b"other") + b"\x00")

    def test_present_found_passes(self):
        self.binary("EarshotMac", True)
        self.assertEqual(ac.debug_marker_problems(self.dir, "present"), [])

    def test_present_missing_fails(self):
        self.binary("EarshotMac", False)
        found = ac.debug_marker_problems(self.dir, "present")
        self.assertTrue(any("not found" in p for p in found), found)

    def test_absent_missing_passes(self):
        self.binary("EarshotMac", False)
        self.assertEqual(ac.debug_marker_problems(self.dir, "absent"), [])

    def test_absent_found_fails(self):
        self.binary("EarshotMac", True)
        found = ac.debug_marker_problems(self.dir, "absent")
        self.assertTrue(any("found (Release" in p for p in found), found)

    def test_marker_in_nested_file_is_found(self):
        self.binary("EarshotMac", False)
        self.binary("lib/EarshotMac.debug.dylib", True)
        self.assertEqual(ac.debug_marker_problems(self.dir, "present"), [])
        self.assertNotEqual(ac.debug_marker_problems(self.dir, "absent"), [])

    def test_empty_or_missing_directory_fails(self):
        self.assertTrue(any("missing or holds no files" in p
                            for p in ac.debug_marker_problems(self.dir, "absent")))
        self.dir.mkdir()
        self.assertTrue(any("missing or holds no files" in p
                            for p in ac.debug_marker_problems(self.dir, "absent")))

    def test_cli_requires_expect(self):
        self.binary("EarshotMac", True)
        run = lambda *a: subprocess.run([sys.executable, "-I", str(HERE / "apple_config.py"), *a],
                                        capture_output=True, text=True).returncode
        self.assertEqual(run("--debug-marker", str(self.dir)), 2)
        self.assertEqual(run("--debug-marker", str(self.dir), "--expect", "present"), 0)
        self.assertEqual(run("--debug-marker", str(self.dir), "--expect", "absent"), 1)


class BundleIdTests(unittest.TestCase):
    def test_finds_mac_not_tests_target(self):
        text = (HERE.parent / "project.yml").read_text(encoding="utf-8")
        self.assertEqual(ac.target_bundle_id(text, "EarshotMac"),
                         "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac")
        self.assertEqual(ac.target_bundle_id(text, "EarshotMacTests"),
                         "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac.tests")

    def test_block_without_key_does_not_read_next_target(self):
        text = PROJECT_YML.replace(
            "        PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac\n", "")
        text += ("  EarshotMacTests:\n    settings:\n      base:\n"
                 "        PRODUCT_BUNDLE_IDENTIFIER: $(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac.tests\n")
        self.assertIsNone(ac.target_bundle_id(text, "EarshotMac"))
        self.assertEqual(ac.target_bundle_id(text, "EarshotMacTests"),
                         "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.mac.tests")

    def test_finds_the_iphone_app_not_its_extension(self):
        text = (HERE.parent / "project.yml").read_text(encoding="utf-8")
        self.assertEqual(ac.target_bundle_id(text, "EarshotiOS"), "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios")
        self.assertEqual(ac.target_bundle_id(text, "EarshotShare"), "$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios.share")
        self.assertEqual(ac.ios_groups(text), ("$(AppIdentifierPrefix)$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios",
                                               "group.$(EARSHOT_BUNDLE_ID_PREFIX).earshot.ios"))

    def test_missing_target_is_none(self):
        self.assertIsNone(ac.target_bundle_id(PROJECT_YML, "Nope"))
        self.assertIsNone(ac.mac_keychain_group("name: x\n"))
        self.assertIsNone(ac.ios_groups("name: x\n"))


class SignedTests(unittest.TestCase):
    TEAM = "ABCDE12345"

    def source(self):
        return mac_source()

    def signed(self, group=MAC_BUNDLE):
        data = {k: True for k in MAC_KEYS}
        data[ac.KEYCHAIN_GROUPS] = [group]
        return data

    def compare(self, signed, source=None, bundle_id=MAC_BUNDLE):
        return ac.compare_signed(signed, source or self.source(), bundle_id)

    def assertFails(self, problems, *needles):
        self.assertTrue(any(all(n in p for n in needles) for p in problems), problems)

    def test_signed_matches_source(self):
        self.assertEqual(self.compare(self.signed()), [])

    def test_signed_ignores_get_task_allow(self):
        signed = self.signed()
        signed["com.apple.security.get-task-allow"] = True
        self.assertEqual(self.compare(signed), [])

    def test_signed_extra_key_fails(self):
        signed = self.signed()
        signed["com.apple.security.files.downloads.read-write"] = True
        self.assertFails(self.compare(signed), "downloads.read-write")

    def test_signed_missing_key_fails(self):
        signed = self.signed()
        del signed["com.apple.security.device.audio-input"]
        self.assertFails(self.compare(signed), "audio-input")

    def test_signed_without_sandbox_fails(self):
        source = self.source()
        del source[ac.SANDBOX]
        signed = self.signed()
        del signed[ac.SANDBOX]
        self.assertFails(self.compare(signed, source), "sandbox")

    def test_signed_group_without_team_passes(self):
        self.assertEqual(self.compare(self.signed(MAC_BUNDLE)), [])

    def test_signed_group_with_team_passes(self):
        self.assertEqual(self.compare(self.signed(f"{self.TEAM}.{MAC_BUNDLE}")), [])

    def test_signed_group_unexpanded_fails(self):
        self.assertFails(self.compare(self.signed(MAC_GROUP)), ac.KEYCHAIN_GROUPS)

    def test_signed_group_wildcard_fails(self):
        self.assertFails(self.compare(self.signed(f"{self.TEAM}.*")), ac.KEYCHAIN_GROUPS)

    def test_signed_group_other_bundle_fails(self):
        self.assertFails(self.compare(self.signed(f"{self.TEAM}.com.example.other")),
                         ac.KEYCHAIN_GROUPS)

    def test_signed_group_bad_team_fails(self):
        for team in ("abcde12345.", "ABCDE1234.", "ABCDE12345.."):
            with self.subTest(team=team):
                self.assertFails(self.compare(self.signed(team + MAC_BUNDLE)), ac.KEYCHAIN_GROUPS)

    def test_signed_group_second_value_fails(self):
        signed = self.signed()
        signed[ac.KEYCHAIN_GROUPS].append(f"{self.TEAM}.com.example.shared")
        self.assertFails(self.compare(signed), ac.KEYCHAIN_GROUPS)

    def test_signed_group_missing_fails(self):
        signed = self.signed()
        del signed[ac.KEYCHAIN_GROUPS]
        self.assertFails(self.compare(signed), "lack", ac.KEYCHAIN_GROUPS)

    def test_signed_group_needs_bundle_id(self):
        self.assertFails(self.compare(self.signed(), bundle_id=None), "--bundle-id")

    def test_signed_group_empty_bundle_id_fails(self):
        for bundle_id in ("", "  "):
            for group in ("*", f"{self.TEAM}.*"):
                with self.subTest(bundle_id=bundle_id, group=group):
                    self.assertFails(self.compare(self.signed(group), bundle_id=bundle_id),
                                     ac.KEYCHAIN_GROUPS, "bundle id")

    def test_signed_group_not_in_source_fails(self):
        source = {k: True for k in MAC_KEYS}
        self.assertFails(self.compare(self.signed(), source), "extra key", ac.KEYCHAIN_GROUPS)

    def team_signed(self):
        group = f"{self.TEAM}.{MAC_BUNDLE}"
        signed = self.signed(group)
        signed[ac.SIGNED_APP_ID] = group
        signed[ac.SIGNED_TEAM_ID] = self.TEAM
        return signed

    def test_signed_app_id_matching_group_passes(self):
        self.assertEqual(self.compare(self.team_signed()), [])

    def test_signed_app_id_mismatch_fails(self):
        signed = self.team_signed()
        signed[ac.SIGNED_APP_ID] = f"{self.TEAM}.com.example.other"
        self.assertFails(self.compare(signed), ac.SIGNED_APP_ID)
        signed = self.team_signed()
        signed[ac.SIGNED_TEAM_ID] = "ZZZZZ12345"
        self.assertFails(self.compare(signed), ac.SIGNED_TEAM_ID)

    def test_signed_app_id_without_team_fails(self):
        signed = self.signed()
        signed[ac.SIGNED_APP_ID] = MAC_BUNDLE
        self.assertFails(self.compare(signed), ac.SIGNED_APP_ID)


def sim(name, udid, available=True):
    return {"name": name, "udid": udid, "isAvailable": available, "state": "Shutdown"}


RT = "com.apple.CoreSimulator.SimRuntime."


class PickTests(unittest.TestCase):
    def test_pick_latest_ios_runtime(self):
        data = {"devices": {
            RT + "iOS-26-2": [sim("iPhone 17", "OLD")],
            RT + "iOS-26-5": [sim("iPhone 17 Pro", "B"), sim("iPhone 17", "A")],
        }}
        self.assertEqual(ac.pick_simulator(data), "A")

    def test_pick_skips_unavailable_and_ipad(self):
        data = {"devices": {
            RT + "iOS-26-2": [sim("iPhone 17", "GOOD")],
            RT + "iOS-26-5": [sim("iPad Pro", "PAD"), sim("iPhone 17", "GONE", False)],
        }}
        self.assertEqual(ac.pick_simulator(data), "GOOD")

    def test_pick_ignores_old_and_other_platforms(self):
        data = {"devices": {
            RT + "iOS-18-0": [sim("iPhone 16", "X")],
            RT + "watchOS-26-0": [sim("iPhone-like", "Y")],
        }}
        with self.assertRaises(ValueError):
            ac.pick_simulator(data)


class StripTests(unittest.TestCase):
    def test_strip_removes_only_keychain_group(self):
        src = mac_source()
        src["x.example"] = ["a", 1]
        src["com.apple.security.network.client"] = False
        copy, problems = ac.without_keychain_group(src)
        self.assertEqual(problems, [])
        expected = {k: v for k, v in src.items() if k != ac.KEYCHAIN_GROUPS}
        self.assertEqual(copy, expected)
        self.assertNotIn(ac.KEYCHAIN_GROUPS, copy)

    def test_strip_does_not_modify_source(self):
        src = mac_source()
        ac.without_keychain_group(src)
        self.assertEqual(src, mac_source())

    def test_strip_without_group_is_identity(self):
        src = {k: True for k in MAC_KEYS}
        copy, problems = ac.without_keychain_group(src)
        self.assertEqual((copy, problems), (src, []))

    def test_strip_refuses_without_sandbox(self):
        for change in ("missing", False, "YES"):
            src = mac_source()
            if change == "missing":
                del src[ac.SANDBOX]
            else:
                src[ac.SANDBOX] = change
            _, problems = ac.without_keychain_group(src)
            self.assertEqual(len(problems), 1, change)
            self.assertIn("app-sandbox", problems[0])

    def test_repository_entitlements_strip(self):
        path = ac.ROOT / "apps/macOS/Support/EarshotMac.entitlements"
        with path.open("rb") as f:
            real = plistlib.load(f)
        copy, problems = ac.without_keychain_group(real)
        self.assertEqual(problems, [])
        self.assertEqual(set(copy), set(ac.ALLOWED_ENTITLEMENTS["macOS"]))
        self.assertTrue(all(v is True for v in copy.values()))

    def copy(self):
        return ac.without_keychain_group(mac_source())[0]

    def signed(self, **extra):
        data = {k: True for k in MAC_KEYS}
        data.update(extra)
        return data

    def test_copy_matches_signed_without_group(self):
        self.assertEqual(ac.compare_signed(self.signed(), self.copy(), MAC_BUNDLE), [])
        self.assertEqual(ac.compare_signed(
            self.signed(**{"com.apple.security.get-task-allow": True}),
            self.copy(), MAC_BUNDLE), [])

    def test_copy_rejects_signed_group(self):
        got = ac.compare_signed(self.signed(**{ac.KEYCHAIN_GROUPS: [MAC_BUNDLE]}),
                                self.copy(), MAC_BUNDLE)
        self.assertTrue(any("extra key keychain-access-groups" in p for p in got), got)

    def test_copy_rejects_missing_sandbox(self):
        signed = self.signed()
        del signed[ac.SANDBOX]
        got = ac.compare_signed(signed, self.copy(), MAC_BUNDLE)
        self.assertTrue(any("lack" in p and "app-sandbox" in p for p in got), got)
        self.assertTrue(any("sandbox" in p and "lack" not in p for p in got), got)

    def test_copy_rejects_extra_key(self):
        got = ac.compare_signed(
            self.signed(**{"com.apple.security.files.downloads.read-write": True}),
            self.copy(), MAC_BUNDLE)
        self.assertTrue(any("extra key" in p and "downloads" in p for p in got), got)

    def test_copy_rejects_changed_value(self):
        got = ac.compare_signed(
            self.signed(**{"com.apple.security.network.client": False}),
            self.copy(), MAC_BUNDLE)
        self.assertTrue(any("network.client" in p for p in got), got)

    def test_copy_rejects_application_identifier(self):
        got = ac.compare_signed(
            self.signed(**{ac.SIGNED_APP_ID: "ABCDE12345." + MAC_BUNDLE}),
            self.copy(), MAC_BUNDLE)
        self.assertTrue(any("extra" in p for p in got), got)


class CliTests(unittest.TestCase):
    def run_cli(self, *args):
        return subprocess.run([sys.executable, "-I", str(HERE / "apple_config.py"), *args],
                              capture_output=True, text=True)

    def test_cli_check_manifest_exit_codes(self):
        with tempfile.TemporaryDirectory() as tmp:
            good = Path(tmp) / "good.xcprivacy"
            bad = Path(tmp) / "bad.xcprivacy"
            put_plist(good, manifest(["C617.1"]))
            tracking = manifest(["C617.1"])
            tracking["NSPrivacyTracking"] = True
            put_plist(bad, tracking)
            self.assertEqual(self.run_cli("--check-manifest", str(good), "--platform", "iOS").returncode, 0)
            self.assertEqual(self.run_cli("--check-manifest", str(bad), "--platform", "iOS").returncode, 1)

    def test_cli_signed_bundle_id(self):
        with tempfile.TemporaryDirectory() as tmp:
            signed = Path(tmp) / "signed.plist"
            source = Path(tmp) / "source.plist"
            data = {k: True for k in MAC_KEYS}
            data[ac.KEYCHAIN_GROUPS] = [MAC_BUNDLE]
            put_plist(signed, data)
            put_plist(source, mac_source())
            base = ["--signed-entitlements", str(signed), "--source", str(source)]
            self.assertEqual(self.run_cli(*base, "--bundle-id", MAC_BUNDLE).returncode, 0)
            self.assertEqual(self.run_cli(*base, "--bundle-id", "com.example.other").returncode, 1)
            self.assertEqual(self.run_cli(*base, "--bundle-id", "").returncode, 2)
            good = Path(tmp) / "good.xcprivacy"
            put_plist(good, manifest(["C617.1"]))
            self.assertEqual(self.run_cli("--check-manifest", str(good), "--platform", "iOS",
                                          "--bundle-id", MAC_BUNDLE).returncode, 2)

    def test_cli_strip_writes_copy(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "src.entitlements"
            out = Path(tmp) / "out.entitlements"
            put_plist(src, mac_source())
            before = src.read_bytes()
            r = self.run_cli("--strip-keychain-group", str(src), "--out", str(out))
            self.assertEqual((r.returncode, r.stdout, r.stderr), (0, "", ""))
            with out.open("rb") as f:
                self.assertEqual(plistlib.load(f), ac.without_keychain_group(mac_source())[0])
            self.assertEqual(src.read_bytes(), before)

    def test_cli_strip_refuses_without_sandbox(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "src.entitlements"
            out = Path(tmp) / "out.entitlements"
            data = mac_source()
            del data[ac.SANDBOX]
            put_plist(src, data)
            r = self.run_cli("--strip-keychain-group", str(src), "--out", str(out))
            self.assertEqual(r.returncode, 1)
            self.assertIn("app-sandbox", r.stderr)
            self.assertFalse(out.exists())

    def test_cli_strip_unreadable_source(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "src.entitlements"
            out = Path(tmp) / "out.entitlements"
            src.write_text("not a plist")
            r = self.run_cli("--strip-keychain-group", str(src), "--out", str(out))
            self.assertEqual(r.returncode, 1)
            self.assertFalse(out.exists())

    def test_cli_strip_usage(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "src.entitlements"
            put_plist(src, mac_source())
            self.assertEqual(self.run_cli("--strip-keychain-group", str(src)).returncode, 2)
            good = Path(tmp) / "good.xcprivacy"
            put_plist(good, manifest(["C617.1"]))
            self.assertEqual(self.run_cli("--check-manifest", str(good), "--platform", "iOS",
                                          "--out", str(Path(tmp) / "o")).returncode, 2)
            self.assertEqual(self.run_cli("--strip-keychain-group", str(src), "--check",
                                          "--out", str(Path(tmp) / "o")).returncode, 2)
            inside = ac.ROOT / "apps" / "zz-test-strip.entitlements"
            try:
                r = self.run_cli("--strip-keychain-group", str(src), "--out", str(inside))
                self.assertEqual(r.returncode, 2)
                self.assertFalse(inside.exists())
            finally:
                if inside.exists():
                    inside.unlink()

    def test_cli_strip_then_compare(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "src.entitlements"
            copy = Path(tmp) / "copy.entitlements"
            signed = Path(tmp) / "signed.plist"
            put_plist(src, mac_source())
            self.assertEqual(self.run_cli("--strip-keychain-group", str(src),
                                          "--out", str(copy)).returncode, 0)
            put_plist(signed, {k: True for k in MAC_KEYS})
            cmp_ = ["--signed-entitlements", str(signed), "--source", str(copy),
                    "--bundle-id", MAC_BUNDLE]
            self.assertEqual(self.run_cli(*cmp_).returncode, 0)
            put_plist(signed, {**{k: True for k in MAC_KEYS}, ac.KEYCHAIN_GROUPS: [MAC_BUNDLE]})
            self.assertEqual(self.run_cli(*cmp_).returncode, 1)

    def test_check_activation_rule_mode(self):
        with tempfile.TemporaryDirectory() as tmp:
            good = Path(tmp) / "good.plist"
            bad = Path(tmp) / "bad.plist"
            with good.open("wb") as f:
                plistlib.dump(share_info(ac.SHARE_ACTIVATION_RULE), f, fmt=plistlib.FMT_BINARY)
            put_plist(bad, share_info({"NSExtensionActivationSupportsWebURLWithMaxCount": 1}))
            self.assertEqual(self.run_cli("--check-activation-rule", str(good)).returncode, 0)
            self.assertEqual(self.run_cli("--check-activation-rule", str(bad)).returncode, 1)
            self.assertEqual(self.run_cli("--check-activation-rule", str(good), "--check").returncode, 2)

    def test_cli_usage_error_exits_2(self):
        self.assertEqual(self.run_cli().returncode, 2)

    def test_cli_pick_simulator_reads_stdin(self):
        data = {"devices": {RT + "iOS-26-5": [sim("iPhone 17", "U1")]}}
        r = subprocess.run([sys.executable, "-I", str(HERE / "apple_config.py"), "--pick-simulator"],
                           input=json.dumps(data), capture_output=True, text=True)
        self.assertEqual((r.returncode, r.stdout.strip()), (0, "U1"))


if __name__ == "__main__":
    unittest.main()
