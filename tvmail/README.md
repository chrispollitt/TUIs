# tvmail

A **Turbo Vision** mail client for a local Unix mailbox — dropdown menus,
dialog boxes with drop shadows, the cyan desktop, `F10` for the menu bar.
Built on [magiblot/tvision](https://github.com/magiblot/tvision), the modern C++
port of Borland's Turbo Vision. It is 2026. This is fine.

See [WHY.md](WHY.md) for the twenty-year excuse.

**Installing:** see [INSTALL.md](INSTALL.md). It covers the master/client
setup, the mail system (via mail-setup), building, updating and uninstalling.
The Install section below is a short summary.

![tvmail in a terminal: the folders table (Folder, Total, New) on the left, the message list top right, the message below, the menu bar and F-key line](images/tvmail.png)

## What it is

The **face** only. Every mail-format operation — mbox parsing, MIME decode,
compose, send, delete, drafts, address book — lives in a small **stdlib-only
Python helper**, `tvmail-backend`, that the C++ app shells out to. The TUI
stays tiny; the backend is useful on its own (see below).

It is a friendlier face on the **same mailbox `mail(1)` uses**, not a walled
garden — see *mail(1) interoperability* below.

## Modes

`tvmail-backend` runs in one of two modes, chosen by
`~/.config/tvmail/tvmail.conf` (copy [`configure/tvmail.conf.example`](configure/tvmail.conf.example)):

| mode | what it talks to |
|---|---|
| **local** | on-disk mbox files + local `sendmail(8)` — the host that owns the mailstore |
| **remote** | IMAP for reading, SMTP submission for sending — every other machine |

`mode` must be `local` or `remote`; unset (or no `tvmail.conf` at all) defaults
to **local**, so the master needs no config file — a client must set
`mode = remote` explicitly. `$TVMAIL_MODE` overrides one run. Host/port/user
left unset in `tvmail.conf` fall back to GNU Mailutils' own `~/.mail`, and
passwords come from the `password_cmd` if you set one (below), else `~/.mu-tickets` (mode 0600; `setup.sh` files it; a `~/.netrc` is read only as a last fallback) — never `tvmail.conf`. In remote mode the folder shorthands map to
IMAP folders (`spool→INBOX`, `mbox→Archive`, `trash→Trash`, `drafts→Drafts`,
`sent→Sent`, `spam→Junk`, tunable in `[folders]`); `dead.letter` stays a local
file. **F3** on a client doesn't pull (the master does that) — it files
`***SPAM***`-tagged messages into the spam folder. The C++ UI is identical in
both modes.

**Passwords from a vault (`password_cmd`).** An option, off by default: with
`[auth] password_cmd = auth get {scheme} {host} {user}` in `tvmail.conf`, tvmail-backend asks
that command for the IMAP, SMTP, ManageSieve and NNTP passwords (`auth` is the vault client of
`POSIX/net-utils`; it prints the secret and exits 1 for "none" or 4 for "locked"). `{scheme}`,
`{host}` and `{user}` are filled in per service (`imaps`, `smtp`, `sieve`, `nntp`), and an empty
`{user}` leaves its word out. A `password_cmd` under `[imap]`, `[smtp]`, `[sieve]` or `[news]`
overrides `[auth]`'s for that service, and `$TVMAIL_PASSWORD_CMD` for one run. The command is
split like a shell would but no shell runs it, its error output is dropped, and it is given 15 s.
The order is `$TVMAIL_IMAP_PASS` (…), the command, `~/.mu-tickets` (then, last, `~/.netrc`): a command that
finds nothing (vault locked, no record) falls through to the files, so tvmail still runs alone.

## Plumbing

A typical setup: **one master host** owns the mailstore; the laptop / WSL / VMs
are remote clients.

- **Master** — Postfix delivering local mail to `/var/mail/$USER` and relaying
  outbound through an authenticated TLS smarthost, Dovecot serving IMAP over
  the same mbox files, and a puller — **`pop-pull`** or **getmail** — fetching
  replies back. All of it is set up by
  [**mail-setup**](https://github.com/chrispollitt/POSIX/tree/main/mail-setup),
  a separate project that `./configure.sh` fetches into
  `../tvcommon/third_party/POSIX/mail-setup` (see [INSTALL.md](INSTALL.md)). Its `mail-pull` wrapper
  runs whichever puller you picked, on the schedule the wizard asks for
  (systemd timer, or cron where there's none). On the master itself tvmail
  reads through Dovecot too: `./setup.sh` spots Dovecot and writes that
  config, never local mode beside it (`WARNINGS.txt`, Warning 2). So F3
  there files spam and the timer does the pulling. Follow each pull with
  `tvmail-backend purge spool --subject "***SPAM***" --to-folder spam` (over
  `localhost` IMAP, so Dovecot owns the move) and spam is filed for every
  client automatically.
- **Clients** — just `tvmail` + `tvmail-backend` in remote mode. `[smtp] from`
  fixes the sender identity so the master relays without any server-side
  rewrite. Clients send through the master once its Postfix accepts the LAN
  (answer yes to "Accept mail from LAN clients?", or `--lan auto`); then
  `[smtp] port = 25` / `auth = false` works.
- The master role needs Postfix, so it's Linux/Pi only. Cygwin has no Postfix
  package and is never a master — point it at a Linux master as a client
  instead (`./configure.sh --role client`).
- No credentials live anywhere in this project.

## Floyd, the assistant

**File > Floyd, the assistant... (F7)** opens a small transcript over an input line. Type to him;
the work is done by `tvmail-backend floyd`, so he can do exactly what the menus can, and anything
that deletes mail shows a count and waits for `yes`.

| say | he does |
| --- | --- |
| `unread` | the inbox count and the newest unread subjects |
| `triage` | the unread mail that looks like it is from people (not `noreply`, newsletters, receipts) |
| `find mail from alice about invoice last week [in archive]` | searches a folder by sender, subject and date |
| `archive` / `archive older than 30 days` | moves **read** inbox mail older than 90 days (or N) to the archive; unread is never touched; asks first |
| `empty trash` | says how many, then deletes them for good on `yes` |
| `unset ooo` (`ooo` for the state) | switches the out-of-office reply off |
| `counts` | every folder's total and unread |
| `calc 12*7`, `convert 5 km to mi`, `time in Tokyo`, `todo add X`, `note X` | small useful things; the to-dos and notes are kept between sessions |
| `level [off\|minimal\|helpful\|chatty\|clippy]` | how much he does (`[floyd] level` in tvmail.conf sets the default) |

At **clippy** he also volunteers, as a toast after a pull brings mail and in his window when it
opens, what looks worth doing ("Floyd not clippy but your out-of-office reply is still on"); at the
lower levels he says nothing unasked. His levels, calculator and conversions are shared with
tvchat's Floyd (`../tvcommon/py/tvfloyd.py`).

## Notifications

Messages that need no answer ("Message sent", "Saved to ...", errors) are **toasts** - a note at
the bottom right that takes no key and goes away by itself. Window > Notification history keeps
them. Questions (delete? save changes?) are still boxes.
In remote (IMAP) mode the server does the fetching, so the check is just the spam sweep and an IMAP count; locally it also runs the puller. tvmail checks quietly in the background every `[ui] check` seconds (default 300, 0 = never); the
pull files spam, and if it left new mail in the inbox a toast says how many. `[ui] beep = y` adds a
BEL, which a terminal turns into a beep or a window flash (default off).

## Configuration

File > Edit configuration... opens `tvmail.conf` in a window (a new file starts as the shipped
example). **F9** verifies what is in it - the mode, the ports, whether a password can be found
for the IMAP login - without connecting to anything, **F8** verifies, saves (the old file is
kept beside it) and has the backend start afresh on it, **Ctrl-S** only saves.

## Platforms

Builds and runs natively on **Linux** (including Raspberry Pi and WSL),
**macOS** and the **BSDs**; the app is a normal ncurses program and the backend
is pure‑stdlib Python 3. **Cygwin** works too, with a small tvision patch (see
[INSTALL.md](INSTALL.md), section 5) — as a client only, and it is the only way to
run on Windows: there is no native (mingw) build. Setting up the mail *master* (Postfix + Dovecot)
is Linux-only; the pullers and client setup are portable, and the app itself
runs the same everywhere.

## Install

```bash
./configure.sh      # a wizard: build tools, then the mail system (mail-setup)
./build.sh          # fetches and patches Turbo Vision, builds
./setup.sh          # installs (/usr/local, or ~/.local if you say so), writes tvmail.conf
```

You need `cmake`, a C++17 compiler, ncurses(w) headers, `git` and a Python 3
(3.6 or newer), plus an MTA for sending (`sendmail`, `msmtp`, or `$SENDMAIL`).
[INSTALL.md](INSTALL.md) has the whole walkthrough: picking a role for each
machine, the prerequisites per system, the master and client steps, Cygwin,
updating, uninstalling
(`./uninstall.sh`), and troubleshooting.

## Run

```bash
tvmail
```

Both programs accept `--help` and `--version`. `--debug [FILE]` writes
diagnostic logging (default `debug.tvmail.log`); `--trace [FILE]`
writes profiling data (default `trace.tvmail.log`). The backend trace is standard `cProfile` data;
the frontend trace is Chrome Trace Event JSON. When these flags are passed to
`tvmail`, the backend receives them too, using a distinct filename: `debug.tvmail.backend.log` or
`trace.tvmail.backend.log`. After a `--trace` run, `./trace.sh
[FILE [BACKEND_FILE]]` runs the matching profiler on each (cProfile's `pstats`
for the backend, a hot-spot summary for the frontend JSON) and prints the top
entries.

`tvmail-backend` must be reachable from the shell tvmail invokes; the install
step above puts it on `PATH`. Otherwise:
`PATH="$PWD/backend:$PATH" ./build/tvmail`.

## Tests

`./test.sh` builds and runs every layer through ctest, with no network and no
real account. [tests/README.md](tests/README.md) says what each layer covers
and how to run one.

## The panes

| pane | what |
|---|---|
| **Services** (top left) | the places to read from: Mail, and with their `tvmail.conf` sections Lists and Usenet (see [SERVICES-DESIGN.md](SERVICES-DESIGN.md)); shown when there is more than one, or from **View ▸ Services pane** |
| **Folders** (left) | the selected service's folders: for Mail, the mailboxes below |
| **Messages** (top right) | the selected folder's messages |
| **Message body** (bottom right) | decoded headers + text of the highlighted message |

Which services there are is `[services] order = mail` in `tvmail.conf` (the default; a name nobody
implements yet is left out). With only one, the Services pane is hidden and the window is three panes.

`Tab` / `Shift-Tab` move between panes, in the order Services → Folders → Messages →
Message body; the active pane's heading is shown `[ bracketed ]` and
highlighted. Arrows / `PgUp` / `PgDn` / `Home` / `End` / `Space` move within
whichever pane is active — including scrolling the body. Moving the highlight
in **Folders** reloads the message list; moving it in **Messages** loads the
body. `Enter` on a message jumps focus to the body pane.

## Usenet

With `[news] host = ...` in `tvmail.conf` (see `configure/tvmail.conf.example`) the Services pane lists **Usenet**, read
from an NNTP server on your LAN. Its folders are the groups you subscribe to, with the number of new articles; the
Messages pane shows the group's newest `window` articles (default 500) in threads - **View ▸ Threads** for a flat list,
**Message ▸ Usenet ▸ Load older articles** for more. What you have read is kept in `~/.local/share/tvmail/newsrc-HOST`,
a classic `.newsrc`. **Ctrl-R** is a followup (Newsgroups, References and the quote filled in), **Ctrl-N** a new article in
the group, **F2** posts it. **Message ▸ Usenet** subscribes to a group by name or from the list of every group on the
server, unsubscribes, and catches up (marks a group read). Delete, Move to, Purge and Forward are for mail only.
The NNTP client is the stdlib-only `../tvcommon/py/tvnntp.py`. The server side is `news-setup` in
chrispollitt/POSIX (INN2, LAN-only, with `news-import` for old archives); see [SERVICES-DESIGN.md](SERVICES-DESIGN.md).

## Lists

Mailing lists, LISTSERV style. With `[lists] address = listserv@HOST` in `tvmail.conf` **and remote mode** (list mail is read
over IMAP, with the same login as Mail) the Services pane lists **Lists**. The folders are the lists you are in: the IMAP
folders `Lists/NAME`, which the server fills with each list's mail (one Sieve rule on `List-Id`, set up by `lists-setup` in
chrispollitt/POSIX), so you get real read flags and Mail's own list, search, delete and move. **Ctrl-R** and **Ctrl-N**
write *to the list* (its `List-Post`, else `NAME@domain`), not to the author.

**Message ▸ Lists** talks to the list server, which is a mail address: each command is a mail to `listserv@`, and tvmail
waits for the answer mail and shows its first line as a notice. **Available lists...** sends `LIST` and shows what is
offered (yours starred); Enter subscribes. **Subscribe to a list...** (`SUBSCRIBE name First Last`), **Sign off from this
list** (`SIGNOFF name`; the folder and its mail stay) and **Digest or every message...** (`SET name DIGEST` / `NODIGEST`).
The commands are not kept in Sent; the answers are marked read and left in the inbox.

What the list server answers: a mail to the person who asked, `In-Reply-To` the command's `Message-ID`; the first line
of its text is `OK ...` or `ERROR ...`, and for `LIST` each following line is `name  description`.

```ini
[services]
order = mail, lists
[lists]
address  = listserv@cpbee.cmnet     ; required; the host's IMAP/SMTP are the ones of [imap] / [smtp]
prefix   = Lists                    ; the IMAP folder the lists are under
domain   =                          ; list addresses are NAME@domain (default: the domain of address)
from     =                          ; who the commands come from (default [smtp] from, else you@domain)
realname = Chris P                  ; the First Last put in SUBSCRIBE (default your login name)
wait     = 20                       ; seconds to wait for an answer
```

## Folders

| name | path | notes |
|---|---|---|
| `inbox` | `/var/mail/$USER` (`$MAIL`) | where Postfix + the puller (`pop-pull` / getmail) deliver |
| `drafts` | `$folder/drafts` (default `~/Mail/drafts`) | `mail -f +drafts` opens it too |
| `sent` | `$folder/sent` (honours `set record`) | a copy of everything you send lands here |
| `saved` | `~/mbox` | where `mail(1)` files messages you've read |
| `spam` | `$folder/Junk` (remote: `Junk`) | `F3` moves `***SPAM***`-tagged mail here |
| `trash` | `~/.local/share/tvmail/trash.mbox` | `Ctrl-D` moves here; deleting from trash is permanent |
| `dead.letter` | `$DEAD` (default `~/dead.letter`) | a single message `mail(1)` or tvmail left behind |

Each folder shows an **`L`** or **`R`** — local mbox or remote IMAP storage. In
**remote** mode all but `dead.letter` are IMAP folders (`INBOX` / `Drafts` /
`Sent` / `Archive` / `Trash`, tunable in `tvmail.conf`); `dead.letter` is
always a local file, so it stays `L`. `[folders] sent =` (blank) turns off the
save-a-copy-on-send.

## Keys

| key | action |
|---|---|
| `F1` | help |
| `Tab` / `Shift-Tab` | move between panes |
| `Enter` | (Messages) jump to the body · (Drafts) open the draft to edit |
| `Ctrl-R` | reply to the selected message |
| `Ctrl-N` | new message |
| `F2` | send the compose window you're in |
| `Ctrl-D` | delete (→ trash) |
| `F3` | local: pull mail (`mail-pull`) · remote: file `***SPAM***` mail · `F5` reload |
| `F4` | address book |
| `Ctrl-F` | **Edit ▸ Search messages...** — find messages in the folder by words in From / To / Subject / text |
| `F6` / `Shift-F6` | next / previous window · `Alt-0` window list · `F10` menu · `Alt-X` quit |
| `Ctrl-L` | redraw the whole screen (**Window ▸ Redraw screen**) |
| *(type)* | (Messages) filter the list by From / Subject · `Backspace` trims it · `Esc` clears it |

Editing keys (compose body, signature): `Shift-Del` cut, `Ctrl-Ins` copy,
`Shift-Ins` paste; **Edit** menu has Find / Replace / Find again.

The **Message** menu (`F10` or `Alt-M`) keeps the everyday actions at the top -
Reply, Reply All, Forward, New message, Delete, `Move to...`, Mark read/unread
(one entry that flips) - and tucks the rest away: **Chat with sender** (it
opens an invite link instead, when the message holds one), **Send to ▸** Chat /
Calendar / To-do, **Compose ▸** Edit draft, Send, Insert signature, Insert
dead.letter, Address book, and **Details ▸** Parts..., View source.
**File ▸ Purge...** does the same for a whole folder at once.

### Messages from other users

While tvmail runs, its terminal takes no messages - it clears the terminal's
group-write bit, as `mesg n` does - so `talk` requests and `write` / `wall`
messages from ordinary users don't land on top of the windows. The mode goes
back when tvmail exits, while a command run from it has the terminal, and
while it is stopped. Root's messages (`wall` run by root, shutdown notices)
still get through: `Ctrl-L` clears them off the screen. To keep taking
messages, set `mesg = y` under `[ui]` in `~/.config/tvmail/tvmail.conf`.

## Reading

- **Unread stays unread until you look.** Arrowing down the message list only
  *previews* a message (its body appears below, the `N` flag stays). It's marked
  read when the body pane takes focus — `Enter` or `Tab` — or by **Message ▸
  Mark read/unread**, which flips it; marking it unread puts the `N` back and it stays put.
- **Folder counts.** The folder pane is a table, `Folder | Total | New`: how
  many messages each folder holds, and how many of them are unread (dead.letter is 1, or 0 when there is no file). They refresh on `F5`, after a pull, and as you read.
- **Type to filter.** In the message list just start typing: the list narrows
  to messages whose From or Subject contains the text (any case), and the
  heading shows `filter: foo_  (3 of 120)`. `Backspace` trims it, `Esc` (or
  **View ▸ Clear filter**) drops it. Switching folders clears it.
- **Search messages** (`Ctrl-F`, **Edit ▸ Search messages...**). The type-to-filter only sees the
  list's From and Subject; this looks *inside* the folder. Every word you give must be in
  From, To, Subject or the text (a `"phrase in quotes"` stays together), any case. The list then shows
  only the hits (heading: `search: "foo"  (3 of 120, Esc clears)`); `Esc` brings the rest back.
  Over IMAP the server searches; in a local mailbox tvmail reads it; in Usenet the headers are
  matched at once and the texts of the newest 500 articles are fetched (up to 30 s, then it says
  how far it got). Backend: `tvmail-backend [--service S] search MBOX "words"` prints the list
  numbers of the hits.
- **Sorting.** **View ▸ Sort by date / from / subject / Unread first**; picking
  the same one again, or **View ▸ Reverse order**, flips it (date is mailbox
  order, oldest first; reversed it's newest first). The heading shows the
  order when it isn't the default.
- **Save message as...** (File menu) writes the raw message to a `.eml` file.
- **Window ▸ List...** (`Alt-0`) lists every open window (compose, source,
  parts, help...) so you can jump to one; `F6` only cycles.
- After a reload, delete, move or mark, the highlight stays on the same
  message instead of jumping back to the top.

## Composing

- **New message** starts with your `~/.signature` (after the quoted text on
  replies, or the forwarded original on **Forward**). **Message ▸ Compose ▸ Insert
  signature / Insert dead.letter** add them by hand — the classic `~a` / `~d`
  tilde escapes.
- **Reply All** fills `Cc:` with the original message's To/Cc, minus whoever
  landed in the new `To:`. **Forward** prefixes the subject with `Fwd:`
  (never doubled) and quotes the original message with its headers; `To:` is
  left for you to fill in.
- `To:` / `Cc:` / `Bcc:` all expand `~/.mailrc` aliases and groups on send;
  `Bcc:` is stripped before the message is delivered, same as any MTA.
- Sent mail is loud and proud about where it came from: `X-Mailer: tvmail
  VERSION`, plus `X-Origin-User` / `X-Origin-Host` (who sent it, from which
  machine). They are only added when missing, so a message that is re-sent or
  rewritten keeps its original origin; when `[smtp] from =` forces the sender,
  the replaced `From:` is kept as `X-Original-From`.
- Closing an **unsent** message offers **Save draft / Discard / Cancel**. Save
  appends to the drafts mbox.
- In the **Drafts** folder, `Enter` reopens a draft to finish; sending it
  removes it from Drafts.

## Attachments

**Message ▸ Details ▸ Parts...** lists a message's MIME parts (type, size, filename).
`Enter` on one prompts for a path and saves it there.

## Bulk actions

**File ▸ Purge...** filters the current folder by From / Subject / To /
older-than / seen-unseen, shows a dry-run preview, and asks for confirmation
before moving the matches to trash (or **Expunge** to delete them outright).
**Message ▸ Move to...** does the same for a single message, to any folder.

## Out of office

**File ▸ Out of office...** switches an automatic reply on or off, with a
subject, a message, optional first and last day, and how often the same sender
gets a reply. It runs **on the mail server** as a Sieve `vacation` script (set
over ManageSieve), so it keeps answering with tvmail closed, and each user has
their own. Only people get the reply: no-reply and monitoring addresses
(`noreply`, `postmaster`, `mailer-daemon`, ...), mailing lists, bulk mail and
other auto-generated mail are skipped. The server needs managesieve enabled once —
mail-setup's `configure-sieve.sh`, see [INSTALL.md](INSTALL.md) ("Out of
office"). The dialog's **Addresses** line is the *NAT table*: a master that
hides behind one public mailbox receives mail addressed to that public
address, and the server only answers mail addressed to one of your addresses.
tvmail fills it in from `tvmail.conf`, your `~/.mail` and, on the master, your
line in Postfix's generic map. `tvmail-backend vacation status|on|off|addresses`
does the same from a script.

**File ▸ Empty trash...** permanently deletes everything in the trash folder.
It counts what's there first, asks you to confirm (there's no undo over
IMAP; locally a `.bak` of the trash mbox is kept), and says so if the trash
is already empty.

## Address book

**Message ▸ Compose ▸ Address book** (`F4`) opens a window listing the `alias` and
`group` entries from `/etc/mailrc` and `~/.mailrc` (recursively expanded).
`Enter` drops the addresses into your compose window's `To:` field. You can
also just type an alias name in `To:` — `tvmail-backend send` expands it.

## Signature

**File ▸ Edit signature** opens `~/.signature` in a `TEditor` window.
`Ctrl-S` saves; closing prompts if modified.

## mail(1) interoperability

tvmail reads your existing `~/.mailrc` (and `/etc/mailrc`, `$MAILRC`) for its
own address book / folder defaults:

| `.mailrc` | used for |
|---|---|
| `set folder=DIR` | base directory for the `drafts` folder |
| `set DEAD=PATH` | the `dead.letter` folder |
| `alias NAME addr…` / `group NAME …` | the address book, and recipient expansion on send |

`~/.signature` and `~/dead.letter` follow the usual conventions. This holds in
**both** modes — the address book, signature and dead.letter are always local.

**Sharing the store with `mail(1)`.** GNU Mailutils' `mail` does *not* keep its
IMAP/SMTP setup in `~/.mailrc` — that file is only ever `set`/`alias`/`group`
lines. It reads its own `~/.mail` (host/port) and `~/.mu-tickets`
(credentials), and tvmail reads the same two files as a fallback behind
`tvmail.conf`'s `[imap]`/`[smtp]` sections, so one setup serves both clients:

```
# ~/.mail  (point at localhost on the master itself, or the master's name on a client)
mailbox {
    mailbox-pattern "imap://chris@cpbee:143/INBOX";
    # base URL for mail(1)'s "+name" folder shorthand - without this, +Trash /
    # +Junk / etc. resolve as *local* paths instead of IMAP folders and fail.
    folder "imap://chris@cpbee:143/";
};
mailer {
    url "smtp://cpbee:25";
};
```

```
# ~/.mu-tickets  (chmod 600; user/pass are URL-encoded; scheme "*" matches any)
*://chris:s3cr3t@cpbee
```

`mail -f +Trash` (or `folder +Junk` inside a session) and tvmail then read/write
identical IMAP folders on every box. (Postfix still delivers to `/var/mail/$USER`,
which *is* Dovecot's INBOX — so incoming mail lands in the one place everyone reads.)

## `tvmail-backend` (usable on its own)

```
tvmail-backend list  [MBOX]              idx <TAB> flags <TAB> date <TAB> from <TAB> subject
tvmail-backend counts [MBOX...]          name <TAB> total <TAB> unseen (default: every folder)
tvmail-backend search MBOX "words"        the list numbers of the messages with every word in From / To / Subject / text (Usenet: a last `# ...` line says how far it got if time ran out)
tvmail-backend services                  name <TAB> kind <TAB> label (the Services pane)
tvmail-backend folders                   label <TAB> MBOX <TAB> total <TAB> unseen (the Folders pane)
tvmail-backend --service NAME VERB ...   the service a verb is about (default mail; `news` = Usenet: list, show, raw, mark,
                                         counts, folders, compose-template, send, with the group as MBOX; `lists` = the
                                         mail verbs on the IMAP folders Lists/NAME, which are the MBOX)
tvmail-backend lists-available           ask listserv@ which lists there are (an OK/ERROR line, then "name  description" lines)
tvmail-backend lists-subscribe NAME [--realname "First Last"]   SUBSCRIBE; on OK the folder Lists/NAME is made at once
tvmail-backend lists-signoff NAME        SIGNOFF
tvmail-backend lists-digest NAME on|off  SET NAME DIGEST / NODIGEST        (all: --wait SECONDS for the answer)
tvmail-backend news-groups [PATTERN]     every group on the news server: name first last status subscribed(*) description
tvmail-backend news-subscribe|news-unsubscribe|news-catchup GROUP
tvmail-backend show  IDX [MBOX]          decoded headers + text/plain body
tvmail-backend raw   IDX [MBOX]          the raw RFC822 message
tvmail-backend parts IDX [MBOX]          list MIME parts
tvmail-backend save  IDX PARTNO DEST [MBOX]
tvmail-backend delete IDX [IDX...] [--mbox MBOX] [--trash DEST]
tvmail-backend purge [MBOX] [--from S] [--subject S] [--to S] [--older-than DAYS]
                     [--seen|--unseen] [--to-folder DEST | --expunge] [-n]
tvmail-backend empty-trash [-n]          permanently delete everything in trash
tvmail-backend mark  IDX read|unread [MBOX]
tvmail-backend compose-template [--to A] [--subject S] [--in-reply-to IDX] [MBOX]
tvmail-backend send  [--from A] [--to A ...] [--subject S]   < message-or-body
tvmail-backend save-draft   < rfc822-message
tvmail-backend aliases                   NAME <TAB> expanded, addresses
tvmail-backend pull                      local: mail-pull + spam sweep; remote: spam sweep
tvmail-backend ping                      -> pong
tvmail-backend mode                      -> local | remote
tvmail-backend serve                     persistent framed request loop
```

`MBOX` is a path or one of the shorthands `spool` `mbox` `trash` `drafts`
`sent` `spam` `dead` (in remote mode all but `dead` are IMAP folders).

`purge` bulk-**moves** everything matching **all** the filters you give (at
least one required) to `--to-folder DEST` (default `trash`), or deletes it with
`--expunge`; `-n` dry-runs. Handy from `cron` on the master:

```bash
tvmail-backend purge --from "Cron Daemon" --older-than 14
tvmail-backend purge --subject "***SPAM***" --to-folder spam    # what F3 does
```

`empty-trash` is `purge trash --all --expunge` (`--all` is accepted only for
`trash`); `-n` just counts.

Works in both modes; see `man tvmail-backend` (**MODES**) for `tvmail.conf`.

## Help

`F1` or **Help ▸ Contents** opens a scrollable reference inside the app.

## Licence

MIT — see [LICENSE](LICENSE). **No warranty**; see [WARRANTY](WARRANTY). It
sends mail and deletes messages: try it on a mailbox you can afford to lose and
keep mbox backups.

## Credits

Created by Chris Pollitt (see [AUTHORS](AUTHORS)), with pair-programming help
from Claude. Turbo Vision by [magiblot](https://github.com/magiblot/tvision);
Find/Replace dialog helpers adapted from its `tvedit` example.

## Man pages

`man tvmail` and `man tvmail-backend`, installed to `$prefix/share/man/man1`.
Old school. As nature intended.

## Tarballs

```bash
./dist.sh            # -> dist/tvmail-1.2.0.tar.gz              (source)
                     #    dist/tvmail-1.2.0-<system>-<arch>.tar.gz  (binary)
```

The **source** tarball builds anywhere tvision does — Linux, macOS, Cygwin
(`build.sh` skips the Cygwin patch elsewhere; the C++ is otherwise portable and
the Python backend is pure stdlib). The **binary** tarball is per-platform: a
Cygwin build is a Windows-PE-under-Cygwin program, a Linux build is an ELF, a
macOS build is a Mach-O — pick the one that matches your box, or build from
source. `cd build && cpack` also produces the binary tarball directly.
