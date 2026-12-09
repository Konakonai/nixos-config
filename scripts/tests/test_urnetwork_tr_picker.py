import importlib.util
from pathlib import Path
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/urnetwork-tr-picker.py"
SPEC = importlib.util.spec_from_file_location("urnetwork_tr_picker", SCRIPT)
PICKER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PICKER)


class UrnetworkTrPickerTest(unittest.TestCase):
    def test_rank_providers_prefers_clean_reputation_low_tier_fast(self):
        providers = [
            {"client_id": "dirty", "tier": 0, "reputation_failed_names": "x", "estimated_bytes_per_second": 9999},
            {"client_id": "slow", "tier": 1, "reputation_failed_names": None, "estimated_bytes_per_second": 100},
            {"client_id": "fast", "tier": 1, "reputation_failed_names": None, "estimated_bytes_per_second": 500},
            {"client_id": "best", "tier": 0, "reputation_failed_names": "", "estimated_bytes_per_second": 200},
        ]
        ranked = [p["client_id"] for p in PICKER.rank_providers(providers)]
        self.assertEqual(ranked, ["best", "fast", "slow", "dirty"])

    def test_evaluate_ippure_checks_country_and_strict_threshold(self):
        ok, _ = PICKER.evaluate_ippure({"ip": "91.198.66.178", "countryCode": "TR", "fraudScore": 42}, 50)
        self.assertTrue(ok)
        bad_score, _ = PICKER.evaluate_ippure({"ip": "91.198.66.178", "countryCode": "TR", "fraudScore": 50}, 50)
        self.assertFalse(bad_score)
        bad_country, _ = PICKER.evaluate_ippure({"ip": "1.2.3.4", "countryCode": "US", "fraudScore": 10}, 50)
        self.assertFalse(bad_country)

    def test_evaluate_google_tr_requires_both_youtube_gl_and_google_signal(self):
        ok, gl, g_tr = PICKER.evaluate_google_tr('{"GL":"TR"}', '<div>Türkiye</div>')
        self.assertTrue(ok)
        self.assertEqual(gl, "TR")
        self.assertTrue(g_tr)

        ok2, _, _ = PICKER.evaluate_google_tr('{"GL":"US"}', '<div>Türkiye</div>')
        self.assertFalse(ok2)

        ok3, _, _ = PICKER.evaluate_google_tr('{"GL":"TR"}', '<div>United States</div>')
        self.assertFalse(ok3)

    def test_build_provider_yaml_matches_group_filter_and_dialer(self):
        text = PICKER.build_provider_yaml(
            exit_ip="91.198.66.178",
            proxy_host="crisp.bringyour.com",
            proxy_port=7119,
            auth_token="dummy-token",
            dialer_proxy="Auto",
        )
        doc = yaml.safe_load(text)
        self.assertEqual(len(doc["proxies"]), 1)
        node = doc["proxies"][0]
        self.assertEqual(node["name"], "TR-UR-91-198-66-178")
        self.assertEqual(node["type"], "http")
        self.assertTrue(node["tls"])
        self.assertEqual(node["sni"], "crisp.bringyour.com")
        self.assertEqual(
            node["headers"]["Proxy-Authorization"],
            "Basic ZHVtbXktdG9rZW46",
        )
        self.assertNotIn("username", node)
        self.assertEqual(node["dialer-proxy"], "Auto")

    def test_build_create_payload_nests_initial_device_state_inside_proxy_config(self):
        payload = PICKER.build_create_payload("cand-1", "tr-loc-1")
        self.assertNotIn("initial_device_state", payload)
        loc = payload["proxy_config"]["initial_device_state"]["location"]
        self.assertEqual(loc["connect_location_id"]["client_id"], "cand-1")
        self.assertEqual(loc["country_code"], "tr")
        self.assertEqual(loc["country_location_id"], "tr-loc-1")

    def test_parse_adb_devices_prefers_usb_and_skips_non_ready(self):
        output = (
            "List of devices attached\n"
            "100.121.227.28:5555\tdevice\n"
            "deadbeef\tunauthorized\n"
            "3b8fd715\tdevice\n"
            "offline1\toffline\n"
        )
        self.assertEqual(
            PICKER.parse_adb_devices(output),
            ["3b8fd715", "100.121.227.28:5555"],
        )


if __name__ == "__main__":
    unittest.main()
