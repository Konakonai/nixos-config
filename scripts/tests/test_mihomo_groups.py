from pathlib import Path
import re
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]
AFTER = ROOT / "modules/services/mihomo/config-after-proxies.yaml"

PROVIDER = "glados"
FIXED_IP_PROVIDER = "glados-fixed-ip"
URNETWORK_TR_PROVIDER = "urnetwork-tr"
BUILTINS = {"DIRECT", "REJECT"}
STATIC_NODES = {"JP-Azure", "JP-HY2", "US-NexIP-Sticky"}


class ProxyGroupTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.groups = yaml.safe_load(AFTER.read_text())["proxy-groups"]
        cls.by_name = {g["name"]: g for g in cls.groups}

    def test_static_members_are_groups_or_self_hosted(self):
        allowed = set(self.by_name) | BUILTINS | STATIC_NODES
        for group in self.groups:
            for member in group.get("proxies", []):
                self.assertIn(member, allowed, f"{group['name']} hard-codes {member}")

    def test_every_group_has_members(self):
        for group in self.groups:
            self.assertTrue(group.get("proxies") or group.get("use"), group["name"])

    def test_filters_only_on_provider_groups(self):
        for group in self.groups:
            if "use" in group:
                if group["name"] in {"US Fixed IP", "TW Fixed IP"}:
                    provider = FIXED_IP_PROVIDER
                elif group["name"] == "TR-URnetwork":
                    provider = URNETWORK_TR_PROVIDER
                else:
                    provider = PROVIDER
                self.assertEqual(group["use"], [provider], group["name"])
                re.compile(group["filter"])
            else:
                self.assertNotIn("filter", group, group["name"])

    def test_curated_groups_and_removed_legacy_groups(self):
        self.assertEqual(
            self.by_name["Google"]["proxies"],
            ["US Fixed IP", "JP-Auto", "JP-Azure", "JP-HY2", "TR-URnetwork"],
        )
        self.assertNotIn("use", self.by_name["Google"])
        self.assertEqual(
            self.by_name["Anna's Archive"]["proxies"],
            ["JP-Auto", "JP-Azure", "JP-HY2", "TR-URnetwork"],
        )
        self.assertEqual(
            self.by_name["Research + AI"]["proxies"],
            ["JP-Auto", "JP-Azure", "JP-HY2", "TW Fixed IP"],
        )
        self.assertNotIn("use", self.by_name["Research + AI"])
        self.assertIn("TR-URnetwork", self.by_name["Streaming"]["proxies"])
        for removed in ("Premium", "Deezer", "Grok", "JP Express", "JP Fixed IP"):
            self.assertNotIn(removed, self.by_name)
        rules = yaml.safe_load(AFTER.read_text())["rules"]
        for rule in rules:
            parts = rule.split(",")
            target = parts[-2] if parts[-1] in {"no-resolve", "src"} else parts[-1]
            self.assertNotEqual(target, "Express", rule)

    def test_google_and_youtube_quic_rejected_before_routing(self):
        rules = yaml.safe_load(AFTER.read_text())["rules"]
        yt_quic = "AND,((NETWORK,UDP),(DST-PORT,443),(GEOSITE,youtube)),REJECT"
        gg_quic = "AND,((NETWORK,UDP),(DST-PORT,443),(GEOSITE,google)),REJECT"
        self.assertLess(rules.index(yt_quic), rules.index("GEOSITE,youtube,Streaming"))
        self.assertLess(rules.index(gg_quic), rules.index("DOMAIN-SUFFIX,google.com,Google"))

    def test_rules_have_no_leading_dot_suffix_or_shadowed_entries(self):
        rules = yaml.safe_load(AFTER.read_text())["rules"]
        self.assertLess(
            rules.index("GEOIP,PRIVATE,DIRECT,no-resolve"),
            rules.index("GEOIP,CN,DIRECT"),
        )
        keywords = []
        for rule in rules:
            parts = rule.split(",")
            kind = parts[0]
            if kind == "DOMAIN-SUFFIX":
                self.assertFalse(parts[1].startswith("."), rule)
            if kind == "DOMAIN-KEYWORD":
                val = parts[1].lower()
                for earlier in keywords:
                    self.assertNotIn(earlier, val, f"{rule} shadowed by keyword {earlier}")
                keywords.append(val)
            elif kind in {"DOMAIN", "DOMAIN-SUFFIX"}:
                val = parts[1].lower()
                for earlier in keywords:
                    self.assertNotIn(earlier, val, f"{rule} shadowed by keyword {earlier}")

    def test_hidden_probe_groups_enable_lazy_healthchecks(self):
        eager = {"Auto", "Auto-GLaDOS"}
        for group in self.groups:
            if group.get("hidden") and group["type"] in {"url-test", "fallback"}:
                expected = group["name"] not in eager
                self.assertIs(group.get("lazy"), expected, group["name"])

    def test_normal_rate_us_nodes_precede_auto_for_downloads(self):
        self.assertEqual(self.by_name["Download-Auto"]["proxies"][0], "US")

    def test_subscription_group_can_fall_back_without_provider_nodes(self):
        sub = self.by_name["Subscription"]
        self.assertEqual(sub["type"], "fallback")
        self.assertEqual(sub["proxies"][0], "Default Proxy")
        self.assertIn("JP-Azure", sub["proxies"])
        self.assertIn("DIRECT", sub["proxies"])
        self.assertNotIn("use", sub)
        self.assertIn("update.glados-config.com", sub["url"])

    def test_auto_keeps_glados_first_and_falls_back_to_azure(self):
        auto = self.by_name["Auto"]
        self.assertEqual(auto["type"], "fallback")
        self.assertEqual(auto["proxies"], ["Auto-GLaDOS", "JP-HY2", "JP-Azure"])
        self.assertNotIn("use", auto)
        self.assertEqual(self.by_name["Auto-GLaDOS"]["type"], "url-test")

    def test_jp_auto_prefers_hysteria2_and_falls_back_to_tcp(self):
        jp_auto = self.by_name["JP-Auto"]
        self.assertEqual(jp_auto["type"], "fallback")
        self.assertEqual(jp_auto["proxies"], ["JP-HY2", "JP-Azure"])
        self.assertLessEqual(jp_auto["interval"], 20)

    def test_google_account_domains_share_one_exit(self):
        downloads = {"storage.googleapis.com"}
        rules = yaml.safe_load(AFTER.read_text())["rules"]
        for rule in rules:
            kind, payload, target = (rule.split(",") + [""])[:3]
            if kind not in {"DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "GEOSITE"}:
                continue
            if payload in downloads or not re.search(r"google|gstatic|gmail", payload):
                continue
            self.assertEqual(target, "Google", rule)

    def test_upstream_proxy_endpoints_bypass_proxy_before_routing(self):
        config = yaml.safe_load(AFTER.read_text())
        rules = config["rules"]
        stun = rules.index("DOMAIN-KEYWORD,stun,Default Proxy")
        expected = [
            "IP-CIDR,20.222.1.138/32,DIRECT,no-resolve",
            "DST-PORT,2577,DIRECT",
            "DST-PORT,7167,DIRECT",
            "DOMAIN-SUFFIX,glados.dnsbot.net,DIRECT",
            "DOMAIN,framedump.net,DIRECT",
            "DOMAIN,221731.default.cloudflare.systems,DIRECT",
            "DOMAIN,sg.nexip.cc,DIRECT",
        ]
        for rule in expected:
            self.assertLess(rules.index(rule), stun, rule)
        self.assertIs(config["sniffer"]["override-destination"], False)


if __name__ == "__main__":
    unittest.main()
