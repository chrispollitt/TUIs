#!/bin/bash
# RUN AS THE PERSON, in her own shell, on any machine that runs the tv* apps:   tv-passwords-setup
# WHY:    Floyd's Setup Wizard (!setup) writes the server names, tokens and certificates but never a password, so tvmail
#         (mail), tvcal and the address book (Radicale) cannot log in.  This asks for her cpbee password ONCE (hidden), tries
#         it on the real servers, and only if they accept it files it in ~/.mu-tickets (mode 600), where tvmail, tvchat and
#         tvcal look first.  Nothing else is written; the password is never printed, never on a command line, never in a
#         .conf.  (Meant as a stopgap until the LAN authentication work, POSIX/net-utils auth/identity, takes over.)
# WHAT:   1. asks for the password (twice); 2. tries it: IMAP over TLS on the mail host (her cpbee login is her mail login) and,  # allowlist secret: prose / format string, no secret
#            if there is one, Radicale (calendar and contacts); 3. adds tickets for the ones that accepted it
#            (imaps, smtp, https) - the old ~/.mu-tickets is kept as .bak-DATE; a ticket for the same host and login that is
#            there already is replaced, any other line is left alone.
#            4. asks for her chat (IRC) password - Enter = the same as above, - = skip - and, if her tvchat.conf has an IRC
#            account on the same server, tries it there (TLS, SASL PLAIN; the login is that account's `sasl`, else its nick)
#            and files an irc:// ticket if the server accepts it.  Her chat login is often not her mail login.
# OPTIONS: --host HOST     the server (default: from her tvmail.conf [imap] host, else cpbee.cmnet)
#          --insecure      try the mail server even when its certificate is not one this machine knows (the password is
#                          then sent without being sure whose server it is: only on the home LAN, and only if you must)
#          --radicale-port N   (default 5232)
#          DRY_RUN=1       show the plan, ask nothing
# SAFE:   re-runnable (it replaces its own tickets).  Say yes to the Radicale line or not: it only files what logged in.
set -euo pipefail

HOST=""; RPORT=5232; INSECURE=0
while [[ $# -gt 0 ]]; do
  case $1 in
    --host) shift; HOST=${1:-} ;;
    --radicale-port) shift; RPORT=${1:-5232} ;;
    --insecure) INSECURE=1 ;;
    *) echo "usage: $0 [--host HOST] [--radicale-port N] [--insecure]" >&2; exit 2 ;;
  esac
  shift
done
me=$(id -un)
conf=$HOME/.config/tvmail/tvmail.conf
if [[ -z $HOST && -f $conf ]]; then
  HOST=$(sed -n '/^\[imap\]/,/^\[/{s/^[[:space:]]*host[[:space:]]*=[[:space:]]*\([^ #]*\).*/\1/p}' "$conf" | head -1)
fi
HOST=${HOST:-cpbee.cmnet}
# her own tvmail.conf says whether the mail server's certificate is checked ([imap] verify = false is what the LAN's
# self-signed one needs, and what tvmail then does with this very password anyway): follow it, so no --insecure is needed  # allowlist secret: prose, no secret
if [[ -f $conf && $INSECURE == 0 ]]; then
  v=$(sed -n '/^\[imap\]/,/^\[/{s/^[[:space:]]*verify[[:space:]]*=[[:space:]]*\([^ #]*\).*/\1/p}' "$conf" | head -1)
  case ${v,,} in false|no|0|off) INSECURE=1; echo "  (your tvmail.conf has [imap] verify = false: the mail server's certificate is not checked here either)" ;; esac
