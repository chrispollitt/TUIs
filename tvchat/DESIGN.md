# tvchat design

How tvchat is built, for whoever changes it next. What it does for a user is
in [README.md](README.md); the backend's verbs and options are in
`man tvchat-backend`; what is still to do is in [TO-DO.txt](TO-DO.txt). Where
the code and this file disagree, the code wins - and this file should be
fixed.

## Shape

```text
 tvchat (C++, Turbo Vision)
   '-- chatBackend() -- pipe ---> tvchat-backend serve    (stdlib Python)
         ^ ChatClient                |-- IrcAdapter ---- TLS socket --> an IRC server
                                     |-- TalkAdapter --- UDP/TCP -----> talkd on the LAN master
                                     '-- DeltaChatAdapter - pipes --> deltachat-rpc-server (JSON-RPC)
```

- **Thin C++ face, Python helper.** All protocol work (sockets, TLS, SASL,
  parsing, ntalk) lives in `backend/tvchat-backend`; the C++ draws windows.
  Python >= 3.6, stdlib only (no walrus, no `match`, no f-strings so far).
- **Nothing terminal-specific in the protocol** (no escape codes, widths or
  colours in replies or events), so another front end - a web gateway, say -
  can reuse it unchanged.
- **Credentials never live in the repo or in `tvchat.conf`.**
- The code both apps share (`CoProcess`, the views, `TTvApp`, the menu and
  key-line builders, the test harness) is in [`../tvcommon`](../tvcommon/README.md).

## The backend

- **`tvchat-backend`** runs only when a config exists (`$TVCHAT_CONF` or
  `~/.config/tvchat/tvchat.conf`, falling back to the old
  `~/.config/tvmail/tvchat.conf`). One `selectors` loop (`Loop`) multiplexes
  stdin, every socket and pipe, a timer heap on an injectable clock, and
  `run_in_thread()` - used only for `getaddrinfo`, the one call with no
  non-blocking form. Requests reply at once; connecting reports progress as
  `state` events. A broken config never kills the process before its banner:
  each verb that needs it answers status 1 with the reason.
- **A handler bug is not fatal:** an exception in a protocol line's handler or
  in any loop callback is logged with its traceback and the loop carries on.
- **Event queue:** normalized events with a monotonically increasing `seq`,
  **starting at the wall clock in milliseconds** so numbers keep climbing
  across a backend restart. `events --after SEQ` acknowledges and drops
  everything up to SEQ. Capped at 10,000 (oldest dropped).
- **Shared chat model:** account; conversation (`id` = `ACCOUNT/target`, the
  target lower-cased per the server's casemapping; kind `server`, `channel`,
  `direct`, `group`); contact (display kept apart from address); message (id,
  conversation, sender, timestamp, text, flags). Each IRC account has a
  **`server` conversation, target `*`** (MOTD, notices, SASL results).
  Conversations outlive a disconnect, so they stay listed.
- **Wire framing** is the mail backend's: one shell-quoted request line in,
  `<status> <nbytes>\n` + body out; status 0 = success, 1 = a message for the
  user, 2 = internal error. Reply bodies are TAB-separated lines; inside a
  field **TAB, newline, CR and backslash are escaped as `\t` `\n` `\r` `\\`**
  (backslash too, so a typed `\n` is not a newline). The verbs are in
  `man tvchat-backend`.
- **Message line:** `msgid`, `conv`, `utc-iso8601`, `sender-address`,
  `sender-display`, `flags`, `text`. Flags: `s` self, `n` notice/system, `a`
  action (`/me`), `e` encrypted, `r` read. IRC msgids are the server's
  `msgid` tag, else `ACCOUNT:N`.
- **Event line:** `seq`, `type`, then: `state ACCOUNT STATE DETAIL`
  (`connecting`, `connected`, `disconnected`, `error`) - `msg` + message line -
  `conv-new` / `conv-gone` + conversation line - `members CONV` -
  `topic CONV TEXT` - `unread CONV COUNT` - `history CONV latest|before` -
  for talk, `typing CONV TEXT` and `talk CONV STATE DETAIL`.
- **Debug sub-command** (not allowed in `serve`):
  `tvchat-backend irc-tail [--raw] ACCOUNT` prints live events in a terminal
  (`--raw`: every IRC line too, `<<` in and `>>` out); typed lines go to the
  newest channel, `/join #x` and `/quit` work.
- **Diagnostics:** `--debug [FILE]` logs every `serve` request with its status,
  size and time (an `events` poll only when it brought something), account
  state changes, every IRC line in (`ACCOUNT << ...`) and out (`ACCOUNT >>
  ...`, SASL `AUTHENTICATE` payloads as `<redacted>`), the TLS version and
  cipher, and why a connection ended - phase, error, seconds up, seconds since
  the server last sent anything, bytes in / out / unsent. `--trace [FILE]`
  writes cProfile data on exit. From the C++ side `tvchat --debug FILE`
  passes both on: the backend's goes beside it (`debug.tvchat.log` ->
  `debug.tvchat.backend.log`). `$TVCHAT_BACKEND_LOG` names a file for the
  backend's stderr.

## The C++ side

- **`ChatClient`** (`src/chat.cpp`) starts the backend in the app constructor,
  then `sync()`s: drain `events` first, then `accounts` and `convs` (so no
  event can fall between snapshot and queue). It polls `events --after` every
  **250 ms while any account is connecting or connected, 2 s otherwise**, keeps
  accounts, conversations and unread counts, and notices a restart by
  `generation()` changing - then re-syncs. Each event is broadcast to the
  desktop as `cmChatEvent` (`infoPtr` = `const ChatEvent *`), a restart as
  `cmChatReset`; the window listens for those and nothing in it knows the
  protocol.
