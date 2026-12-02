#!/usr/bin/env bash
# floyd-system-conf.sh - keep the central Floyd server and token in /etc, once per machine, not in every user's config.
#
# Run by tvmail/install.sh, tvcal/install.sh and tvchat/install.sh after `cmake --install` (so `make install` does it); also
# fine to run by hand:  FLOYD_TOKEN=... ./floyd-system-conf.sh
#
# Writes /etc/tvchat/floyd-client.conf (mode 644, so every user's tv* apps can read it):
#     [floyd]
#     server = cpbee
#     token  = ...
# A user's own [floyd] section in ~/.config/tv*/tv*.conf still wins, key by key; with none, the apps use this file, and
# `!setup` (Floyd, F7) gives each user the rest of their own settings the first time they start an app.
#
# Where the token comes from, first match wins:
#   1. the file already has one - it is kept, nothing changes;
#   2. $FLOYD_TOKEN (and $FLOYD_SERVER);
#   3. the [floyd] token (and server) already in the installing user's ~/.config/tvmail|tvcal|tvchat/*.conf (it is moved here;
#      those copies are removed later by `!setup all`, which backs them up first);
#   4. asked for on the terminal (not echoed) - Enter to skip.
# With no token the install still succeeds; the last line says how to add it.  The token is never put on a command line.
#
# $FLOYD_SYSTEM_CONF overrides the path (the tests do).  Needs write access to /etc/tvchat (root, or sudo on Linux; on Cygwin
# an administrator); without it nothing is written and the message says so.
set -eu

conf=${FLOYD_SYSTEM_CONF:-/etc/tvchat/floyd-client.conf}
dir=$(dirname -- "$conf")
say() { printf '%s\n' "floyd: $*"; }

SUDO=""
case "$(uname -s 2>/dev/null)" in CYGWIN*) ;; *) [ "$(id -u)" != 0 ] && command -v sudo >/dev/null 2>&1 && SUDO=sudo ;; esac

# [floyd] KEY of a conf file (the first one), blank when none
conf_get() {
  awk -v want="$2" '
    /^[ \t]*\[/ { s = tolower($0); gsub(/[ \t]/, "", s); sect = s; next }
    sect == "[floyd]" {
      line = $0; sub(/\r$/, "", line)
      i = index(line, "="); if (i == 0) next
      k = substr(line, 1, i - 1); gsub(/^[ \t]+|[ \t]+$/, "", k)
      if (tolower(k) == want) { v = substr(line, i + 1); gsub(/^[ \t]+|[ \t]+$/, "", v); print v; exit }
    }' "$1" 2>/dev/null || true
}

existing=""
[ -f "$conf" ] && existing=$(conf_get "$conf" token)
if [ -n "$existing" ]; then
  say "$conf already holds the central token - kept."
  exit 0
fi

token=${FLOYD_TOKEN:-}
server=${FLOYD_SERVER:-}
if [ -z "$token" ]; then
  home=$HOME                                              # under sudo: the home of the user who ran sudo, not root's
  [ -n "${SUDO_USER:-}" ] && home=$(eval echo "~$SUDO_USER" 2>/dev/null || echo "$HOME")
  for app in tvmail tvcal tvchat; do
    f="$home/.config/$app/$app.conf"
    [ -f "$f" ] || continue
    t=$(conf_get "$f" token)
    if [ -n "$t" ]; then
      token=$t; [ -n "$server" ] || server=$(conf_get "$f" server)
      say "taking the token from $f (it moves to $conf)"
      break
    fi
  done
fi
if [ -z "$token" ] && [ -t 0 ] && [ -t 1 ]; then
  printf 'floyd: the central Floyd token for this machine (from ~/floyd-gate.token on the server; Enter to skip): '
  stty -echo 2>/dev/null || true
  read -r token || token=""
  stty echo 2>/dev/null || true
  printf '\n'
fi
if [ -z "$token" ]; then
  say "no central token yet, so none is stored.  Add it later, once for everybody:"
  say "    sudo FLOYD_TOKEN=... $0        (or, as an administrator, in any tv* app: F7, then  !setup join HOST TOKEN)"
  exit 0
fi
[ -n "$server" ] || server=cpbee

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
{
  printf '# %s - written by floyd-system-conf.sh (make install) on %s.\n' "$conf" "$(date +%Y-%m-%d)"
  printf '# The master Floyd and the central token, for every user of this machine.  A user'"'"'s own [floyd] section in\n'
  printf '# ~/.config/tv*/tv*.conf still wins.  Mode 644: every user'"'"'s tv* apps read it.\n'
  printf '[floyd]\nserver = %s\ntoken = %s\n' "$server" "$token"
} > "$tmp"

if [ -e "$conf" ] && [ -n "$(cat "$conf")" ]; then       # an old file with other settings: keep a copy
  $SUDO mkdir -p "$dir/BAK" 2>/dev/null || true
  $SUDO cp -p "$conf" "$dir/BAK/$(basename "$conf").$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
fi
if $SUDO mkdir -p "$dir" 2>/dev/null && $SUDO cp "$tmp" "$conf" 2>/dev/null && $SUDO chmod 644 "$conf" 2>/dev/null; then
  say "the central Floyd server ($server) and token are in $conf (mode 644) - not in each user's config."
else
  say "could not write $conf (no permission).  Run as an administrator / with sudo:  sudo FLOYD_TOKEN=... $0"
fi
