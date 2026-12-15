"""Tests for the PXE HTTP server."""

import json
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from pathlib import Path

import pxe_server

MENU_TEMPLATE = """#!ipxe
iseq ${netX/mac} aa:bb:cc:dd:ee:ff && goto install-node1 ||
:install-node1
kernel http://__SERVER__:__PORT__/node1/bzImage pxe_server=__SERVER__ pxe_port=__PORT__
"""


class PxeServerTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.assets = root / "assets"
        self.state = root / "state"
        self.assets.mkdir()
        (self.assets / "hello.txt").write_text("hello")
        menu = root / "menu.ipxe"
        menu.write_text(MENU_TEMPLATE)

        self.server = pxe_server.make_server(
            port=0,
            assets_dir=str(self.assets),
            state_dir=str(self.state),
            menu_template=str(menu),
        )
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.tmp.cleanup()

    def url(self, path):
        return f"http://127.0.0.1:{self.port}{path}"

    def get(self, path):
        with urllib.request.urlopen(self.url(path)) as resp:
            return resp.read().decode()

    def post(self, path, payload):
        req = urllib.request.Request(
            self.url(path),
            data=json.dumps(payload).encode(),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req) as resp:
            return json.loads(resp.read())

    def test_serves_static_assets(self):
        self.assertEqual(self.get("/hello.txt"), "hello")

    def test_menu_substitutes_server_address_and_port(self):
        menu = self.get("/menu.ipxe?mac=aa:bb:cc:dd:ee:ff")
        self.assertIn(f"http://127.0.0.1:{self.port}/node1/bzImage", menu)
        self.assertIn(f"pxe_server=127.0.0.1 pxe_port={self.port}", menu)
        self.assertNotIn("__SERVER__", menu)
        self.assertNotIn("__PORT__", menu)

    def test_installed_mac_gets_local_boot(self):
        result = self.post("/api/installed", {"mac": "AA-BB-CC-DD-EE-FF", "host": "node1"})
        self.assertEqual(result["mac"], "aa:bb:cc:dd:ee:ff")

        menu = self.get("/menu.ipxe?mac=aa:bb:cc:dd:ee:ff")
        self.assertTrue(menu.startswith("#!ipxe"))
        self.assertIn("exit", menu)
        self.assertNotIn("install-node1", menu)

        # Other machines still get the full menu.
        other = self.get("/menu.ipxe?mac=11:22:33:44:55:66")
        self.assertIn("install-node1", other)

    def test_installed_state_survives_restart(self):
        self.post("/api/installed", {"mac": "aa:bb:cc:dd:ee:ff", "host": "node1"})
        self.assertEqual(
            pxe_server.load_installed(str(self.state)),
            {"aa:bb:cc:dd:ee:ff": "node1"},
        )
        self.assertIn("aa:bb:cc:dd:ee:ff", json.loads(self.get("/api/installed")))

    def test_discover_stores_hardware_report(self):
        report = {
            "mac": "AA:BB:CC:DD:EE:01",
            "ip": "10.0.0.5",
            "disks": [{"name": "nvme0n1", "size": "512G"}],
        }
        result = self.post("/api/discover", report)
        self.assertEqual(result["mac"], "aa:bb:cc:dd:ee:01")

        stored = self.state / "discovered" / "aabbccddee01.json"
        self.assertTrue(stored.exists())
        self.assertEqual(json.loads(stored.read_text())["ip"], "10.0.0.5")

        nodes = json.loads(self.get("/api/nodes"))
        self.assertIn("aa:bb:cc:dd:ee:01", nodes)

    def test_rejects_invalid_mac(self):
        for path in ("/api/discover", "/api/installed"):
            with self.subTest(path=path):
                with self.assertRaises(urllib.error.HTTPError) as ctx:
                    self.post(path, {"mac": "../../etc/passwd"})
                self.assertEqual(ctx.exception.code, 400)

    def test_rejects_invalid_json(self):
        req = urllib.request.Request(
            self.url("/api/discover"), data=b"not json", method="POST"
        )
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            urllib.request.urlopen(req)
        self.assertEqual(ctx.exception.code, 400)


class NormalizeMacTest(unittest.TestCase):
    def test_normalizes_separators_and_case(self):
        self.assertEqual(pxe_server.normalize_mac("AA-BB-CC-DD-EE-FF"), "aa:bb:cc:dd:ee:ff")

    def test_rejects_garbage(self):
        self.assertIsNone(pxe_server.normalize_mac("not-a-mac"))
        self.assertIsNone(pxe_server.normalize_mac(""))


if __name__ == "__main__":
    unittest.main()
