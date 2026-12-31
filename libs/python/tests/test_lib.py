import json
import os
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer

from skeleton_app_vision import collect, report
from skeleton_app_vision.collector import components, os_packages


class CollectorTest(unittest.TestCase):
    def test_direct_and_transitive(self):
        found = components({"flask": ("3.0.0", ["werkzeug"]), "werkzeug": ("3.0.1", ["markupsafe"]),
                            "markupsafe": ("2.1.0", [])})
        by_name = {c["name"]: c for c in found}
        self.assertTrue(by_name["flask"]["direct"])
        self.assertEqual(by_name["markupsafe"]["via"], ["flask", "werkzeug"])
        self.assertFalse(by_name["markupsafe"]["direct"])

    def test_dpkg_reports_the_source_package(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "status")
            with open(path, "w") as file:
                file.write("Package: libssl3\nStatus: install ok installed\nSource: openssl\nVersion: 3.0.1\n\n"
                           "Package: gone\nStatus: deinstall ok config-files\nVersion: 1\n")
            self.assertEqual([(c["name"], c["version"]) for c in os_packages(path, "/none")],
                             [("openssl", "3.0.1")])

    def test_inventory_has_what_the_server_requires(self):
        inventory = collect("staging")
        self.assertEqual(inventory["environment"], "staging")
        self.assertIn("name", inventory["os"])
        self.assertEqual(inventory["runtime"][0]["name"], "Python")


class ReportTest(unittest.TestCase):
    def test_sends_with_the_token_and_never_raises(self):
        received = []

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self):
                body = self.rfile.read(int(self.headers["Content-Length"]))
                received.append((self.path, self.headers["Authorization"], json.loads(body)))
                self.send_response(201)
                self.end_headers()

            def log_message(self, *args):
                pass

        server = HTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=server.handle_request, daemon=True).start()
        self.assertTrue(report(url=f"http://127.0.0.1:{server.server_port}", token="avt_x"))
        server.server_close()
        path, authorization, body = received[0]
        self.assertEqual((path, authorization), ("/api/ingest", "Bearer avt_x"))
        self.assertIn("components", body)
        self.assertFalse(report(url="http://127.0.0.1:1", token="avt_x", timeout=1))


if __name__ == "__main__":
    unittest.main()
