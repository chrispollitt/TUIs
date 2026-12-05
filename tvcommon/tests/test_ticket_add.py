#!/usr/bin/env python3
"""ticket-add.sh (what tvmail/setup.sh's file_ticket uses instead of writing a ~/.netrc), and that the backends find
what it files.

    python3 tvcommon/tests/test_ticket_add.py

add_ticket writes one URL line per scheme (login and secret percent-encoded, mode 600, the old file in
BAK/ with the 3 newest kept, the new line after any `# BEGIN auth` ... `# END auth` block).  The round trip then reads
them with tvmail-backend's _mu_ticket_pass and tvchat-backend's find_password_where - the lookups the apps use.
"""
import importlib.machinery
import importlib.util
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
COMMON = HERE.parent
ROOT = COMMON.parent
LIB = COMMON / "ticket-add.sh"
SETUP = ROOT / "tvmail" / "setup.sh"
PW = 'p w"q@r:s%é'   # allowlist secret: a test value that needs every kind of encoding
ENC = "p%20w%22q%40r%3As%25%C3%A9"


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


@unittest.skipUnless(shutil.which("bash") and shutil.which("python3"), "needs bash and python3")
class TestAddTicket(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.f = self.tmp / ".mu-tickets"

    def add(self, login, host, *schemes, pw=PW, path=None):
        return subprocess.run(["bash", "-c", '. "$1"; shift; add_ticket "$@"', "x", str(LIB), str(path or self.f), login, host, *schemes],
                              input=pw, capture_output=True, text=True)

    def lines(self):
        return self.f.read_text(encoding="utf-8").splitlines()

    def test_line_per_scheme_encoded_mode_600(self):
        r = self.add("a b", "mailhost", "imaps", "smtp")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.lines(), ["imaps://a%20b:" + ENC + "@mailhost", "smtp://a%20b:" + ENC + "@mailhost"])  # allowlist secret: test values
        self.assertIn(oct(self.f.stat().st_mode & 0o777), ("0o600", "0o700"))   # Cygwin may show 700
        self.assertFalse((self.tmp / "BAK").exists(), "no backup of a file that was not there")
        self.assertNotIn(PW, r.stdout + r.stderr)

    def test_new_line_after_the_auth_block_others_kept_same_login_replaced(self):
        self.f.write_text("\n".join([
            "# BEGIN auth (written by auth render; edit the vault, not this block)",
            "https://u:vaultpw@cal",   # allowlist secret: test values
            "# END auth",
            "irc://n:old@ircs.lan",   # allowlist secret: test values
            "imaps://other:keep@mailhost", ""]), encoding="utf-8")  # allowlist secret: test values
        before = self.f.read_text(encoding="utf-8")
        self.assertEqual(self.add("n", "ircs.lan", "irc", pw="new").returncode, 0)
        self.assertEqual(self.lines(), [
            "# BEGIN auth (written by auth render; edit the vault, not this block)",
            "https://u:vaultpw@cal",   # allowlist secret: test values
            "# END auth",
            "imaps://other:keep@mailhost",  # allowlist secret: test values
            "irc://n:new@ircs.lan"])  # allowlist secret: test values
        baks = sorted((self.tmp / "BAK").glob("mu-tickets.*"))
        self.assertEqual(len(baks), 1)
        self.assertEqual(baks[0].read_text(encoding="utf-8"), before)

    def test_three_newest_backups_kept_and_reruns_do_not_duplicate(self):
        for i in range(6):
            self.assertEqual(self.add("n", "h", "irc", "smtp", pw="p%d" % i).returncode, 0)
        self.assertEqual(len(list((self.tmp / "BAK").glob("mu-tickets.*"))), 3)
        self.assertEqual(len(self.lines()), 2)
        self.assertEqual(self.lines()[0], "irc://n:p5@h")  # allowlist secret: test value

    def test_an_empty_password_writes_nothing(self):
        r = self.add("n", "h", "irc", pw="")
        self.assertNotEqual(r.returncode, 0)
        self.assertFalse(self.f.exists())

    def test_backends_find_what_was_filed(self):
        self.assertEqual(self.add("chris", "cpbee", "imaps", "smtp").returncode, 0)
        self.assertEqual(self.add("chris-pollitt", "cpbee", "irc", pw="ircpw").returncode, 0)
        os.environ["TVMAIL_MU_TICKETS"] = str(self.f)
        self.addCleanup(os.environ.pop, "TVMAIL_MU_TICKETS", None)
        tm = load("tvmail_backend", ROOT / "tvmail" / "backend" / "tvmail-backend")
        self.assertEqual(tm._mu_ticket_pass("imaps", "cpbee", "chris"), PW)
        self.assertEqual(tm._mu_ticket_pass("smtp", "cpbee", "chris"), PW)
        tc = load("tvchat_backend", ROOT / "tvchat" / "backend" / "tvchat-backend")
        self.assertEqual(tc.find_password_where("cpbee", "cpbee", "chris-pollitt", "irc")[0], "ircpw")
        self.assertEqual(tc.find_password_where("cpbee", "cpbee", "chris", "imap")[0], PW)   # Delta Chat asks for imap
        self.assertIsNone(tc.find_password_where("cpbee", "cpbee", "someone", "irc")[0])


@unittest.skipUnless(shutil.which("bash") and shutil.which("python3"), "needs bash and python3")
class TestSetupShFileTicket(unittest.TestCase):
    """tvmail/setup.sh's own file_ticket, cut out of the script and run with a stand-in readsecret."""

    def test_file_ticket_files_imaps_and_smtp_and_writes_no_netrc(self):
        text = SETUP.read_text(encoding="utf-8")
        func = re.search(r"^file_ticket\(\) \{.*?^\}\n", text, re.S | re.M).group(0)
        self.assertNotIn(".netrc", func)
        home = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, home, True)
        script = ('. "$1"; log() { :; }; warn() { echo "WARN: $*" >&2; }; readsecret() { printf "%s\\n" "$PW"; }\n'
                  + func + 'file_ticket cpbee chris')
        r = subprocess.run(["bash", "-c", script, "x", str(LIB)], capture_output=True, text=True,
                           env=dict(os.environ, HOME=str(home), PW=PW, TVMAIL_MU_TICKETS=""))
        self.assertEqual(r.returncode, 0, r.stderr)
        t = home / ".mu-tickets"
        self.assertEqual(t.read_text(encoding="utf-8").splitlines(),
                         ["imaps://chris:%s@cpbee" % ENC, "smtp://chris:%s@cpbee" % ENC])  # allowlist secret: test values
        self.assertFalse((home / ".netrc").exists())
        self.assertNotIn(PW, r.stdout + r.stderr)

    def test_setup_sh_never_writes_a_netrc(self):
        text = SETUP.read_text(encoding="utf-8")
        self.assertIsNone(re.search(r"machine %s login|>> *\"?\$netrc|write_netrc", text))
        self.assertIn('. "$here/../tvcommon/ticket-add.sh"', text)


if __name__ == "__main__":
    unittest.main()
