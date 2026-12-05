# Installing tvmail

tvmail is two things: the **app** (`tvmail` + `tvmail-backend`) and the
**mail system** underneath it (Postfix, Dovecot, a puller, GNU Mailutils).
The app is built here. The mail system is set up by
[mail-setup](https://github.com/chrispollitt/POSIX/tree/main/mail-setup), a
separate project that tvmail pulls into `../tvcommon/third_party/` (shared with tvchat).

Contents:

1. Pick a role for each machine
2. Prerequisites
3. Master, step by step
4. Client, step by step
5. Cygwin / Windows notes
6. What the scripts do (reference)
7. Updating
8. Uninstalling and cleaning up
9. Troubleshooting

---

## 1. Pick a role for each machine

```
   ISP / web host  (POP3S in, SMTP submission out)
          ^  pull (pop-pull | getmail)        ^  relay (SASL + TLS)
          |                                   |
   +------+-----------------------------------+------+
   |  MASTER  - one Linux / Raspberry Pi box         |
   |  Postfix -> /var/mail/$USER <- Dovecot (IMAP)   |
   |  tvmail talks to Dovecot on localhost           |
   +-------------------------+-----------------------+
                             |  IMAP 993 (+143) / SMTP 25, 587
          +------------------+------------------+
          |  CLIENTS - laptop, WSL, Cygwin, VMs |
          |  tvmail in remote mode              |
          +-------------------------------------+
```

| role | how many | needs | OS |
|---|---|---|---|
| **master** | exactly one | Postfix, Dovecot, a puller, Mailutils, tvmail | Linux (Debian / Ubuntu / Raspberry Pi OS tested) |
| **client** | any number | tvmail; optionally Mailutils + a sendmail shim | Linux, macOS, BSD, Cygwin |

A single machine can be a master on its own; clients are optional.

## 2. Prerequisites

- `git`, `bash`, `python3` (3.6 or newer; 3.7 tested)
- To build: `cmake`, a C++17 compiler, `make`, ncurses(w) headers
- The master also needs:
  - `sudo`
  - your ISP's mail settings: the cPanel-style "Mail Client Configuration"
    text, with `Incoming Server:`, `Outgoing Server:`, `Username:`,
    `SMTP Port:` lines, saved to a file. Leave the password out; you'll be
    asked for it.

`./configure.sh` offers to install the build tools for you (apt, dnf, yum,
pacman, brew or Cygwin setup). By hand:

| system | command |
|---|---|
| Debian / Ubuntu / Pi | `sudo apt install git cmake g++ make python3 libncurses-dev` |
| Fedora | `sudo dnf install git cmake gcc-c++ make python3 ncurses-devel` |
| macOS | Xcode Command Line Tools, then `brew install cmake` |
| Cygwin | `setup-x86_64.exe -q -P git,cmake,gcc-g++,make,python3,libncurses-devel` |

## 3. Master, step by step

```bash
git clone https://github.com/chrispollitt/TUIs
cd TUIs/tvmail

./configure.sh --role master   # 1. build tools + the mail system (mail-setup wizard)
./build.sh                     # 2. fetch ../tvcommon/third_party/, build
./test.sh                      # 3. optional: all test layers (about 1-2 minutes)
./setup.sh                     # 4. install tvmail, write tvmail.conf
```

**1. `./configure.sh --role master`.** Every step is a yes/no question, so
you can skip what you already have. It asks about:

- **Build tools:** installs any that are missing.
- **Postfix:** local delivery into `/var/mail`, plus relaying outbound mail
  through your ISP. Give it the relay-info file; it asks for the password
  once and keeps it in `/etc/postfix/sasl_passwd` (mode 600), the only
  place it's ever stored.
- **LAN clients:** "Accept mail from LAN clients?" Say **yes** if other
  machines will send through this one (tvmail clients, the sendmail shim).
  Postfix then listens on all interfaces and trusts your LAN (worked out
  for you, e.g. `192.168.1.0/24`) on port 25 with no password. `--yes`
  never turns this on by itself; for unattended runs pass `--lan auto` (or
  `--lan 192.168.1.0/24`). Re-running without the flag keeps whatever is
  set; `--lan off` goes back to loopback-only.
- **Dovecot:** IMAP on 993 using the distro's self-signed certificate.
  INBOX is `/var/mail/$USER`, other folders live in `~/mail`, and
  Drafts/Sent/Trash/Junk/Archive are created for you. Say **yes** to
  "password login over plain IMAP (143)" only if `mail(1)` on your clients
  will use `imap://…:143`.
- **Puller:** `pop-pull` (tiny, nothing to install) or `getmail` (POP3S or
  IMAPS). Either way you get a `mail-pull` command in `~/bin` or
  `~/.local/bin`. It then asks **how often to pull** (default every 5
  minutes, `0` = only when you run it) and schedules it: a systemd `--user`
  timer (with lingering, so it keeps running after you log out), or a
  crontab line where there's no systemd (WSL, containers). Unattended:
  `--pull-every N`.
- **GNU Mailutils:** `mail(1)`, plus `~/.mail` and `~/.mu-tickets` pointed
  at this box.
- **Test messages:** through `mail(1)` and through sendmail.

**2. `./build.sh`.** Clones tvision and mail-setup into `../tvcommon/third_party/`,
then builds `build/tvmail`.

**3. `./test.sh`.** Runs the ctest layers; see `tests/README.md`.
`./test.sh -LE mail_setup` skips mail-setup's suites.

**4. `./setup.sh`.** Asks where to install: `/usr/local` (everyone, the default)
or `~/.local` (just you). Then it writes `~/.config/tvmail/tvmail.conf`.
On a box with Dovecot it knows it's the master and offers **`master`** (the
default). That writes a config that reads through this box's own Dovecot and
sends through its own Postfix:

