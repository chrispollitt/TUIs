#!/usr/bin/env bash
set -eu
# Cygwin: cmake finds its modules from the path it was run as; a PATH with /bin but
# not /usr/bin (a bare ssh login) makes it look in /share and fail with "Could not
# find CMAKE_ROOT"
case "$(uname -s 2>/dev/null)" in CYGWIN*) PATH=/usr/bin:$PATH; export PATH ;; esac
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

PREFIX="/usr/local"
BUILD="$here/build"

os=$(uname -s 2>/dev/null || echo unknown)
IS_CYGWIN=0; case "$os" in CYGWIN*) IS_CYGWIN=1 ;; esac
SUDO=""
[ "$IS_CYGWIN" = 0 ] && [ "$(id -u)" != 0 ] && command -v sudo >/dev/null 2>&1 && SUDO=sudo

target="$PREFIX"; [ -e "$target" ] || target=$(dirname "$PREFIX")
if [ -w "$target" ]; then
  cmake --install "$BUILD" --prefix "$PREFIX"
elif [ -n "$SUDO" ]; then
  echo "no write access to $PREFIX - using sudo"
  $SUDO cmake --install "$BUILD" --prefix "$PREFIX"
else
  echo "no write access to $PREFIX and no sudo - trying anyway"
  cmake --install "$BUILD" --prefix "$PREFIX"
fi


# The central Floyd token goes in /etc/tvchat/floyd-client.conf, once for every user of this machine (not in each user's
# config); it is moved there from the installing user's own config when one holds it.  Never fails the install.
if [ -f "$here/../tvcommon/floyd-system-conf.sh" ]; then
  bash "$here/../tvcommon/floyd-system-conf.sh" || echo "floyd: could not set up /etc/tvchat/floyd-client.conf (see above)"
fi