- **Idle work** is posted as commands from `idle()`, one per idle round
  (`putEvent` holds one event). **Nothing is posted while a menu or dialog is
  up** (`TopView() != this`): any command ends a tvision menu, so the 250 ms
  poll shut menus at once (BUGS tvmail #44), and a dialog swallows commands it
  does not know. Events wait in the backend's queue meanwhile.
- **`CoProcess`** (tvcommon) forks `<program> serve`, waits for a `0 5\nready`
  banner, sends one request line per call, polls 8 s for the first byte (a
  backend that is merely slow is let go of, not waited for or asked again: the
  call returns false and the next one starts a fresh child; tvmail #33),
  restarts a dead child up to three times in a row, and bumps `generation()`.
  Every pipe step retries on `EINTR` (tvmail #43: a `SIGWINCH` was taken for a
  dead backend).
- **The window** (`src/chatwin.cpp`, `TChatMainWindow`): Servers | Conversations
  / the chat pane, laid out like tvmail's three panes (22 columns on the left,
  the list 2/5 of the height). Servers is the `Name | Proto | Conn` table
  (`drawTableList` in tvcommon's `views.h`). The window is made the first time
  it is opened and never closed.
  - *Moving:* a list's highlight moving shows what it points at; Enter on a
    server connects it if needed and goes to its conversations, Enter on a
    conversation goes to the input. **Tab** cycles servers -> conversations ->
    input (the log is not a stop). The focused pane's heading is reverse-video.
  - *Showing a conversation:* `history CONV` (the last 50), the topic as a dim
    line, then `msg` events. History and the event queue overlap, so lines are
    kept once per msgid. `cmChatReset` re-reads the lists and the history.
  - *Read and unread:* showing a conversation does not read it; `mark-read`
    goes when the chat pane takes the focus (with the window in front), and for
    a message arriving while you are there. (tvision sets a group's `current`
    only after telling the view it has the focus, so the pane's own
    `cmPaneFocused` says which pane it is.)
  - *The chat pane:* a `TChatLog` (a `TMailText`: UTF-8 columns, wrap, Shift-
    select, copy, Find) over a `TFieldLine` (2,000 bytes). Enter sends
    `send CONV TEXT`; a refused send (not connected, an unknown `/word`)
    becomes a dim note and the text stays. PgUp or Up at the top asks `history
    CONV --before OLDEST` (50 at a time) and keeps your place.
  - *Log lines:* `HH:MM <nick> text`, `HH:MM * nick action`, `HH:MM -nick-
    notice` (dim), `HH:MM -- note` for tvchat's own; `[e]` after the time for an
    encrypted message. Colours, all scored by `e2e_regress` for contrast: others
    black on cyan, own lines blue on cyan, system lines dark grey on cyan.
  - *Drafts:* unsent input stays with its conversation; Alt-X asks before it is
    thrown away. Drafts live in memory only.
  - *Greyed by hand:* tvision only tracks commands 0-255 and every command-set
    change resets every menu item's `disabled` flag, so `TVChatMenuBar` sets the
    chat items' flags before and after each event it sees, and `chatCommand()`
    checks again (Enter can still pick a greyed item). With no `tvchat.conf` (or
    or a backend that stopped answering) the chat items are
    greyed with a note saying why.
  - *Menus and key line* come from tvcommon's builders (`tvapp.cpp`), shared
    with tvmail: File (Reload F5, Exit), Chat (Alt-C), Edit, View, Window, Help.
    The Chat menu lists Connect / Disconnect (radio lists of the accounts that
    can be), Join, Leave, Answer, and one item per account with its state.
  - *Talk view:* a classic talk conversation replaces log + input with
    `TTalkView` (you on top, a rule "name - connected", them below; every key
    goes out through `keys`). Hiding the input line made tvision move the focus
    to the server pane; `applyView` puts it back.
- **No native Windows build** (mingw) of either app: both need `fork()`, a POSIX
  shell and ncurses, so on Windows they run under Cygwin. (The `_WIN32` branches,
  `build.sh --mingw` and the `mingw_compile` test were removed Oct 27.)

## IRC adapter

Hand-written, stdlib `socket` + `ssl`, on the shared loop (`IrcAdapter`).

- **Transport:** non-blocking connect and TLS handshake; TLS on 6697 by
  default with verification on; `verify = false` or `cafile =` for a LAN
  server; `tls = false` (port then defaults to 6667). A 60 s timeout covers
  connect + TLS + registration.
- **Registration:** `CAP LS 302` (multi-line LS handled), `NICK`, `USER`;
  `CAP REQ` for whichever of `sasl server-time message-tags echo-message batch
  chathistory draft/chathistory away-notify account-tag multi-prefix
  labeled-response` the server offers; SASL PLAIN only with `sasl =` set and a
  password found; `CAP END`. Nick in use -> `nick_`. ISUPPORT `CASEMAPPING`,
  `CHANTYPES`, `PREFIX` and `CHATHISTORY` are read. A failed SASL is reported in
  the server window and registration continues.
- **Traffic:** PING answered; JOIN / PART / KICK / QUIT / NICK / MODE / TOPIC /
  332 / 353 / 366 keep members and topic; PRIVMSG / NOTICE with `server-time`,
  `msgid`, `/me`, CTCP VERSION answered, other CTCP ignored, STATUSMSG targets,
  mIRC colours stripped; numerics and MOTD go to the server conversation. A
  server `ERROR` that arrives with the hang-up is still read, so its reason
  reaches the `state` event.
- **Sending:** split at 400 bytes on a UTF-8 boundary, one line per newline.
- **Passwords:** `$TVCHAT_PASS_<ACCOUNT>`, then `~/.mu-tickets`, then (last
  fallback) `~/.netrc`; in both files only an entry for the SASL login counts (tvmail
  #46: the mail lookup's any-user fallback once sent the mail password). A
  failed login says where its password came from (`find_password_where()`,
  which chat-setup's `configure-tvchat.sh` also calls). No password with
  `sasl =` set -> `connect` answers status 1 saying where to put it.
- **Keepalive:** `_keepalive()` (a timer while up) sends `PING :tvchat` after
  `PING_IDLE` = 90 s of silence; nothing within `PING_GRACE` = 30 s more ->
  `_lost("no reply from the server for N s")`.
- **Reconnect:** `_lost()` of a connection that was up -> `_retry()`: 2, 4,
  8 ... 300 s (`attempt` resets once a connection stayed up `RETRY_STABLE` =
  60 s), a note in the server window and `state ACCOUNT connecting "WHY -
  reconnecting in N s"`, so the UI keeps its 250 ms poll. A *first* connect
  that fails is not retried. `disconnect` cancels the wait; `on_welcome`
  rejoins the open channels. A password gone missing stops the retries.
  Timers of a dead connection are no-ops (`_later()` checks `gen`).
- **Flood control:** once up, `send_raw()` queues behind a token bucket - a
  burst of `BURST` = 5, then one per `RATE` = 0.5 s; PONG, our PING and QUIT
  skip it; registration is never paced. Lines still queued when a connection is
  lost are dropped with a note ("N lines not sent"). The tunables are class
  attributes so tests shrink them.
- **Typed commands** (`send`) - see "Typed commands, one vocabulary" below. IRC's own:
  `/join #CHAN [KEY]`, `/leave [#CHAN] [REASON]` (alias `/part`), `/msg`, `/query`,
  `/nick`, `/topic`, `/invite NICK [#CHAN]`, `/whois`, `/away`, `/names`, `/ping [NICK]` (a
  CTCP PING, or the server's PONG, timed: the answer is a note in the log), `/quote`.
- **Server history** (IRCv3 `chathistory` + `batch`): our own JOIN ->
  `CHATHISTORY LATEST #chan * 50`; `history --before` past the start of the
  in-memory ring (2,000 lines per conversation) -> `CHATHISTORY BEFORE`,
  answered with status 1 "asking the server for older messages..."; `on_BATCH`
  merges the batch in time order, once per msgid, never unread, then pushes the
  `history` event. An empty batch or `FAIL CHATHISTORY` sets `history_done`.
  Without the caps (Libera) the ring is all there is. Ergo has chathistory.
- IRC history is not persisted: the log is the backend's ring, gone with it.

## talk(1) adapter

`TalkAdapter`: ntalk through **one talkd on the LAN master** (chrispollitt/POSIX
`chat-setup/talkd/`, `configure-talkd.sh`), not the stock one - the stock talkd
announces to a tty in utmp, which tvchat is not. Our talkd speaks standard
ntalk on UDP 518 (so a plain `talk you@cpbee` from a shell rings tvchat), lets
tvchat register its user so an announcement arrives as an event, and relays the
session over TCP 518 so only the master takes inbound connections. No auth, like
talk itself: LAN only (`--allow`: loopback + the LAN's subnet).

- **The wire** (checked against FreeBSD's `protocols/talkd.h` and `talkd/
  process.c`): UDP 518; `CTL_MSG` 84 bytes = vers(1) type(1) answer(1) pad(1)
  id_num(4) addr(16) ctl_addr(16) pid(4) l_name(12) r_name(12) r_tty(16);
  `CTL_RESPONSE` 24 bytes. **Everything multi-byte is big-endian, including the
  sockaddr's `sa_family`**; a sockaddr is the 4.3BSD 16 bytes: family(2)
  port(2) IPv4(4) zero(8). Types LEAVE_INVITE 0, LOOK_UP 1, DELETE 2, ANNOUNCE
  3; answers SUCCESS 0 ... BADCTLADDR 8; TALK_VERSION 1; invitations live 60 s,
  callers re-announce every 30 s. On the TCP connection each side first writes
  its 3 edit characters (erase, kill, word-erase), then text.
- **tvchat <-> talkd** is a small line protocol over TCP (documented in
  `talkd.py`'s docstring): HELLO / CALL / RING / ACCEPT / DECLINE / HANGUP /
  CONNECT, and a second connection `ATTACH TOKEN` carrying the raw bytes.
- **In the backend:** one control connection to talkd per talk account; one
  conversation per person (kind `direct`; talkd's own host dropped from the
  name). `join` calls, `answer CONV` answers, `part` hangs up or declines.
  `send` = whole lines (IRC mode); `keys CONV TEXT` = keystrokes (classic; TEXT
  escaped like reply fields, since a request is one line). The other side's
  erase / kill / word-erase are applied as bytes arrive: finished lines are
  `msg` (unread), the unfinished one is the `typing` event; call state is the
  `talk` event (calling, ringing, incoming, connected, ended). `accounts` has a
  5th field (talk_view) and `convs` / `conv-new` a 5th (call state), for talk
  only.
- **Two views** per talk conversation: *classic* (talk's split screen, every
  keystroke sent as typed - the default; `talk_view = classic | irc` per
  account, View > Talk view (Ctrl-T) per conversation) and *IRC mode* (the log,
  whole lines on Enter, "NAME is typing..." while the other side has an
  unfinished line). IRC conversations are always the log.

## Typed commands, one vocabulary

A line that starts with `/` is a command, the same words in every protocol so IRC, talk and
Delta Chat feel alike; `//text` sends a line that starts with a single `/`. The table is
`COMMAND_TABLE` in the backend: `name -> (aliases, {protocol or "*": (usage, what it does)})`.
`/help` is made from it (this protocol's commands; `/help CMD` explains one and lists the
aliases), and a word that is unknown, or means nothing for this protocol, is refused with a
pointer to `/help`. `CommandMixin.send` is the one loop: it splits the text into lines, turns
each into a *plan* - a function and its arguments, from the adapter's `c_<name>(conv, rest)` -
and runs the plans only once every line is known to be good, so a bad line refuses the whole
text (status 1, nothing sent) and it can be fixed and sent again. A line that is not a command
goes to the adapter's `speak(conv, text)`. The shared ones:

| command | IRC | talk | Delta Chat |
| --- | --- | --- | --- |
| `/help` `/status` `/me` `/shrug` `/clear` `/quit` | yes | yes | yes |
| `/join` `/query` | channel / nick | call | address or link / chat |
| `/msg` | yes | - (needs a call) | yes |
| `/leave` (`/part`, `/close`) | part | hang up | delete the chat (group: leave first) |
| `/nick` | nick | - | display name |
| `/invite` `/names` `/whois` | yes | - | yes |
| `/topic` `/away` `/ping` `/quote` | yes | - | - |
| `/name` (rename a group) | - | - | yes |

`/status` is a few notes from the adapter's `status_lines()`; `/clear` empties the backend's
in-memory log and has the UI re-read it (`history CONV latest`; Delta Chat's history stays in the
core, so PgUp brings it back). The UI only takes `/leave` for a Delta Chat chat, to ask first.

## Floyd adapter

`protocol = floyd` is an account with no network: `FloydAdapter` answers the same verbs as the
others (`connect` is at once `connected`; one `direct` conversation `ACCOUNT/floyd`, plus the
usual `*` server window), and `FloydMind` is the personality, pure apart from its random
generator (`seed =` makes it repeatable) and a clock. `reply()` / `command()` / `idle()` return
a plan, `[(delay, text, flags)]`, which the adapter plays on the loop's timers (guarded by
`gen`, so a disconnect silences what is pending). Flags are the message flags: `''` Floyd
speaks, `a` he acts (`/me`), `n` the narrator - room and item text, as in interactive fiction.
The little world (three rooms, a few items, what you carry, what Floyd holds) lives in
`FloydMind`. A parser-style line that names nothing known ("take care") returns `None` from
`command()` and is chat; the `/look` `/take` `/drop` `/inventory` commands pass `explicit=True` and
always get an answer. Talking by himself is one timer re-armed on every line; after three
unanswered tries he shuts down until spoken to.

The bot in him is `FloydMind.botcmd()` (`!seen !tell !quote !addquote !karma !8ball !fortune !joke !learn
!forget !help`, `nick++`, facts) over `FloydMemory`, one JSON file per account (written atomically,
each list capped, a damaged file starts empty). `!fortune` runs `fortune -s` if it is on `PATH`
(2 s timeout), else uses his own. **Attaching:** `Chat.add_message` offers every message to each
`FloydAdapter`, whose `hear()` returns unless the conversation is attached (`/floyd on`, kept in the
memory file, or a config `attach=` pattern matched against the conversation id) and Floyd's
account is up. It notes the line (`observe`) and answers only `!commands`, karma and
`floyd: ...`, through one `FloydMind` per attached conversation, by calling the other account's
adapter `send()` - so he speaks as the user, behind `tag` (default `[Floyd] `). Safeguards, since
this is outward-facing: opt-in per conversation; lines starting with the tag, `n` notices, lines
older than 60 s and message ids already seen are ignored (no loops, no replays); at most 5 lines and
one answer per 2 s per conversation; a reply that starts with `/` is sent literally (`//`) or behind
the tag, so a stored quote cannot run an IRC command. Tests: `TestFloyd`, `TestFloydBot`,
`TestFloydAttached`.

**Levels and tools.** `tvcommon/py/tvfloyd.py` (shared with tvmail; found beside the backend, in
`../../tvcommon/py`, or `../share/tvchat`; a stub with levels but no tools if absent) defines
`LEVELS = off, minimal, helpful, chatty, clippy`. `FloydAdapter.hear()` first decides what a line
is - `to_him` (addressed, or any private message on the server), `bang` (starts with `!`), `direct`
(either, and not a `/me`) - then gates on the conversation's level (`level_of()`: the per-conversation
override in `FloydMemory.data["levels"]`, else `level =`): `!level` is heard at every level; *off*
returns before anything is noted; *minimal* notes `seen` silently (no `observe()`, which would eat the
`!tell`s), runs `!commands` and `_tool()` for `!calc`-type verbs, and answers other addressed text with
`mind.command()` (errands) or one terse line; *helpful* adds `observe()`, karma and the plain-words
`tvf.natural()`; *chatty* sends addressed text to `mind.reply()`; *clippy* adds `_clippy()` - a tip
from `tvf.clippy_chat()`, only when nothing else was said, at most one per `clippy_gap` per
conversation, muted an hour by `shoo`. `_arm()` (talking by himself) needs *chatty*. To-dos and notes are
`tvf.Notes`, one file per person (`notes-<account or nick>.json` beside the memory file). `_catchup()` reads
`conv.history` back to the asker's last line (in the daemon `s` means Floyd, so only the nick counts).

**The central Floyd.** Floyd lives on the LAN master as a process, not in each tvchat session:
`tvchat-backend floyd-daemon` (`cmd_floyd_daemon`, run by `configure/tvchat-floyd.service`) loads a
tvchat.conf of its own - an `irc` account that is his nick and a `floyd` account with `attach =
ACCOUNT/*` and `tag =` - sets `Chat.daemon`, connects every irc and floyd account and runs the loop
until SIGTERM. Nothing new speaks IRC: he is the ordinary `IrcAdapter` plus the attached
`FloydAdapter`. `FloydAdapter.connect()` raises unless `Chat.daemon` or `local = yes`, so a tvchat
session no longer runs him. In daemon mode `hear()` also skips lines flagged `s` (his own echo,
since there is no tag to tell them by) and takes every `direct` conversation as addressed to him.

*Admins.* `Contact.account` is the IRCv3 `account` tag (what services say the sender is logged in
as; None if absent), set only by `IrcAdapter.on_PRIVMSG`. `FloydAdapter.is_admin()` compares it,
lower-cased, with `admins =`; no other protocol sets it, so on talk and Delta Chat nobody is an
admin. *The Claude consult.* An order (`CLAUDE_RX`: `!claude Q` anywhere, `claude Q` when
addressed) from an admin runs `claude -p --output-format text --tools T --allowedTools T
--permission-mode dontAsk` on a thread (`Loop.run_in_thread`; the prompt on stdin, so it can never
be taken for an option; `cwd` = `claude_dir`; `claude_timeout`), one at a time. The answer is
stripped of control characters (no CTCP, no escape sequences), cut to `CLAUDE_CHARS` and
`claude_lines`, and sent back through `_out` like any of his lines. A valid order is exempt from the
2-second gap (a bystander's `!8ball` must not swallow it); refusals and failures are logged at INFO.
The CLI is isolated from everything but those three tools: `--tools` limits only the built-in
tools, and a Claude login also brings its account's connectors (Google Drive, Claude Docs, GitHub ...),
so the command line carries `--strict-mcp-config --mcp-config '{"mcpServers":{}}'` and
`--disable-slash-commands`, and the environment `ENABLE_CLAUDEAI_MCP_SERVERS=false` (Oct 27: Floyd's
Claude offered to use Google Drive). Tests: `TestFloydDaemon` (with `_run_claude` replaced, and with fake `claude` scripts) and
`TestFloydDaemonProcess` (the real process against a fake IRC server that sends account tags).

## Floyd as a bot on a public network

`bot = yes` on an `irc` account (Floyd on Libera.Chat, whose bot policy asks for permission, a label and
an accountable administrator). `invite_policy()` is `any` (the LAN's daemon: join every invitation),
`no` (a session) or `ops` (a bot: the default for `bot = yes`; or `join_invites = ops`). Under `ops`
`on_INVITE` reads the IRCv3 account tag; with none (a server that does not tag INVITE) it sends `WHOIS`
and decides on the `330` (logged in as) / `318` (end) that comes back - `vetting` holds the nick and
channel meanwhile. `vet_invite` joins when the account is in `invite_accounts()` (`invite_from =`, else
the admins of every `floyd` account) and otherwise sends the inviter a NOTICE saying why not; nothing
is joined to look. A channel joined by invitation is greeted once (`join_notice()`, 2 s after the JOIN: a
bot, run by `contact =`, `!leave`, `!level off`); the CTCP VERSION answer and the default realname say the
same. `on_KICK` of us and `part()` call `forget_channel()`: the conversation and the autojoin entry go, so
a reconnect does not take him back.

In `FloydAdapter`: `!about`, `!status` (`_status`: five lines from `level_of`, `_claude_state`, `mind.fortune_prog()`, the memory counts and `Chat.started`) and `!leave` are heard at every level (like `!level`). `!leave` (channels only)
is for his admins and for the channel's operators - by the role the server gave them in NAMES
(`_is_chan_op`), not by anything said; it parts after 3 s. `llm = no` on the account makes `_order` refuse
`!claude` before looking at who asks, and `level =` on the account sits between a conversation's `!level`
and his own `level =` in `level_of()`. Tests: `TestBotOnAPublicNetwork` (against a fake server),
`TestFloydPublic`.

**His sent mail.** `send_reply_mail` ends with `save_sent_copy()`: `IMAP APPEND` of the same message (so the
Message-ID matches) flagged `\Seen` into `sent_folder =`, else the folder the server's LIST marks `\Sent`
(`sent_folder_of`), else a usual name, else a new `Sent` (`INBOX.Sent` when the server's folders live under
INBOX.). A failure is logged at INFO and does not undo the send. Test: `TestMailReplies`.

**Live Helper Chat.** `LhcAdapter` is built like the mail adapter: one thread polls (`lhc_fetch`) and the main
loop does the rest. Each poll lists the pending and active chats in the wanted departments
(`chats?status=0|1`), keeps those unassigned, assigned to `operator_id`, or already answered (`mine`), and
reads each one's new messages (`fetchchatmessages?last_message_id=`). Visitor lines (`user_id` 0) become
messages from `Contact("lhc:<id>", nick, None)`: no account, so never an admin. At first sight of a chat
(a restart) lines before the last operator line are old. What Floyd says goes out one at a time,
in order, through `addmsgadmin`. The JSON is read tolerantly (`lhc_items`), since the shapes were taken
from the published Swagger and checked against the real site only in the live test.

**His inbox.** With `archive` (on in the daemon) `fetch_new_mail` copies each mail it took to the saved
folder (`saved_folder =`, else \Archive, `saved`, `INBOX.saved`, `Saved`, `Archive`, else a new `saved`:
`folder_of`, shared with the Sent lookup) and deletes the original, in the same connection that marked it
\Seen. Delta Chat invitations stay: their adapter finds them in the INBOX by UID. A failed move is logged
and leaves the mail where it was. Test: `TestMailReplies`.

**His registration mail.** `MailAdapter.nickserv_mail()` runs first on every mail when `verify_nick =` is
set: `nickserv_verification()` finds the "/msg NickServ VERIFY REGISTER account code" Atheme prints; the
sender's domain must be `verify_from` (or below it), `mail_dkim_verified` must hold (`verify_dkim = no` skips
it), the account must be the nick or `sasl =` of the named IRC account, and that account must be up; then
`PRIVMSG NickServ :VERIFY REGISTER account code` goes out (`secret`, so it is not in the raw log), once per
code, and the mail is not a conversation. Anything else in the mail is ignored. When that IRC account is not up (a Libera
account may not log in until it is confirmed) the VERIFY goes out on a short connection of its
own (`irc_nickserv_once`: a made-up nick, no login, a thread). Test:
`TestNickServVerification`.

**Talk and fortune in the daemon.** `floyd-daemon` connects `talk` accounts like the others; `TalkAdapter.auto_answer`
(default: `Chat.daemon`) makes `_incoming` call `answer()` at once and `_attach` say a greeting 0.5 s later, so a
`talk floyd@cpbee` needs nobody at a keyboard (the talk conversation is `direct`, so he takes every line as addressed
to him, as in a private message). `FloydMind.fortune_prog` looks in `/usr/games:/usr/local/games` after the PATH.
Tests: `TestTalk` (auto-answer and the session that does not), `TestFloydPublic` (the fortune lookup).

**Our own role.** `IrcAdapter.my_role()` reads our entry in `conv.members` (filled by NAMES, refreshed by
`on_MODE`, which asks for NAMES again); `role_check()` (at the end of NAMES, on JOIN, PART and KICK) pushes
`role CONV ROLE` when it changes and `Conversation.role` keeps it; `roles` lists it for a UI that was
restarted. The UI (`ChatConv.role`) marks the conversation list and the heading with `roleMark()`: `@`
owner/admin/op, `%` halfop, `+` voice.

## Delta Chat adapter

`DeltaChatAdapter`: not a reimplementation - the official core,
`deltachat-rpc-server` (chatmail/core), runs as a child of the backend, one per
account, and speaks JSON-RPC 2.0 (one object per line) on its stdin / stdout.
It does the Autocrypt / OpenPGP, IMAP IDLE, SMTP and its own database; the
adapter maps its chats onto the shared model. Written against 2.65.0 (the API
names were checked against `--openrpc` and the `deltachat-rpc-client` source).

- **Process:** `rpc_server =` (default `deltachat-rpc-server` on `PATH`) is
  started with `DC_ACCOUNTS_PATH` = `$XDG_DATA_HOME/tvchat/deltachat/ACCOUNT/`
  (mode 0700, default `~/.local/share`); its stderr goes to `ACCOUNT.log` beside
  it, whose last line explains a core that would not start. A missing core is a
  `UserError` with the install hint (the account goes to `error`; the others
  work). On Cygwin a `.exe` core gets its directory as a Windows path.
- **Two ways of asking.** Slow calls are asynchronous on the shared loop (the
  child's stdout is a `Loop.watch` reader, writes are buffered and non-blocking):
  the first `get_system_info` (30 s), `add_or_update_transport` (180 s), and
  `get_next_event`, of which **exactly one is outstanding at all times** - the
  next goes out after the previous event is handled. Whatever the user triggers
  (`send`, `join`, `history`, `mark-read`) and the work an event needs is a
  local database call, so `call()` writes the request and waits for its
  answer, holding any other lines for the loop (10 s limit). That is why `send`
  can answer with the message's real id.
- **Connecting:** `get_all_account_ids` (none: `add_account`) -> `is_configured`.
  Not configured: the password (`find_password`, the IRC places, login = the
  address, host = `imap_server` or the address's domain) -> `add_or_update_transport`
  with `addr` and `password` (the rest autoconfigured; `imap_server`, `imap_port`,
  `smtp_server`, `smtp_port`, `imap_user`, `smtp_user`, `verify = false` are
  passed on) - `ConfigureProgress` shows as the `connecting` detail. Then
  `name` -> `displayname`, `start_io`, the chat list. The state follows
  `get_connectivity`: `connected` at 3000 (working) or more, else `connecting`
  "waiting for the mail server" - so a laptop with no network still shows its chats.
- **Mapping:** chat id -> conversation `ACCOUNT/<chat id>` (kind `direct` for a
  one-to-one chat, `group` otherwise; plus the usual `*` server conversation for
  the core's errors and restart notes); message id -> `ACCOUNT:<core id>`;
  sender address and display name from the message's contact; flags `s` (from
  me), `n` (an info line), `e` (`showPadlock`), `r` (mine, or seen). A
  non-text message is `[attachment: NAME]` plus its text. The saved-messages
  and device chats are left out. Unread = the core's fresh counter, at connect.
- **Events** (`get_next_event`): `IncomingMsg` and `MsgsChanged` (a message
  not yet shown is fetched and added; ours, already shown by `send`, are not
  doubled), `MsgFailed` (a note in the chat), `ChatModified` (title, members),
  `ChatDeleted`, `MsgsNoticed` (read on another device: unread goes to 0 without
  telling the core again), `ConnectivityChanged`, `Error` (a note in the server
  window). Events of other core accounts are ignored.
- **Contact requests:** a message from someone new arrives in a chat the core
  marks as a request; it is listed with a note, and the first reply calls
  `accept_chat`.
- **Reading:** `mark-read` also tells the core (`marknoticed_chat`,
  `markseen_msgs`), which sends read receipts if the user's settings say so.
- **History:** the last 50 messages of each chat at connect; `history --before`
  past the ring loads 50 more from the core (the `history CONV before` event),
  so, unlike IRC's, Delta Chat's history persists.
- **Invites (SecureJoin):** the core refuses to send to an address it has no
  key for ("e2e encryption unavailable"), and a plain `join ADDRESS` makes no
  key. Keys are exchanged by an invite link: `tvchat-backend invite ACCOUNT`
  (`get_chat_securejoin_qr_code`) prints one, and `join ACCOUNT LINK`
  (`https://i.delta.chat/#...` or `OPENPGP4FPR:...`) runs `secure_join`, which
  opens the chat and finishes the handshake in the background (its progress
  arrives as info lines). After that both sides can write; a `send` that is
  refused for want of a key says so.
- **Invitations by mail** (so nobody carries a link between terminals): `join
  ADDRESS` for an address the core holds no key for (`isKeyContact` false) mails
  the invite link - a plain mail from the account over its own SMTP (port from
  `smtp_port`; `smtp_security` ssl | starttls | plain, by default from the port),
  header `X-Tvchat-Invite: 1` - and answers with the server conversation, where
  the progress is told; their chat appears by itself once they accept. The
  other side's adapter looks in its own INBOX every 30 s (`INVITE_POLL`; its own
  IMAP login, `imap_security` likewise, in a `run_in_thread` job: imaplib
  blocks) for that header. A mail counts only if the link's `a=` names the
  `From:` address; anything else is reported and ignored. Each new one is an
  `invite ACCOUNT SENDER` event and a note in the server window; `invites` lists
  those waiting, `accept-invite ACCOUNT SENDER` runs `secure_join` and removes
  the mail, `decline-invite` just removes it. The UI asks at once (Yes / No /
  Cancel = later) and Chat > Accept invite... asks again. Mails answered are
  remembered by UID so a scan already in flight cannot list them again. Needs
  the mail servers in tvchat.conf (or the address's domain, which usually is
  the IMAP / SMTP host). The core's own copy of that mail is ignored: it shows
  no classic emails.
- **The optional tvmail link** (the two apps share nothing but a directory):
  tvmail's Message > Chat with sender / Open chat invite write a one-line
  `*.req` file into `$TVCHAT_REQUESTS`, else `$XDG_STATE_HOME/tvchat/requests`
  (`~/.local/state/tvchat/requests`), written under a temp name and renamed.
  `Chat.requests_tick` (every `REQUEST_POLL` = 2 s while a Delta Chat account
  is configured) acts on `chat ADDRESS` (the adapter's `join`: a chat, or an
  invitation by mail when there is no key) and `invite LINK` (`add_invite`:
  offered for acceptance like a mailed one, from the address the link names),
  deletes the file and tells the UI with a `notice TEXT` event (the status
  line). With no connected Delta Chat account a request waits. A bad or odd
  request is reported and dropped. Neither program needs the other.
- **Mailing the invitation through tvmail** (the other direction, also optional):
  `invite-mail ACCOUNT ADDRESS` runs `tvmail-backend send --to ADDRESS --subject
  ...` (found on PATH, else /usr/local/bin, ~/bin, ~/.local/bin; a `run_in_thread`
  job) with the link in the body, so the mail goes out through the user's
  ordinary mail account and lands in the recipient's ordinary inbox, where their
  tvmail offers Message > Open chat invite. `has-tvmail` says whether it can be
  used; the Invite dialog shows its "mail it to" field only then. The result is
  told in the server window.
- **Inviting to another server** (Chat > Invite..., any account to any account): the
  invitation for an IRC or Delta Chat account is a link - the Delta Chat invite
  link, or `irc://host[:port][/#channel]` (`ircs://` for TLS; `Chat.invite_for`) -
  and `invite-send ACCOUNT CONV [#CHANNEL]` sends it as a message ("Join me on ...")
  to the person or group in CONV, which can be a chat on any IRC or Delta Chat
  account; on the same IRC network with a channel it is a plain `/invite` instead.
  `Chat.find_invites`, run on every message added, looks in what is said to us in
  a direct chat or group (not ours, not in channels, server windows, mail or
  Floyd) for such a link: an `irc://` one goes to the IRC account whose host and
  port it names (`IrcAdapter.add_invite_url`; none: a note in the chat, no URL in
  it), a Delta Chat one to the first connected Delta Chat account
  (`add_invite`). Either way it is the same `invite ACCOUNT SENDER` event, and
  `invites` / `accept-invite` / `decline-invite` work unchanged; `invites` lines
  gain a third field, where to ("to #lobby on Libera"), only for IRC. Accepting
  joins the channel (or connects, for a bare server; the channel is then joined
  when registered). `join_invites = yes` (and the central Floyd) accept at once.
  `invite ACCOUNT [#CHANNEL]` prints the link for copying.
- **The nick joining table** (`[people]` in tvchat.conf; `People`, `parse_people`):
  people go by different names on different servers, so `name = account:handle, ...`
  says who is who (a bad account name or a handle given to two people is a config
  error, also for `check-config`; `reload-config` re-reads it; the `people` verb
  prints it; `people-from-identity [--check] [--file CONF]` makes the table from `identity login PERSON SCHEME HOST`
  (an account is listed under `irc`/`talk`/`deltachat` and its `host`, a Delta Chat account's `gateway`, `imap_server` or
  address domain) and, with `--check`, reports DISAGREE / MISSING / UNKNOWN against the file; a person whose rows are all `bot` is
  skipped; `email:` stays by hand). `Chat.handle_of(conv)` is the other side of a direct chat as its account
  knows them (an IRC nick, or the Delta Chat address they last wrote from); with
  the table `send_invite` looks up that person's handle on the target account
  and invites them *there* - an IRC `/invite` to their nick on that network, or
  `join` of their Delta Chat address (a chat, or an invitation by mail) - and only
  falls back to the link message when they have none. `who_is` names an invitation's
  sender as "carol (cpollitt)". Also `email:ADDRESS` in an entry (not an account: `EMAIL_HANDLE`)
  is where `Chat.mail_address_for` mails for them.
- **Notes between tvchat and tvmail** (`tvcommon/src/spool.cpp`; also tvcommon's README): a one-line
  file per note in the other app's inbox (`$TV_SPOOL_DIR`, else `~/.local/state/tvcommon/spool/<app>/`),
  shown there as a toast and deleted; expiry in the file name, so nothing needs the other app to be
  running. `notify()` sends errors on by itself (`[ui] share`), `spoolSend(..., always=true)` is for what
  is worth seeing at any level: `toastNewMessage` (direct chats only) and the `invite` event in
  `app.cpp`; tvmail does it for new mail. What came in is not sent on. Not done: a count of what is
  waiting over there in the status line, and a list of questions (the dialogs stay where they are,
  e.g. Accept invite...; the toast says where to answer).
- **Sharing a tvmail message in chat** (`share` in the requests directory; tvmail's Message > Share
  in chat): `Chat.add_share` queues the one-line text (control characters removed, 400 characters,
  dropped when the file is over `SHARE_MAX_AGE` = 10 min old, forgotten after `SHARE_KEEP` = 30 min, 20
  at most) and pushes a `share ID TEXT` event (a toast in the UI); nothing is said by itself. `shares`
  lists them, `share-send ID TEXT` says the text as the user edited it in the `[chat] share_to`
  channel (`join`, then `speak` - not `send`, so a text starting with / is no command) and `share-drop`
  forgets one. The target must be an IRC account; without it the request is answered with how to set it.
  The queue is in memory: a restarted backend has none.
- **Mailing chat lines** (optional, needs tvmail): Chat > Mail selection... takes the rows
  selected in the log (`TMailText::selectedText`) and runs `mail-chat CONV ADDRESS SUBJECT TEXT`
  (TEXT escaped as `keys` takes it), which hands it to `tvmail-backend send` in a thread
  (`mail_text_through_tvmail`, also what mails invitations) and says how it went as a `notice`
  event. `mail-address CONV` prefills the address.
- **tvmail's out-of-office as IRC away** (`[chat] ooo_away = yes`): `Chat.ooo_tick` every
  `OOO_POLL` = 300 s (first after 20 s) asks `tvmail-backend vacation status` in a thread
  (`ooo_wanted`: on, and today inside start..end) and `ooo_apply` sends `AWAY :text` / `AWAY` to each
  connected IRC adapter whose `ooo_sent` differs; a registration re-applies it. One way only:
  `/away` in tvchat never touches the mail reply. Not run by `floyd-daemon`.
- **Leave:** `part` on a Delta Chat conversation leaves a group (`leave_group`; the
  others are told) and then `delete_chat`s it, and removes the conversation. The
  UI asks first (Yes / No), since the history goes.
- **Groups** (encrypted, key-contacts only): `new-group ACCOUNT NAME [ADDRESS...]`
  (`create_group_chat`), `group-add`, `group-remove`, `group-rename CONV ...`. Only a
  person we hold a key for (`get_contacts`, which lists key-contacts) can be put in
  a group; an address with no key yet is invited by mail instead, and is added later
  with `group-add`. The group reaches its members with the first message sent to it
  (the core's "unpromoted" group). The Chat menu greys Add / Remove / Rename unless
  a Delta Chat group is shown.
- **Typed commands:** see below. `/me` is a line `* NAME text`; `/join` takes an email address
  or an invite link; `/leave` deletes the chat (the UI asks first); `/nick` sets the display
  name; `/invite`, `/name`, `/names`, `/whois` for groups and contacts.
- **Lost core:** an exit, a broken pipe or a core error while up -> `_lost()`
  -> restart after 2, 4 ... 300 s (like IRC's reconnect), a note in the server
  window; a start that fails the first time is not retried. Disconnect asks the
  core to stop its I/O, then closes its stdin, which ends it.

## The config editor

File > Edit configuration... opens tvchat.conf in an editor window (tvcommon's
`configwin.cpp`, shared with tvmail; a file that does not exist yet opens as the shipped
example). **F9** verifies the text in the window: it is written to a temp file and checked
with `tvchat-backend check-config FILE` - the file parses, every account has what its protocol
needs, ports are numbers, and the things pointed at exist (a cafile, the Delta Chat core, a
password for the login); `error:` lines stop an apply, `warning:` lines do not, nothing is
connected. **F8** verifies, saves (the old file kept as `tvchat.conf.bak.DATE-TIME`) and
applies: `reload-config` makes the running backend match the file - accounts the edit did
not touch keep their connections and conversations, removed or changed ones are
disconnected (a changed one that was live is connected again), new ones are added - and the
UI re-reads the accounts; with no backend running (no config before) it is started.
**Ctrl-S** only saves. Closing an edited window asks.

## Configuration

`~/.config/tvchat/tvchat.conf` (INI; `$TVCHAT_CONF` overrides; no file = no
chat, no co-process). `configure/tvchat.conf.example` is the commented
reference and is installed with the docs. No interpolation, so `%` is literal.
`[account:NAME]`: NAME may not contain `/`, `\` or whitespace; `protocol = irc |
talk | deltachat` is required; `display =` defaults
to NAME. `[chat] autoconnect` must name existing accounts; they connect when
`serve` starts. `[ui] mesg = n | y` (default n) is read by the C++.

## Tests

Five layers under `./test.sh`; see [tests/README.md](tests/README.md). None
needs network access or a real account. Conventions: stdlib only in Python;
C++17 across `src/`; comments in the existing explanatory style; no
credentials in code, tests or examples; every squashed bug gets a
[BUGS.md](BUGS.md) row and a regression case. Timing in the pty tests: wait for
a condition, never a fixed delay (tvmail BUGS #47).