```ini
[service]
mode = remote

[imap]
host   = localhost      # or the host your ~/.mail names, so ~/.mu-tickets matches
port   = 993
ssl    = true
user   = you
verify = false          # Dovecot's self-signed cert

[smtp]
host     = localhost
port     = 25
starttls = false
auth     = false        # Postfix trusts loopback
```

It then offers to file your login password in `~/.mu-tickets` (unless
it already has it): an `imaps://` and an `smtp://` line, login and password
percent-encoded, mode 600, the old file kept in `BAK/`. It also warns if nothing is pulling your
mail on a schedule, because in this mode F3 only files spam; the puller
timer from step 1 does the pulling.

Why not local mode on the master? Local mode makes tvmail edit
`/var/mail/$USER` directly while Dovecot is doing the same, and the two
don't lock the file the same way (`WARNINGS.txt`, Warning 2). If you answer
`local` anyway, `setup.sh` warns and asks again.

**Changing your mind later** (no need to re-run the whole wizard):

```bash
M=../tvcommon/third_party/POSIX/mail-setup/scripts
$M/configure-mail-pull.sh --timer 10         # pull every 10 min (pop-pull)
$M/configure-getmail.sh   --timer 10         # ...or switch to getmail
sudo $M/configure-sendmail-relay.sh --lan auto   # let LAN clients in
sudo $M/configure-sendmail-relay.sh --lan off    # ...or shut them out again
```

Only ever expose ports 25 and 993/143 to your LAN, never to the Internet.

## 4. Client, step by step

```bash
git clone https://github.com/chrispollitt/TUIs
cd TUIs/tvmail

./configure.sh --role client   # build tools; optional sendmail shim + Mailutils
./build.sh
./test.sh                      # optional
./setup.sh                     # install; answer "remote" and give the master's name
```

- **The sendmail shim** (offered by `configure.sh`) replaces
  `/usr/sbin/sendmail` with a small forwarder to the master's port 25. That
  lets anything on this box that calls `sendmail(8)` (cron, scripts) send
  mail. tvmail itself doesn't need it in remote mode. The master must
  accept the LAN (the "Accept mail from LAN clients?" question, or
  `--lan auto`).
- **Mailutils** (`~/.mail` + `~/.mu-tickets`): if you set it up, tvmail
  reads host, port and user from those files, so `tvmail.conf` only needs
  `mode = remote`.
- **Passwords never go in `tvmail.conf`.** Use `~/.mu-tickets`
  (`configure.sh` and `setup.sh` write it) or `$TVMAIL_IMAP_PASS` / `$TVMAIL_SMTP_PASS`.
  A `~/.netrc` is still read as a last fallback, but nothing writes one.
- **F3 on a client** files `***SPAM***`-tagged mail; pulling happens on the
  master.

Every setting, with comments: `configure/tvmail.conf.example`.

## 4a. Out of office (optional)

`File ▸ Out of office...` switches an automatic reply on and off. It has to
run where the mail *arrives*, so tvmail keeps one Sieve `vacation` script per
user on the master and edits it over ManageSieve (port 4190). It keeps
answering with tvmail closed.

**On the master, once, as root** (this covers every user on it):

```bash
cd tvmail && sudo ../tvcommon/third_party/POSIX/mail-setup/scripts/configure-sieve.sh   # --listen local for localhost only
```

