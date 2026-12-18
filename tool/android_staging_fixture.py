"""Loopback fixture for the opt-in Android invitation test."""
import argparse
from datetime import datetime, timezone
import hmac
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import signal
import subprocess
import time
from urllib.error import HTTPError
from urllib.parse import urlencode, urlsplit
from urllib.request import Request, urlopen
from uuid import uuid4


def origin(value):
    url = urlsplit(value)
    return url.scheme, url.hostname, url.port


def dotenv_value(value):
    value = value.strip()
    if value.startswith(("'", '"')):
        return value[1:].split(value[0], 1)[0]
    return value.split(" #", 1)[0].strip()


class EmulatorNetwork:
    def __init__(self, device):
        self.device = device
        if self.shell("getprop", "ro.kernel.qemu") != "1":
            raise SystemExit("The network restart test requires an Android emulator.")
        self.original = {
            "wifi": self.shell("settings", "get", "global", "wifi_on"),
            "data": self.shell("settings", "get", "global", "mobile_data"),
        }
        if any(state not in ("0", "1") for state in self.original.values()):
            raise SystemExit("Could not read the emulator's initial network settings.")
        self.changed = False

    def shell(self, *args):
        return subprocess.run(
            ["adb", "-s", self.device, "shell", *args],
            check=True, capture_output=True, text=True, timeout=8,
        ).stdout.strip()

    def wait_for_default_network(self, online):
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            for line in self.shell("dumpsys", "connectivity").splitlines():
                match, _, network = line.strip().partition(":")
                if match == "Active default network" and network.strip():
                    if (network.strip() != "none") == online:
                        return True
                    break
            time.sleep(0.25)
        return False

    def disconnect(self):
        self.changed = True
        for transport in self.original:
            self.shell("svc", transport, "disable")
        return self.wait_for_default_network(False)

    def restore(self):
        if not self.changed:
            return
        for transport, state in self.original.items():
            self.shell("svc", transport, "enable" if state == "1" else "disable")
        self.changed = False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("device")
    parser.add_argument("ready", type=Path)
    parser.add_argument("--network-restart", action="store_true")
    args = parser.parse_args()
    network = EmulatorNetwork(args.device) if args.network_restart else None
    config = dict(
        (key.strip(), dotenv_value(value))
        for line in Path("keys.env").read_text().splitlines()
        if line.strip() and not line.lstrip().startswith("#") and "=" in line
        for key, value in [line.split("=", 1)]
    )
    for debug, release in [
        ("DEBUG_SUPABASE_URL", "SUPABASE_URL"),
        ("POWERSYNC_DEBUG_URL", "POWERSYNC_URL"),
    ]:
        endpoint = origin(config[debug])
        if endpoint[0] != "https" or not endpoint[1] or endpoint == origin(config[release]):
            raise SystemExit(f"{debug} must point to a separate HTTPS dev service.")

    root = config["DEBUG_SUPABASE_URL"].rstrip("/")
    key = config["DEBUG_SUPABASE_ANON_KEY"]
    owner_email = os.environ["SPLIZZ_STAGING_OWNER_EMAIL"]
    owner_password = os.environ["SPLIZZ_STAGING_OWNER_PASSWORD"]
    reader_email = os.environ["SPLIZZ_STAGING_READER_EMAIL"]
    reader_password = os.environ["SPLIZZ_STAGING_READER_PASSWORD"]
    if owner_email.casefold() == reader_email.casefold():
        raise SystemExit("Use two distinct staging accounts.")

    def request(method, path, body=None, token=None, query=None):
        url = root + path
        if query:
            url += "?" + urlencode(query)
        headers = {
            "apikey": key,
            "Authorization": "Bearer " + (token or key),
            "Content-Type": "application/json",
        }
        payload = json.dumps(body).encode() if body is not None else None
        try:
            with urlopen(Request(url, payload, headers, method=method), timeout=15) as result:
                data = result.read()
                return json.loads(data) if data else None
        except HTTPError as error:
            try:
                details = json.load(error)
                code = details.get("error_code") or details.get("code")
            except (ValueError, AttributeError):
                code = None
            reason = f" ({code})" if isinstance(code, str) and code.replace("_", "").isalnum() else ""
            raise RuntimeError(f"Staging {method} {path} returned HTTP {error.code}{reason}") from None

    owner = request(
        "POST", "/auth/v1/token",
        {"email": owner_email, "password": owner_password},
        query={"grant_type": "password"},
    )
    token = owner["access_token"]

    def rest(method, table, body=None, query=None):
        return request(method, "/rest/v1/" + table, body, token, query)

    item_id = str(uuid4())
    group_name = "Android staging " + item_id[:8]
    expense_name = "Android synced expense " + item_id[:8]
    bridge_key = uuid4().hex
    member_names = ["Fixture Alex", "Fixture Sam"]
    group_filter = {"item_id": "eq." + item_id}

    def stop(_signal, _frame):
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, stop)
    try:
        timestamp = datetime.now(timezone.utc).isoformat()
        rest("POST", "items", {"id": item_id, "name": group_name, "timestamp": timestamp})
        rest("POST", "shared", {
            "id": str(uuid4()), "item_id": item_id, "user_id": owner["user"]["id"],
            "user_email": owner["user"]["email"], "full_access": True,
        })
        for name, color in zip(member_names, [0xFFFFC107, 0xFF2196F3]):
            rest("POST", "members", {
                "id": str(uuid4()), "item_id": item_id, "name": name,
                "color": color, "active": True, "deleted": False, "timestamp": timestamp,
            })
        invitation = rest("POST", "rpc/create_reusable_item_invitation", {
            "target_item_id": item_id, "grant_full_access": False,
        })

        offline_saved = False

        class Bridge(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def respond(self, status, value):
                body = json.dumps(value).encode()
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def authorized(self):
                if hmac.compare_digest(self.headers.get("Authorization", ""), "Bearer " + bridge_key):
                    return True
                self.respond(403, None)
                return False

            def do_GET(self):
                if not self.authorized():
                    return
                if self.path == "/fixture":
                    self.respond(200, {
                        "email": reader_email, "password": reader_password,
                        "ownerEmail": owner_email, "ownerPassword": owner_password,
                        "group": group_name, "expense": expense_name,
                        "payer": member_names[0],
                        "id": item_id, "offlineSaved": offline_saved,
                    })
                elif self.path == "/expense":
                    rows = rest("GET", "transactions", query={
                        **group_filter, "select": "id,description,value",
                    })
                    if not rows:
                        self.respond(200, None)
                        return
                    splits = rest("GET", "operations", query={
                        "transaction_id": "eq." + rows[0]["id"], "select": "value",
                    })
                    self.respond(200, {
                        "count": len(rows), "id": rows[0]["id"],
                        "description": rows[0]["description"],
                        "value": rows[0]["value"], "splits": [row["value"] for row in splits],
                    })
                else:
                    self.respond(404, None)

            def do_POST(self):
                nonlocal offline_saved
                if not self.authorized():
                    return
                if network and self.path in ("/network-off", "/network-on"):
                    if self.path == "/network-off":
                        changed = network.disconnect()
                    else:
                        network.restore()
                        changed = network.wait_for_default_network(True)
                    self.respond(200 if changed else 503, changed)
                    return
                if self.path == "/offline-saved":
                    offline_saved = True
                    self.respond(200, True)
                    return
                if self.path == "/revoke-member":
                    grant_filter = {**group_filter, "user_email": "eq." + reader_email,
                                    "full_access": "eq.false"}
                    grants = rest("GET", "shared", query={**grant_filter, "select": "id"})
                    if len(grants) != 1:
                        self.respond(409, None)
                        return
                    rest("DELETE", "shared", query={**grant_filter, "id": "eq." + grants[0]["id"]})
                    self.respond(200, not rest("GET", "shared", query=grant_filter))
                    return
                prefixes = {
                    "/open": "splizz://de.tmc.splizz",
                    "/open-https": "https://tmc.tiedl.rocks/splizz",
                }
                if self.path not in prefixes:
                    self.respond(404, None)
                    return
                result = subprocess.run(
                    ["adb", "-s", args.device, "shell", "am", "start", "-a",
                     "android.intent.action.VIEW", "-d",
                     prefixes[self.path] + "?id=" + invitation, "-p", "de.tmc.splizz.devicecheck"],
                    capture_output=True, text=True, timeout=15,
                )
                opened = result.returncode == 0 and "Error:" not in result.stdout + result.stderr
                self.respond(200 if opened else 502, opened)

        with HTTPServer(("127.0.0.1", 0), Bridge) as server:
            args.ready.write_text(f"{server.server_port} {bridge_key}\n")
            server.serve_forever()
    finally:
        try:
            if network:
                network.restore()
        finally:
            for table in ("operations", "transactions", "members"):
                rest("DELETE", table, query=group_filter)
            rest("DELETE", "items", query={"id": "eq." + item_id})
            rest("DELETE", "shared", query=group_filter)


if __name__ == "__main__":
    main()
