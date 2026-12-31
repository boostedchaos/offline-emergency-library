"""Check offline which HTTP errors the phone-pack downloader retries."""
import importlib.util
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

spec = importlib.util.spec_from_file_location('phone_pack', Path(__file__).with_name('build-phone-pack.py'))
phone_pack = importlib.util.module_from_spec(spec)
spec.loader.exec_module(phone_pack)


class RetryTest(unittest.TestCase):
    def serve(self, *statuses):
        """Answer each request with the next status; returns the URL and the requests seen."""
        left, seen = list(statuses), []

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                seen.append(self.path)
                self.send_response(left.pop(0))
                self.send_header('Content-Length', '2')
                self.end_headers()
                self.wfile.write(b'ok')

            def log_message(self, *args):
                pass

        server = HTTPServer(('127.0.0.1', 0), Handler)
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        return f'http://127.0.0.1:{server.server_port}/file.pdf', seen

    def test_temporary_errors_are_retried(self):
        for status in (408, 429, 503):
            with self.subTest(status=status):
                url, seen = self.serve(status, 200)
                self.assertEqual(phone_pack.get(url, retries=2, delay=0), b'ok')
                self.assertEqual(len(seen), 2)

    def test_missing_file_fails_at_once(self):
        for status in (403, 404, 410):
            with self.subTest(status=status):
                url, seen = self.serve(status, 200)
                with self.assertRaisesRegex(OSError, f'HTTP {status}'):
                    phone_pack.get(url, retries=2, delay=0)
                self.assertEqual(len(seen), 1)


if __name__ == '__main__':
    unittest.main()