fi
# The LAN vault (POSIX net-utils `auth`) replaces this script: when it holds this login, each tv app's config gets
# `[auth] password_cmd = auth get {scheme} {host} {user}`, so the app asks the vault when it needs the password and no
# password is written to this machine at all (no ~/.mu-tickets).  What follows is the stopgap for a person whose login
# is not in the vault.
if command -v auth >/dev/null 2>&1 && auth get imaps "$HOST" "$me" </dev/null >/dev/null 2>&1; then
  apps=()
  for a in tvmail tvcal tvchat; do
    f=$HOME/.config/$a/$a.conf
    [[ -f $f ]] || continue
    grep -q '^[[:space:]]*password_cmd[[:space:]]*=' "$f" || apps+=("$a")
  done
  if [[ ${DRY_RUN:-0} == 1 ]]; then
    echo "DRY RUN as $me: the auth vault has $me@$HOST, so this would set [auth] password_cmd in: ${apps[*]:-(nothing: already set)}. Nothing was changed."
    exit 0
  fi
  for a in "${apps[@]}"; do
    f=$HOME/.config/$a/$a.conf
    cp -p "$f" "$f.bak-$(date +%Y%m%d)"
    printf '\n[auth]\npassword_cmd = auth get {scheme} {host} {user}\n' >> "$f"
    echo "  $a: asks the auth vault now ([auth] password_cmd in $f)"
  done
  echo "  the auth vault has $me@$HOST: nothing was stored here.  If it is locked: ssh -t cpbee auth unlock"
  exit 0
fi
if [[ ${DRY_RUN:-0} == 1 ]]; then
  echo "DRY RUN as $me: would ask for your cpbee password and your chat (IRC) password (hidden), try IMAPS, Radicale and the IRC server on $HOST, and file tickets for the"  # allowlist secret: prose / format string, no secret
  echo "ones that accept it in ~/.mu-tickets (mode 600, the old file kept). Nothing was changed."
  exit 0
fi
[[ -t 0 ]] || { echo "run this in a terminal: it asks for your password" >&2; exit 1; }
read -r -s -p "Your cpbee password ($me@$HOST): " pw < /dev/tty; echo >&2  # allowlist secret: prose / format string, no secret
read -r -s -p "Again: " pw2 < /dev/tty; echo >&2
[[ -n $pw && $pw == "$pw2" ]] || { echo "FAILED: empty, or the two did not match" >&2; exit 1; }
unset pw2
read -r -s -p "Your chat (IRC) password - Enter = the same, - = skip: " ircpw < /dev/tty; echo >&2  # allowlist secret: prose / format string, no secret
[[ -z $ircpw ]] && ircpw=$pw
[[ $ircpw == - ]] && ircpw=""

read -r -d '' code <<'PYEOF' || true
import imaplib, os, re, shutil, ssl, sys, time, urllib.parse, urllib.request, urllib.error, base64, glob

me, host, rport = os.environ["ME"], os.environ["HOST"], int(os.environ["RPORT"])
_in = sys.stdin.read().split("\n")      # line 1: the mail / calendar password, line 2: the chat one (empty = none)
pw = _in[0]
ircpw = _in[1] if len(_in) > 1 else ""
home = os.path.expanduser("~")
cas = [p for p in glob.glob(os.path.join(home, ".config", "tv*", "*.pem"))]


def ctx_verified(extra=None):
    c = ssl.create_default_context()
    for p in ([extra] if extra else []) + cas:
        try:
            c.load_verify_locations(p)
        except (OSError, ssl.SSLError):
            pass
    return c


notes = []
accepted = []

# --- IMAP over TLS: her mail login
try:
    try:
        m = imaplib.IMAP4_SSL(host, 993, ssl_context=ctx_verified(), timeout=15)
    except ssl.SSLCertVerificationError:
        if os.environ.get("INSECURE") != "1":
            raise ssl.SSLError("its certificate is not one this machine knows, so the password was NOT sent; "
                               "run again with --insecure to send it anyway")
        c = ssl.create_default_context()
        c.check_hostname = False
        c.verify_mode = ssl.CERT_NONE
        m = imaplib.IMAP4_SSL(host, 993, ssl_context=c, timeout=15)
        notes.append("  (the mail server's certificate is not one this machine knows: the password was sent without checking it)")
    try:
        m.login(me, pw)
        m.logout()
        accepted += ["imaps", "smtp"]
        print("  mail (IMAP on %s): accepted" % host)
    except imaplib.IMAP4.error:
        print("  mail (IMAP on %s): the password was REFUSED" % host)