That is mail-setup's `configure-sieve.sh` (its wizard offers it too, after
Dovecot). It installs Dovecot's Sieve parts, adds
`/etc/dovecot/conf.d/95-mail-setup-sieve.conf` (checked with `doveconf`, put
back if rejected; it replaces the `95-tvmail-sieve.conf` of tvmail 1.2.0
pre-releases), and sets Postfix's
`mailbox_command` to `dovecot-lda`, because Sieve only runs on mail Dovecot
delivers. Mail still lands in the same `/var/mail/<user>` that IMAP reads;
pop-pull, getmail and the sendmail shim all deliver through Postfix, so one
setting covers them. If Postfix already has a `mailbox_command` the script stops
and asks for `--force`.

**On each client:** nothing but the usual `~/.mu-tickets`
password. The ManageSieve login is the same account and password as IMAP; add a
`[sieve]` section to `tvmail.conf` only to override the host, `tls`, or
`addresses`. Check it with:

```bash
tvmail-backend vacation status        # "state: none"
tvmail-backend vacation addresses     # the address table described below
```

**The master's name has a dot.** Give Postfix on the master a fully qualified
`myhostname` (`cpbee.cmnet`, not `cpbee`). Every address it makes or rewrites -
local senders, bounces, a LAN client's `user@laptop` - is `user@` that name, and
Delta Chat (so tvchat's "Chat with sender" from tvmail) refuses an address
whose domain has no dot. `configure-sendmail-relay.sh` sets this for you, keeping
the short name in `mydestination` so mail addressed to it still arrives; check
it with `postconf myhostname`. Mail stored before the change keeps its
short-name headers.

**Several users (chris and michelle).** Each user logs into ManageSieve as
themselves and gets their own script in their own `~/sieve`, their own
`tvmail.conf`, and their own address list: switching chris's reply on does
nothing for michelle.

**Addresses: the "NAT table".** A master like cpbee hides behind a public
mailbox. It fetches `cwp@u-l.ca` over POP and hands the mail to a local user,
and Postfix rewrites local senders back to the public address on the way out
(`smtp_generic_maps`). Mail therefore arrives addressed to the *public*
address, and the Sieve vacation test only answers mail addressed to one of
*my* addresses, so the dialog's **Addresses** line must list it. tvmail fills it
in from, in order: `[sieve] addresses`, `[smtp] from`, the user in `~/.mail`'s
`mailer` URL, your own `user@host` line in `/etc/postfix/generic` (a
domain-wide `@host` line is shared by everyone, so it is not used), and the
local identity (`user@master`). Check the result before you save. For each local
user, give *their* public address: chris and michelle must not list each other's.
The reply goes out From the address the mail was sent to. Only people get it:
no-reply and monitoring senders, mailing lists, bulk and auto-generated mail
are skipped.

**Plus addressing instead.** If several users share *one* public mailbox,
give each a tagged address: mail for `cwp+chris@u-l.ca` and `cwp+michelle@u-l.ca`
lands in `cwp@u-l.ca`, and the part after the `+` says whose it is. Set
`[sieve] plus = true` (and optionally `tag =`, default the local user name) and
the table lists `cwp+chris@u-l.ca` in place of `cwp@u-l.ca` (`plus = both`
lists the two). This only changes what the vacation reply *answers*. Two other
pieces make the tag mean something, and both live in mail-setup: the fetch has
to sort mail to the local user named by the tag, and Postfix's generic map has
to send each user out as their tagged address (`chris@cpbee.cmnet  cwp+chris@u-l.ca`).
Mind where the host puts tagged mail: cPanel hosts such as u-l.ca deliver
`cwp+chris@u-l.ca` into an IMAP *folder* named `chris`, not the inbox, where POP
can't see it. mail-setup's `configure-getmail.sh --imap --plus-base ...` fetches
those folders; see its README, "Several users, one mailbox", and test the host
first with `tests/live/check-plus-addressing.py`.

Things that can stop it working: the message was not addressed to a listed
address (no reply, silently); only one Sieve script can be active, so tvmail
asks before replacing another; and the smarthost must accept the public
address as the sender of the reply.

**`tvmail-backend vacation status` times out** while 22, 25, 143 and 993 work:
a firewall on the master is dropping 4190. If the master is a router with a
default-drop nftables input chain, `configure-sieve.sh` prints the rule to add
(`nft add rule inet filter input iifname "lan0" tcp dport 4190 accept`, taken
from wherever IMAP is already accepted) and `--open-firewall` adds it; make it
permanent by adding 4190 to the 143/993 rule in your nftables file. A "connection
refused" instead means managesieve is not running (`ss -ltn | grep 4190`).

## 5. Cygwin / Windows notes

- Cygwin is **client only**: there's no Postfix or Dovecot package.
- `build.sh` patches tvision for Cygwin automatically
  (`patches/cygwin_patch.py`). `./clean.sh --all` removes the patched copy;
  the next build fetches and patches it again.
- GNU Mailutils is a normal Cygwin package (`mailutils`); `configure.sh`
  installs it through Cygwin's `setup-x86_64.exe`.
- Cygwin is the only way to run tvmail on Windows: there is no native
  (mingw) build any more. Use it from mintty or another Unix-style terminal.
- Run the scripts from a Cygwin shell (mintty or `bash -l`). Git Bash/MSYS
  is not supported.
- **`CMake Error: Could not find CMAKE_ROOT ... /share/cmake-4.4.4`** (note
  the missing `/usr`) means cmake was launched as `/bin/cmake`. `/bin` and
  `/usr/bin` are the same Windows directory, but `/usr/bin` is a separate
  mount and `/bin` is not, so cmake sees different prefixes and looks for
  its modules in `/share` instead of `/usr/share`. Put `/usr/bin`, not
  `/bin`, in `PATH` (check `/etc/profile.d/*.sh` and `~/.bashrc`); stock
  Cygwin already does. Check with `type cmake`: it should say `/usr/bin/cmake`.
- **Antivirus that scans HTTPS (Norton, Kaspersky, ESET, Avast, ...)** causes
  two problems. Windows' built-in Defender does neither.
  - **`curl: (60) SSL certificate ... unable to get local issuer
    certificate`** (curl, git or pip fetching anything over HTTPS). The
    antivirus re-signs every HTTPS connection with its own root certificate.
    Windows trusts that root; Cygwin's `ca-certificates` doesn't. Confirm
    with `curl -vI https://ftp.gnu.org 2>&1 | grep issuer`: a vendor name
    (e.g. `Norton Web/Mail Shield Root`) instead of a real CA means you're
    being intercepted. Copy the root into Cygwin's trust store once. In
    PowerShell (adjust the name to match your antivirus, and the path if
    Cygwin isn't in `C:\cygwin`):

    ```powershell
    $c = Get-ChildItem Cert:\LocalMachine\Root | Where-Object Subject -match 'Norton Web/Mail Shield Root' | Select-Object -First 1
    $b64 = [Convert]::ToBase64String($c.RawData, 'InsertLineBreaks')
    "-----BEGIN CERTIFICATE-----`n$b64`n-----END CERTIFICATE-----" | Set-Content -Encoding ascii C:\cygwin\etc\pki\ca-trust\source\anchors\antivirus-root.crt
    ```

    then, in Cygwin, `update-ca-trust`. This also fixes git, pip and
    anything else using HTTPS from Cygwin. Don't use `curl -k`.
  - **Slow builds / "Suspicious file detected" popups.** Compiler probes
    (cmake's, and autoconf's `conftest.exe` if you build anything from
    source) produce many tiny new executables, and the antivirus scans and
    uploads each one. It's harmless, just slow. Excluding `C:\cygwin\tmp` (or all of
    `C:\cygwin`) from real-time scanning fixes it; do that only on a
    machine you own.
- In Windows Terminal, a Cygwin tab that starts `bash` directly runs on Cygwin's
  own console, which loses terminal replies and (over ssh) key input; see
  `../tvcommon/README.md` (Windows Terminal over ssh). `wincygterm` (CWPutils/toolbox) gives the shell a
  real pty instead.

## 6. What the scripts do (reference)

| script | when | what |
|---|---|---|
| `configure.sh` | once per machine, before building | build tools, then mail-setup's wizard (`--role`, `--puller`, `-y`, `--assume-no`) |
| `../tvcommon/third_party.sh` | run for you by build/configure | clones `../tvcommon/third_party/tvision` (and patches it) and `../tvcommon/third_party/POSIX` (mail-setup and chat-setup only), both shared with tvchat; `--update` pulls both |
| `build.sh` | after every change / update | third_party, Cygwin patch, cmake build |
| `test.sh` | optional | build + ctest: backend_unit, backend_pipe, e2e_tui, install_roundtrip, mail_setup |
| `setup.sh` | once, then after rebuilds | install (asks the prefix, or `--prefix`), write tvmail.conf, smoke tests |
| `install.sh` | quick reinstall | `cmake --install` into `/usr/local` (sudo if needed), no questions |
| `uninstall.sh` | to remove tvmail | see section 8 |
| `clean.sh` | to start a build over | see section 8 |
| `all.sh` | development | build, test, install, run with `--trace`, report |
| `Makefile` | habit | `make`, `make test`, `make install`, `make clean`, `make distclean` just call the scripts above (it's a CMake project; there's no real make build) |

mail-setup's own scripts live in `../tvcommon/third_party/POSIX/mail-setup/scripts/`.
Each one runs on its own and takes `--help`; see that project's README.

Environment overrides:

| variable | effect |
|---|---|
| `MAIL_SETUP_DIR` | use your own mail-setup checkout instead of `../tvcommon/third_party/POSIX` |
| `MAIL_SETUP_REPO`, `TVISION_REPO` | clone from somewhere else |
| `TVMAIL_CONF` | another tvmail.conf |
| `TVMAIL_MODE` | `local` / `remote` for one run |
| `TVMAIL_PULL` | what F3 runs on a local-mode master (default `mail-pull`) |

## 7. Updating

```bash
git pull
../tvcommon/third_party.sh --update      # newer tvision + mail-setup
./build.sh
./setup.sh --prefix ~/.local   # or ./install.sh for /usr/local
```

Re-running `configure.sh` is safe: every step asks first. Files it rewrites
wholesale (`~/.mail`, `~/.mu-tickets`, `mailpull.conf`, `getmailrc`, the
Dovecot drop-in, `/usr/sbin/sendmail`) are backed up as `*.bak.<date>` or
`*.orig.<date>`. Postfix settings are changed in place with `postconf -e`.

## 8. Uninstalling and cleaning up

```bash
./uninstall.sh -n          # show what's installed in ~/.local and /usr/local
./uninstall.sh             # remove it (asks first; sudo if needed)
./uninstall.sh --purge     # ...and offer to remove ~/.config/tvmail/
./clean.sh                 # remove build/, dist/, logs, __pycache__/
./clean.sh --all           # ...and ../tvcommon/third_party/ (fetched again on the next build)
```

`uninstall.sh` removes only tvmail. The mail system (Postfix, Dovecot,
pullers, `~/.mail`, `~/.mu-tickets`, `~/.netrc`) stays, because `mail(1)`
uses it too. The one exception is a `pop-pull` that older tvmail versions
installed next to `tvmail`: it offers to remove that, unless a `mail-pull`
still runs it. To remove the mail system itself, use your package manager
(`apt remove postfix dovecot-imapd getmail6 mailutils`) and delete
`/etc/dovecot/conf.d/99-mail-setup.conf`.

## 9. Troubleshooting

| symptom | fix |
|---|---|
| `CERTIFICATE_VERIFY_FAILED` | a LAN cert from your own CA: `cafile = …` (its CA file; `~` works) under `[imap]` and `[smtp]`; a self-signed one: `verify = false` there instead |
| Cygwin: `curl: (60) ... unable to get local issuer certificate` | your antivirus is intercepting HTTPS; trust its root in Cygwin (section 5) |
| F3: "no mail puller found" | on the master: run `configure.sh` (or a mail-setup puller script) so `mail-pull` exists and is on `$PATH` |
| F3 on the master only files spam | you're in remote mode (as recommended); pulling is the timer's job: `crontab -l` or `systemctl --user list-timers mail-pull.timer` |
| the timer never runs (WSL) | cron isn't started there: `sudo service cron start` |
| a client can't read mail: IMAP connects time out (SMTP on 25 works), Dovecot's log never shows the client | the master's firewall (nftables/ufw/iptables, default-drop) isn't letting the LAN reach 993/143; Dovecot itself is fine. Allow them from the LAN interface only, e.g. nftables: `iifname "lan0" tcp dport { 143, 993 } accept`. Test with `ssh -L 1143:localhost:143 master` to prove Dovecot works |
| a client can't send | the master's Postfix is loopback-only: on the master, `sudo ../tvcommon/third_party/POSIX/mail-setup/scripts/configure-sendmail-relay.sh --lan auto` |
| mail reaches the master's Postfix but not `/var/mail` | `sudo postqueue -p`; "alias database unavailable" → re-run `configure-sendmail-relay.sh` (it pins `alias_maps`) |
| `build.sh`: couldn't fetch mail-setup | only a warning; the build continues. Check network/GitHub, or set `MAIL_SETUP_DIR` |
| check a master end to end | `sudo MAIL_SETUP_E2E_USER=$USER bash ../tvcommon/third_party/POSIX/mail-setup/tests/e2e/e2e_master.sh` |
| slow folder switching | tvmail is talking to a WAN IMAP host; see `WARNINGS.txt`, Warning 3 (use a LAN master) |

More: `README.md` (usage), `man tvmail`, `man tvmail-backend`,
`WARNINGS.txt`, `tests/README.md`.
