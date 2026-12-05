# tvchat

A chat client for the text terminal, wearing the face of Borland's Turbo
Vision: drop-down menus, shadowed dialogs, the cyan desktop, F10 for the menu
bar. IRC (with the IRCv3 extensions a modern server offers), talk(1) and
Delta Chat.

It is tvmail's sibling: the same look and the same split. The C++ front end
draws windows. Everything protocol-specific (sockets, TLS, SASL, parsing)
lives in a stdlib-only Python helper, `tvchat-backend`, which tvchat keeps
running as a co-process. The two apps share their common C++ in
[`../tvcommon`](../tvcommon).

![tvchat in a terminal: the Servers table (Name, Proto, Conn) on the left, the conversations top right, the chat below, the menu bar and key line](images/tvchat.png)

## The window

- **Servers (left):** a table, `Name | Proto | Conn`: each account with its unread
  count, its protocol (`IRC`, `talk`) and whether it is connected (`Yes`, `No`;
  `...` while connecting, `Err` after an error).
- **Conversations (top right):** the highlighted account's, starting with
  its server messages (MOTD, notices, SASL results), then channels and
  people.
- **The chat (bottom right):** the conversation picked, its log over the
  input line. Enter sends; PgUp at the top of the log fetches older lines
  (from the server too, when it keeps history - IRCv3 `chathistory`, as
  Ergo does). A line can be a command: `/me`, `/join`, `/part`, `/msg`,
  `/nick`, `/topic`, `/quote`; the server messages take commands only.

Typed **/commands** are the same words for IRC, talk and Delta Chat - `/help` lists them,
`/status`, `/whoami`, `/me`, `/join`, `/query`, `/msg`, `/leave`, `/names`, `/whois`, `/ping`, `/clear`,
`/quit` and more - so the three feel alike; `//text` sends a line that starts with `/`.

**talk(1)** too (`protocol = talk`): through the one talkd on the LAN master
(chrispollitt/POSIX `chat-setup`), so a plain `talk you@cpbee` from any shell
rings you in tvchat. Chat > Chat with... calls, Enter answers, Chat > This chat... > Leave hangs
up. A talk conversation has two views, View > Talk view (Ctrl-T): *classic*,
talk's own split screen in the chat pane with every keystroke sent (the
default), or *IRC*, the log with whole lines and "... is typing".

**Delta Chat** too (`protocol = deltachat`): encrypted chat over a mailbox of
its own, through the official `deltachat-rpc-server` core (INSTALL.md says
how to get it, and how to set the account up with one command). Two people
swap keys once: **Chat > Chat with...** an address you hold no key for mails
them an invitation, their tvchat asks "Accept?", and the chat opens on both
sides (or give them the link from Chat > Invite...; they paste it into Chat
with...). The Chat menu is the same for IRC, Delta Chat and talk, and the same
words work typed (`/chat`, `/invite`, `/accept` ...). Unlike IRC, the history is kept by the core, so PgUp reads all of it.

**Floyd** (`protocol = floyd`): a robot to keep you company, after Infocom's
*Planetfall*. No server, no network: he is an account with one conversation. He
speaks of himself in the third person, is delighted by most things, and talks
by himself when you leave him alone (`idle = SECONDS`, default 180, 0 = never;
he shuts down to save power after three tries). He also plays a little
interactive fiction with you: he holds things out (`take it`), and the
parser understands `look`, `take`, `drop`, `inventory`, `go north`,
`give X to floyd`, `examine X` and `fetch X`, typed bare or as `/look`,
`/take`, `/drop`, `/inventory`. He does small errands: `what time is it`,
`flip a coin`, `roll d20`, `count to 5`, `remind me in 10 minutes to stretch`.
`/play` starts Hider and Seeker, at which he is terrible. A plain line that
is not a parser line, like "take care", is just chat.