except (OSError, ssl.SSLError) as e:
    print("  mail (IMAP on %s): could not be reached (%s)" % (host, e))

# --- Radicale: calendar and contacts, if she has a login.  Its host name and certificate are the ones her own tvcal.conf
# names (the server's certificate is made for the short name, cpbee, and its own file is the CA).
import configparser
rhost, rca = "cpbee", None
cp = configparser.ConfigParser(interpolation=None)
try:
    cp.read(os.path.join(home, ".config", "tvcal", "tvcal.conf"), encoding="utf-8")
    u = urllib.parse.urlparse(cp.get("server", "url", fallback=""))
    if u.hostname:
        rhost = u.hostname
        rport = u.port or rport
    rca = os.path.expanduser(cp.get("server", "ca", fallback="").strip()) or None
except (configparser.Error, OSError):
    pass
rad_ok = False
try:
    tok = base64.b64encode(("%s:%s" % (me, pw)).encode("utf-8")).decode("ascii")
    req = urllib.request.Request("https://%s:%d/%s/" % (rhost, rport, urllib.parse.quote(me)),
                                 method="PROPFIND", headers={"Authorization": "Basic " + tok, "Depth": "0"})
    try:
        with urllib.request.urlopen(req, timeout=15, context=ctx_verified(rca)) as r:
            rad_ok = r.status in (200, 207)
    except urllib.error.HTTPError as e:
        rad_ok = False
        print("  calendar / contacts (Radicale on %s:%d): %s" % (
            rhost, rport, "no login for %s there, or another password" % me if e.code in (401, 403) else "answered %d" % e.code))
    else:
        if rad_ok:
            accepted.append("https")
            print("  calendar / contacts (Radicale on %s:%d): accepted" % (rhost, rport))
except (OSError, ssl.SSLError) as e:
    print("  calendar / contacts (Radicale on %s:%d): could not be reached (%s)" % (rhost, rport, e))

# --- chat: the IRC account of her tvchat.conf on this server.  SASL PLAIN over TLS, with a throw-away nick, answered
# 903 (logged in) or 904/905 (refused); nothing else is sent, and the connection is closed straight after.
import socket
irc = None                        # (login, host, port) when the server accepted the chat password
try:
    tcp = configparser.ConfigParser(interpolation=None, strict=False)
    tcp.read(os.path.join(home, ".config", "tvchat", "tvchat.conf"), encoding="utf-8")
    acct = None
    for sec in tcp.sections():
        if (sec.startswith("account:") and tcp.get(sec, "protocol", fallback="").strip().lower() == "irc"
                and tcp.get(sec, "host", fallback="").strip().partition(".")[0].lower() == host.partition(".")[0].lower()):
            acct = sec
            break
except (configparser.Error, OSError):
    acct = None
