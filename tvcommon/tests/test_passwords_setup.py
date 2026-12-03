#!/usr/bin/env python3
"""tv-passwords-setup.sh: the chat (IRC) step, against a small fake IRC server (TLS, SASL PLAIN).

    python3 tvcommon/tests/test_passwords_setup.py

The script asks on a terminal; its Python half is cut out of the heredoc and run here with the same environment and
stdin (line 1 the mail password, line 2 the chat one).  Mail and calendar point at closed ports, so only IRC answers.
"""
import base64
import os
import re
import shutil
import socket
import socketserver
import ssl
import subprocess
import sys
import tempfile
import threading
import unittest
import urllib.parse
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "tv-passwords-setup.sh"
CODE = re.search(r"<<'PYEOF' \|\| true\n(.*?)\nPYEOF\n", SCRIPT.read_text(encoding="utf-8"), re.S).group(1)
GOOD = "p@ss w0rd/%"   # allowlist secret: a test value


class FakeIRC(socketserver.StreamRequestHandler):
    def handle(self):
        want = self.server.accept_pw
        sasl = False
        for raw in self.rfile:
            w = raw.decode("utf-8", "replace").split()
            if not w:
                continue
            if w[0] == "CAP" and w[1] == "REQ":
                self.wfile.write(b":irc CAP * ACK :sasl\r\n" if self.server.sasl else b":irc CAP * NAK :sasl\r\n")
            elif w[0] == "AUTHENTICATE" and w[1] == "PLAIN":
                self.wfile.write(b"AUTHENTICATE +\r\n")
            elif w[0] == "AUTHENTICATE":
                _, login, pw = base64.b64decode(w[1]).decode("utf-8").split("\0")
                self.server.seen.append((login, pw))
                if login == self.server.login and pw == want:
                    self.wfile.write(b":irc 903 x :SASL authentication successful\r\n")
                else:
                    self.wfile.write(b":irc 904 x :SASL authentication failed\r\n")
            elif w[0] == "QUIT":
                return


class TestIrcStep(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not shutil.which("openssl"):
            raise unittest.SkipTest("no openssl to make a certificate")
        cls.tmp = Path(tempfile.mkdtemp())
        cls.pem = cls.tmp / "ca.pem"
        key = cls.tmp / "key.pem"
        r = subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", str(key), "-out", str(cls.pem),
                            "-days", "2", "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost"],
                           capture_output=True)
        if r.returncode:
            raise unittest.SkipTest("openssl could not make a certificate")
        cls.ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        cls.ctx.load_cert_chain(str(cls.pem), str(key))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def serve(self, login="michelle", pw=GOOD, sasl=True):
        class S(socketserver.ThreadingTCPServer):
            allow_reuse_address = True
            daemon_threads = True
            def get_request(s):
                c, a = super().get_request()
                return TestIrcStep.ctx.wrap_socket(c, server_side=True), a
        srv = S(("127.0.0.1", 0), FakeIRC)
        srv.accept_pw, srv.login, srv.sasl, srv.seen = pw, login, sasl, []
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        return srv

    def run_script(self, srv, mailpw, ircpw, chat_conf=None, tickets=None):
        home = Path(tempfile.mkdtemp(dir=str(self.tmp)))
        (home / ".config" / "tvchat").mkdir(parents=True)
        (home / ".config" / "tvcal").mkdir(parents=True)
        (home / ".config" / "tvcal" / "tvcal.conf").write_text("[server]\nurl = https://localhost:1/michelle/calendar/\n")
        (home / ".config" / "tvchat" / "tvchat.conf").write_text(chat_conf if chat_conf is not None else (
            "[account:cpbee_chat]\nprotocol = irc\nhost = localhost\nport = %d\ntls = true\nverify = true\ncafile = %s\n"
            "nick = michelle\nsasl = michelle\n" % (srv.server_address[1], self.pem)))
        if tickets:
            (home / ".mu-tickets").write_text(tickets)
        env = dict(os.environ, HOME=str(home), ME="michelle", HOST="localhost", RPORT="1", INSECURE="0")
        p = subprocess.run([sys.executable, "-I", "-c", CODE], input=("%s\n%s" % (mailpw, ircpw)).encode(), env=env,
                           capture_output=True, timeout=120)
        return p, home

    def tickets(self, home):
        f = home / ".mu-tickets"
        return f.read_text().splitlines() if f.exists() else []

    def test_accepted_chat_password_is_filed_as_an_irc_ticket(self):
        srv = self.serve()
        p, home = self.run_script(srv, "mailpw", GOOD)
        out = p.stdout.decode()
        self.assertEqual(p.returncode, 0, out + p.stderr.decode())
        self.assertIn("(IRC michelle on localhost:%d): accepted" % srv.server_address[1], out)
        self.assertEqual(srv.seen, [("michelle", GOOD)])
        t = self.tickets(home)
        self.assertIn("irc://michelle:%s@localhost" % urllib.parse.quote(GOOD, safe=""), t)  # allowlist secret: test value
        self.assertEqual([ln for ln in t if ln.startswith(("imaps", "smtp", "https"))], [])   # the mail server was not there
        self.assertEqual((home / ".mu-tickets").stat().st_mode & 0o077, 0)     # nothing for group or others (Cygwin shows 700)
        self.assertNotIn(GOOD, out + p.stderr.decode())

    def test_refused_password_files_nothing(self):
        p, home = self.run_script(self.serve(), "mailpw", "wrong")
        self.assertNotEqual(p.returncode, 0)
        self.assertIn("REFUSED", p.stdout.decode())
        self.assertEqual(self.tickets(home), [])

    def test_the_login_is_the_sasl_name_not_the_mail_login(self):
        srv = self.serve(login="michelle-houle")
        conf = ("[account:cpbee_chat]\nprotocol = irc\nhost = localhost\nport = %d\nverify = true\ncafile = %s\n"
                "nick = michelle\nsasl = michelle-houle\n" % (srv.server_address[1], self.pem))
        p, home = self.run_script(srv, "mailpw", GOOD, chat_conf=conf)
        self.assertEqual(p.returncode, 0, p.stdout.decode() + p.stderr.decode())
        self.assertTrue(any(ln.startswith("irc://michelle-houle:") for ln in self.tickets(home)))

    def test_skipped_or_no_irc_account_is_not_an_error_by_itself(self):
        srv = self.serve()
        p, home = self.run_script(srv, "mailpw", "")                       # "-" became an empty line
        self.assertIn("skipped", p.stdout.decode())
        self.assertEqual(srv.seen, [])
        p, home = self.run_script(srv, "mailpw", GOOD, chat_conf="[chat]\n")      # no IRC account at all
        self.assertEqual(srv.seen, [])

    def test_an_old_ticket_for_the_same_login_is_replaced_and_others_kept(self):
        srv = self.serve()
        old = "irc://michelle:oldpw@localhost\nirc://someone:keep@localhost\n"   # allowlist secret: test values
        p, home = self.run_script(srv, "mailpw", GOOD, tickets=old)
        t = self.tickets(home)
        self.assertEqual(p.returncode, 0, p.stdout.decode())
        self.assertNotIn("irc://michelle:oldpw@localhost", t)  # allowlist secret: test value
        self.assertIn("irc://someone:keep@localhost", t)  # allowlist secret: test value
        self.assertEqual(len([ln for ln in t if ln.startswith("irc://michelle:")]), 2)   # localhost and its other name


if __name__ == "__main__":
    unittest.main()