He is also an old-school channel bot, in his own voice: `!seen NICK`, `!tell NICK MESSAGE`
(delivered the next time they speak), karma with `someone++` / `someone--` and `!karma`,
`!quote` / `!addquote`, `!learn THING is WHAT` then `!THING` or `THING?`, `!8ball`, `!joke` (a setup, then the
punchline a moment later), `!help`, and `!fortune`, which asks the real `fortune(6)` when it is installed and has a few of his own
when it is not. What he remembers (seen, tells, karma, quotes, facts) is kept between sessions in
`~/.local/share/tvchat/floyd/NAME.json` (`memory = PATH` moves it, `memory = none` keeps nothing).

**The central Floyd.** Floyd now lives on the LAN master (cpbee), as a persistent bot with his own
IRC nick: `tvchat-backend floyd-daemon`, run by systemd (INSTALL.md, `configure/floyd.conf.example`).
`/msg Floyd hello`, or invite him to a channel, from tvchat or any IRC client; in a channel he
answers `!commands`, `nick++` and `floyd: ...`. The `protocol = floyd` account in your own
`tvchat.conf` refuses to start unless it has `local = yes`. **Admins** (`admins =` in his config:
services accounts, `chris` for now) can send him orders: `!whoami` says who he thinks you are, and
`!claude QUESTION` (or `claude QUESTION` in a private message) has him consult the Claude CLI, run
as the service user with read-only tools; anyone else is politely refused.

**Levels.** `level = off | minimal | helpful | chatty | clippy` (per account; `!level NAME` sets it
for one conversation, admins only on the server) says how much he does: *off* hears nothing;
*minimal* answers when spoken to and runs `!commands`; *helpful* adds the useful things in plain
words, karma and delivering `!tell`s; *chatty* (the default) adds banter, games and talking by
himself; *clippy* adds unprompted tips, always introduced "Floyd not clippy but ..." (at most one
per conversation every 5 minutes; `floyd: shoo` silences him for an hour). `!level` alone says
where he is.

**Useful things** (in tvmail's Floyd too): `!calc 12*7` (arithmetic only - never code),
`!convert 5 km to mi` (length, mass, volume, speed, time, data, temperature), `!time in Tokyo`,
`!todo [add X|done N|clear]` and `!note X` / `!notes` (each person has their own, kept between
sessions), and `!catchup` (or "floyd: catch me up"): who said what since you last spoke - how
many messages, who, what mentioned you, questions asked, links. From *helpful* up the first
three also work as plain questions: "floyd: what is 12*7", "how many feet in 3 m".

**Floyd in your other conversations** (only with `local = yes`). In any IRC channel, talk call or Delta Chat chat, `/floyd`
(or `/floyd on`) has him listen there, switching his account on if it was off (and from then on
he starts with tvchat); `/floyd off` sends him away, `/floyd status` says. He then answers `!commands`, `nick++` and `floyd: ...` (the
errands, the games, the parser) and notes who says what for `!seen` and `!tell`; the rest of the
conversation he ignores. He speaks **as you**, so every line starts with `[Floyd] ` (`tag =` changes
or empties it, `/me` actions are sent as they are), he leaves at least 2 seconds between answers,
ignores lines older than a minute, and never answers a line that carries his own tag. `attach =
libera/#tvmail-test, delta/*` in his account section lists conversations (by id, `*` matches) to
attach him to every time.

Messages that need no answer are **toasts** - a note at the bottom right that goes away by itself;
Window > Notification history keeps them.
A new message raises a toast when it lands in a conversation you are not looking at, or in the
one shown when you have touched no key for `[ui] idle` seconds (default 60). Your own lines,
notices and replayed history do not. `[ui] beep = y` adds a BEL, which a terminal turns into a
beep or a window flash (default off).

**Configuration** can be edited in the app: File > Edit configuration... opens
`tvchat.conf` in a window; F9 verifies it (nothing is connected), F8 verifies, saves and
applies it to the running backend - accounts you did not touch keep their connections.

**The `[people]` table** (who is who across accounts, used by Chat > Invite...) need not be kept by hand when the
`identity` list (POSIX net-utils) knows the people: `tvchat-backend people-from-identity` prints a `[people]` block with each
person's login on every IRC, talk and Delta Chat account whose protocol and host the list knows them under (bots are left
out; `identity` is run, or `$IDENTITY_CMD`). `tvchat-backend people-from-identity --check` compares the table in your
`tvchat.conf` (or `--file CONF`) with the list: `DISAGREE` (another login on an account), `MISSING` (a person or account
the list knows), `UNKNOWN` (a name it does not); exit 3 on a finding. `email:` handles are not in the list: keep them by hand.