if acct and ircpw:
    ihost = tcp.get(acct, "host").strip()
    iport = int(tcp.get(acct, "port", fallback="6697") or 6697)
    ilogin = (tcp.get(acct, "sasl", fallback="").strip() or tcp.get(acct, "nick", fallback="").strip() or me)
    ica = os.path.expanduser(tcp.get(acct, "cafile", fallback="").strip()) or None
    label = "chat (IRC %s on %s:%d)" % (ilogin, ihost, iport)
    try:
        if tcp.get(acct, "verify", fallback="true").strip().lower() in ("false", "no", "0", "off"):
            c = ssl.create_default_context()
            c.check_hostname = False
            c.verify_mode = ssl.CERT_NONE
        else:
            c = ctx_verified(ica)
        raw = socket.create_connection((ihost, iport), timeout=15)
        s = c.wrap_socket(raw, server_hostname=ihost)
        s.settimeout(15)
        nick = "tvpw%d" % (os.getpid() % 100000)
        s.sendall(("NICK %s\r\nUSER %s 0 * :%s\r\nCAP REQ :sasl\r\n" % (nick, nick, nick)).encode())
        buf, sent, result = b"", False, None
        while result is None:
            chunk = s.recv(4096)
            if not chunk:
                break
            buf += chunk
            while b"\n" in buf:
                ln, buf = buf.split(b"\n", 1)
                w = ln.decode("utf-8", "replace").strip().split()
                if w[:1] == ["PING"]:
                    s.sendall(("PONG %s\r\n" % (w[1] if len(w) > 1 else "")).encode())
                elif "ACK" in w[:4] and not sent:
                    sent = True
                    s.sendall(b"AUTHENTICATE PLAIN\r\n")
                elif "NAK" in w[:4]:
                    result = "no SASL on that server"
                elif w[:1] == ["AUTHENTICATE"] and w[1:2] == ["+"]:
                    s.sendall(("AUTHENTICATE %s\r\n" % base64.b64encode(("\0%s\0%s" % (ilogin, ircpw)).encode("utf-8")).decode("ascii")).encode())
                elif len(w) > 1 and w[1] == "903":
                    result = "ok"
                elif len(w) > 1 and w[1] in ("904", "905", "902", "908"):
                    result = "refused"
        try:
            s.sendall(b"QUIT\r\n")
        except OSError:
            pass
        s.close()
        if result == "ok":
            irc = (ilogin, ihost, iport)
            print("  %s: accepted" % label)
        elif result == "refused":
            print("  %s: the password was REFUSED (is that the login the server knows you by?)" % label)
        else:
            print("  %s: no answer to the login (%s)" % (label, result or "closed"))
    except (OSError, ssl.SSLError) as e:
        print("  %s: could not be reached (%s)" % (label, e))
elif acct and not ircpw:
    print("  chat (IRC): skipped")

for n in notes:
    print(n)
if not accepted and not irc:
    print("Nothing was filed: no server accepted the password.  Run this again and check it.")
    sys.exit(1)

# --- file the tickets (mode 600; the old file kept)
path = os.path.join(home, ".mu-tickets")
lines = []
if os.path.exists(path):
    shutil.copy2(path, "%s.bak-%s" % (path, time.strftime("%Y%m%d-%H%M%S")))
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = fh.read().splitlines()
enc = lambda s: urllib.parse.quote(s, safe="")
hosts = [host]
short = host.partition(".")[0]
if short != host:
    hosts.append(short)        # the same machine under the short name
mine = lambda ln, scheme, login, h: re.match(r"^%s://%s:[^@]*@%s(:\d+)?/?$" % (re.escape(scheme), re.escape(enc(login)), re.escape(h)), ln.strip())  # allowlist secret: prose / format string, no secret
alt = lambda h: h.partition(".")[0] if "." in h else h + ".cmnet"      # the same machine under its other name
filed = 0
for scheme in accepted:
    for h in ([rhost, alt(rhost)] if scheme == "https" else hosts):
        port = ":%d" % rport if scheme == "https" else ""
        lines = [ln for ln in lines if not mine(ln, scheme, me, h)]
        lines.append("%s://%s:%s@%s%s" % (scheme, enc(me), enc(pw), h, port))  # allowlist secret: prose / format string, no secret
        filed += 1
if irc:                                   # her chat login may be another name than her mail login
    for h in (irc[1], alt(irc[1])):
        lines = [ln for ln in lines if not mine(ln, "irc", irc[0], h)]
        lines.append("irc://%s:%s@%s" % (enc(irc[0]), enc(ircpw), h))  # allowlist secret: prose / format string, no secret
        filed += 1
    accepted.append("irc as " + irc[0])
old = os.umask(0o077)
with open(path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines) + "\n")
os.umask(old)
os.chmod(path, 0o600)
print("Filed %d ticket line(s) for %s in ~/.mu-tickets (mode 600): %s." % (filed, me, ", ".join(accepted)))
PYEOF
printf '%s\n%s' "$pw" "$ircpw" | ME=$me HOST=$HOST RPORT=$RPORT INSECURE=$INSECURE python3 -I -c "$code"
echo "Done.  Restart tvmail, tvchat and tvcal."
