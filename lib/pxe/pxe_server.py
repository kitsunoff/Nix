#!/usr/bin/env python3
"""PXE HTTP server: serves netboot assets, the iPXE menu and a small API.

Endpoints:
  GET  /menu.ipxe?mac=<mac>  iPXE menu; installed MACs get a local-boot script
  GET  /api/nodes            hardware reports from discovery boots
  GET  /api/installed        MACs that finished an automatic install
  POST /api/discover         hardware report from the discovery image
  POST /api/installed        install-complete report from an installer image
"""

import argparse
import functools
import http.server
import json
import re
import sys
from pathlib import Path
from urllib.parse import parse_qs, urlparse

MAC_RE = re.compile(r"^([0-9a-f]{2}:){5}[0-9a-f]{2}$")

LOCAL_BOOT = """#!ipxe
echo This machine is already installed, booting from local disk...
sleep 3
exit
"""


def normalize_mac(value):
    """Return the MAC as lowercase colon-separated, or None when invalid."""
    mac = str(value or "").strip().lower().replace("-", ":")
    return mac if MAC_RE.match(mac) else None


def installed_path(state_dir):
    return Path(state_dir) / "installed.json"


def load_installed(state_dir):
    path = installed_path(state_dir)
    if not path.exists():
        return {}
    return json.loads(path.read_text())


def save_installed(state_dir, installed):
    path = installed_path(state_dir)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(installed, indent=2, sort_keys=True))
    tmp.replace(path)


def discovered_dir(state_dir):
    return Path(state_dir) / "discovered"


def list_discovered(state_dir):
    nodes = {}
    directory = discovered_dir(state_dir)
    if not directory.exists():
        return nodes
    for report in sorted(directory.glob("*.json")):
        data = json.loads(report.read_text())
        mac = normalize_mac(data.get("mac"))
        if mac:
            nodes[mac] = data
    return nodes


class PxeHandler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, state_dir, menu_template, **kwargs):
        self.state_dir = state_dir
        self.menu_template = menu_template
        super().__init__(*args, **kwargs)

    def do_GET(self):
        parsed = urlparse(self.path)
        if parsed.path == "/menu.ipxe":
            mac = normalize_mac(parse_qs(parsed.query).get("mac", [""])[0])
            self.send_menu(mac)
        elif parsed.path == "/api/nodes":
            self.send_json(list_discovered(self.state_dir))
        elif parsed.path == "/api/installed":
            self.send_json(load_installed(self.state_dir))
        else:
            super().do_GET()

    def do_POST(self):
        path = urlparse(self.path).path
        if path not in ("/api/discover", "/api/installed"):
            self.send_error(404, "Not found")
            return

        data = self.read_json()
        if data is None:
            return
        mac = normalize_mac(data.get("mac"))
        if mac is None:
            self.send_error(400, "Missing or invalid MAC address")
            return

        if path == "/api/discover":
            self.handle_discover(mac, data)
        else:
            self.handle_installed(mac, data)

    def read_json(self):
        length = int(self.headers.get("Content-Length", 0))
        try:
            data = json.loads(self.rfile.read(length))
        except (json.JSONDecodeError, UnicodeDecodeError):
            self.send_error(400, "Invalid JSON")
            return None
        if not isinstance(data, dict):
            self.send_error(400, "Expected a JSON object")
            return None
        return data

    def handle_discover(self, mac, data):
        data["mac"] = mac
        directory = discovered_dir(self.state_dir)
        directory.mkdir(parents=True, exist_ok=True)
        report = directory / (mac.replace(":", "") + ".json")
        report.write_text(json.dumps(data, indent=2, sort_keys=True))

        disks = ", ".join(
            f"/dev/{d.get('name', '?')} ({d.get('size', '?')})"
            for d in data.get("disks", [])
        )
        log(
            f"Discovered {mac} at {data.get('ip', 'unknown')}",
            f"  CPU:    {data.get('cpu', {}).get('model', 'unknown')}",
            f"  Memory: {data.get('memory_gb', '?')} GB",
            f"  Disks:  {disks or 'none'}",
            f"  Report: {report}",
            "  Add to your flake:",
            f'    pxe.hosts.<name>.mac = "{mac}";',
        )
        self.send_json({"status": "ok", "mac": mac, "file": str(report)})

    def handle_installed(self, mac, data):
        host = str(data.get("host", ""))
        installed = load_installed(self.state_dir)
        installed[mac] = host
        save_installed(self.state_dir, installed)
        log(
            f"Installed {host or '?'} ({mac}); it will now boot from local disk.",
            f"  To reinstall, remove it from {installed_path(self.state_dir)}",
        )
        self.send_json({"status": "ok", "mac": mac, "host": host})

    def send_menu(self, mac):
        if mac is not None and mac in load_installed(self.state_dir):
            body = LOCAL_BOOT
        else:
            server = self.connection.getsockname()[0]
            port = str(self.server.server_address[1])
            body = (
                Path(self.menu_template)
                .read_text()
                .replace("__SERVER__", server)
                .replace("__PORT__", port)
            )
        self.send_body(body.encode(), "text/plain")

    def send_json(self, data):
        self.send_body(json.dumps(data, indent=2).encode(), "application/json")

    def send_body(self, body, content_type):
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def log(*lines):
    print("\n".join(["", "=" * 50, *lines, "=" * 50, ""]), flush=True)


def make_server(port, assets_dir, state_dir, menu_template):
    handler = functools.partial(
        PxeHandler,
        directory=assets_dir,
        state_dir=state_dir,
        menu_template=menu_template,
    )
    return http.server.ThreadingHTTPServer(("0.0.0.0", port), handler)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument("--assets-dir", required=True)
    parser.add_argument("--state-dir", required=True)
    parser.add_argument("--menu-template", required=True)
    args = parser.parse_args(argv)

    server = make_server(args.port, args.assets_dir, args.state_dir, args.menu_template)
    print(f"HTTP server listening on port {args.port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
