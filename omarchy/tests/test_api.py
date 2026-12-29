import importlib.util
import pathlib
import unittest

API_PATH = pathlib.Path(__file__).resolve().parent.parent / "saunabar-api.py"
SPEC = importlib.util.spec_from_file_location("saunabar_api", API_PATH)
api = importlib.util.module_from_spec(SPEC)
assert SPEC and SPEC.loader
SPEC.loader.exec_module(api)


class SaunaBarApiTests(unittest.TestCase):
    def test_srp_signature_matches_pycognito_vector(self) -> None:
        small_a = int("1234567890abcdef" * 8, 16)
        large_a = pow(api.G_INT, small_a, api.BIG_N)
        server_b = pow(api.G_INT, int("fedcba0987654321" * 8, 16), api.BIG_N)

        sig = api.compute_password_claim_signature(
            pool_name="OWbD3BONU",
            user_id_for_srp="test-user-uuid",
            password="MySecretPassword!123",
            small_a=small_a,
            large_a=large_a,
            srp_b_hex=f"{server_b:x}",
            salt_hex="0a1b2c3d4e5f60718293a4b5c6d7e8f9",
            secret_block_b64="dGVzdC1zZWNyZXQtYmxvY2stYnl0ZXMtMTIzNA==",
            timestamp="Fri Dec 25 21:45:00 UTC 2026",
        )
        self.assertEqual(sig, "gwAxW510R6RF7fxV8TmFrX8fndH3Vg+y7UUpN3ueT5Q=")

    def test_parse_device_status_bits_and_telemetry(self) -> None:
        dev = api.parse_device(
            "xenio-123",
            {
                "displayName": "Home",
                "active": 1,
                "targetTemp": 85,
                "light": 1,
                "statusCodes": str((1 << 3) | (1 << 8)),
                "fwVersion": "1.2.3",
            },
            {
                "temperature": 72.5,
                "remainingTime": 44,
                "heatOn": True,
                "wifiRSSI": -55,
            },
        )
        self.assertEqual(dev["displayName"], "Home")
        self.assertTrue(dev["active"])
        self.assertTrue(dev["isHeating"])
        self.assertFalse(dev["isTargetReached"])
        self.assertTrue(dev["lightsOn"])
        self.assertIsNone(dev["startBlockReason"])
        self.assertEqual(dev["remainingTimeMinutes"], 44)

    def test_start_block_reasons(self) -> None:
        blocked_remote = api.parse_device("x", {"active": 0, "statusCodes": "0"}, {})
        self.assertIn("Remote start", blocked_remote["startBlockReason"])

        blocked_door = api.parse_device("x", {"active": 0, "statusCodes": str(1 << 1)}, {})
        self.assertIn("door is open", blocked_door["startBlockReason"])

        allowed = api.parse_device("x", {"active": 0, "statusCodes": str(1 << 3)}, {})
        self.assertIsNone(allowed["startBlockReason"])

    def test_filter_harvia_op_items(self) -> None:
        items = [
            {"id": "1", "title": "GitHub", "vault": {"id": "v1", "name": "Personal"}, "urls": []},
            {"id": "2", "title": "Harvia Store", "vault": {"id": "v1", "name": "Personal"}, "urls": []},
            {"id": "3", "title": "MyHarvia", "vault": {"id": "v2", "name": "Home"}, "additional_information": "me@example.com", "urls": []},
        ]
        matches = api.filter_harvia_op_items(items)
        self.assertEqual([m["id"] for m in matches], ["3", "2"])

    def test_heatup_estimator_linear_regression(self) -> None:
        history = {}
        t0 = 1_700_000_000.0
        est = None
        for i in range(5):
            dev = {
                "id": "s1",
                "active": True,
                "isTargetReached": False,
                "currentTempC": 40.0 + i * 3.0,
                "targetTempC": 82,
            }
            est = api.update_and_estimate_heatup(history, dev, now=t0 + i * 120.0)
        assert est is not None
        self.assertEqual(est["estimatedMinutesToReady"], 20)
        self.assertAlmostEqual(est["heatingRateCPerMin"], 1.5, places=2)
        self.assertEqual(est["estimatedReadyAt"], int(t0 + 4 * 120.0 + 20 * 60))


if __name__ == "__main__":
    unittest.main()