A lost connection comes back by itself: tvchat pings a quiet server, and
reconnects after 2 s, 4 s, 8 s ... up to 5 minutes, rejoining its channels.
What you send is paced (a burst of 5 lines, then 2 a second), so a long
paste does not get you thrown off the server.

**Input history:** in the input line, Up and Down recall what you sent before (Down comes back to
what you were typing), across conversations and sessions - kept in `~/.local/state/tvchat/input-history`
(500 lines, mode 600). A `/msg NickServ ...`, `/oper`, `/pass` or `/quote pass` line is never kept, nor is
a line you start with a space. PgUp / PgDn and Shift-Up / Shift-Down scroll the log.

Tab moves servers → conversations → input. As in tvmail, moving a highlight
shows what it points at, and a conversation counts as read once the chat pane
has the focus. Unsent text stays with its conversation; Alt-X asks before it
is thrown away.

The menus and the key line follow tvmail's: File ▸ Reload (`F5`) and Exit
(`Alt-X`), Chat (`Alt-C`, where tvmail has Message), Edit, View, Window (Next,
Previous, Zoom, Tile, Cascade, List `Alt-0`, Redraw, Close), Help; the key line
ends `F5 Reload  F6 Next  Alt-X Exit  F1 Help` in both apps.

Ctrl-L (Window ▸ Redraw screen) repaints the whole screen. While tvchat
runs, its terminal takes no messages - it clears the terminal's group-write
bit, as `mesg n` does - so `talk` requests and `write` / `wall` messages from
ordinary users don't land on top of the window; the mode goes back on exit,
while a command run from it has the terminal, and while it is stopped. Root's
messages (`wall` run by root, shutdown notices) still get through: Ctrl-L
clears them. `mesg = y` under `[ui]` in `tvchat.conf` keeps taking messages.

## Quick start

```sh
./build.sh                      # fetches + patches Turbo Vision, builds
./install.sh                    # /usr/local (sudo if needed)
cp configure/tvchat.conf.example ~/.config/tvchat/tvchat.conf   # then edit
tvchat
```

Passwords never go in `tvchat.conf`: `$TVCHAT_PASS_<ACCOUNT>`, then a `password_cmd` if you set
one (`[auth] password_cmd = auth get {scheme} {host} {user}`, or one under `[account:NAME]`, or
`$TVCHAT_PASSWORD_CMD`: it prints the password and exits non-zero when it has none, in which case the
files below are used), then `~/.mu-tickets` (a `~/.netrc` only as a last fallback), for the SASL login (and a Delta Chat mailbox
as `imaps`). For your own IRC server on
the LAN, `chrispollitt/POSIX`'s `chat-setup` installs Ergo
(`configure-ergo.sh`) and points tvchat at it (`configure-tvchat.sh`). See
[INSTALL.md](INSTALL.md).

## Files

| path | what |
| --- | --- |
| `src/` | the C++ front end: `main.cpp`, `app.cpp`, `chat.cpp` (the client side of the backend), `chatwin.cpp` (the window and the Chat menu) |
| `backend/tvchat-backend` | the Python helper (`man tvchat-backend`) |
| `configure/tvchat.conf.example` | a commented configuration |
| `tests/` | `./test.sh` runs them all (see [tests/README.md](tests/README.md)) |
| `PRIMER.md` | the three chat protocols and how to bring each up: the server side once, the client side per machine |
| `DESIGN.md` | how it is built: the backend, the protocol, the IRC and talk adapters, the window |
| `TO-DO.txt` | what is not done yet |
| `BUGS.md` | the bug list |
| `HISTORY.md` | what changed, release by release |
