import unittest

from backup_target import repository


class BackupTargetTest(unittest.TestCase):
    def test_desktop_address_without_gateway_port(self):
        for url, host in (
            ("http://192.0.2.5:5666/", "192.0.2.5"),
            ("https://nas.example:5667", "nas.example"),
            ("https://[2001:db8::5]:5667/", "[2001:db8::5]"),
            ("http://[::1]/", "[::1]"),
        ):
            with self.subTest(url=url):
                self.assertEqual(repository(url, "qa@pbs", "default"), f"qa@pbs@{host}:default")

    def test_missing_host(self):
        with self.assertRaises(ValueError):
            repository("https://", "qa@pbs", "default")
