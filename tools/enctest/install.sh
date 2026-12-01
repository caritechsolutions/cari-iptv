#!/usr/bin/env bash
# Puts three short test streams on a VOD server so the encryption options for
# live-TV timeshift can be tried on every device (Roku, web, Android, iOS).
#
#   A   CMAF chunks, audio and video together, no encryption
#   B   CMAF chunks, audio and video together, AES-128, key by URL
#   A2  CMAF chunks, audio in its own track, no encryption
#   B2  CMAF chunks, audio in its own track, AES-128, key by URL   (proposed for timeshift)
#   D   TS chunks, AES-128, key by URL   (what the VOD server does today)
#
# Run on the VOD server:
#   curl -sSL "https://raw.githubusercontent.com/caritechsolutions/cari-iptv/BRANCH/tools/enctest/install.sh?$(date +%s)" | sudo bash
# Remove afterwards:
#   ... | sudo bash -s -- remove
set -euo pipefail

BRANCH="${BRANCH:-claude/intelligent-knuth-xzkkd7}"
LIBRARY_GIVEN="${LIBRARY:-}"
LIBRARY="${LIBRARY:-/var/lib/vod-server/library}"
CONF="${CONF:-/etc/vod-server/vod-server.conf}"
SRC="${SRC:-https://raw.githubusercontent.com/caritechsolutions/cari-iptv/${BRANCH}/tools/enctest/enctest.tar.gz}"
DEST="$LIBRARY/enctest"

if [ "${1:-}" = "remove" ]; then
    rm -rf "$DEST"
    echo "Removed $DEST"
    exit 0
fi

# the library folder this server really uses, if its config says so
if [ -z "$LIBRARY_GIVEN" ] && [ -r "$CONF" ]; then
    p=$(sed -n 's/^[[:space:]]*library_path[[:space:]]*=[[:space:]]*//p' "$CONF" | head -1)
    if [ -n "$p" ] && [ -d "$p" ]; then LIBRARY="$p"; DEST="$LIBRARY/enctest"; fi
fi
[ -d "$LIBRARY" ] || { echo "ERROR: library folder not found: $LIBRARY"; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
echo "Fetching test streams..."
case "$SRC" in
    http*) curl -fsSL --retry 3 "$SRC?$(date +%s)" -o "$tmp/enctest.tar.gz" ;;
    *)     cp "$SRC" "$tmp/enctest.tar.gz" ;;
esac
rm -rf "$DEST"
mkdir -p "$DEST"
tar -xzf "$tmp/enctest.tar.gz" -C "$DEST"

# same owner as the rest of the library, readable by the server
owner=$(stat -c '%U:%G' "$LIBRARY")
chown -R "$owner" "$DEST"
chmod -R a+rX "$DEST"

for d in a_cmaf_clear b_cmaf_aes128 d_ts_aes128 a2_cmaf_split_clear b2_cmaf_split_aes128; do
    [ -s "$DEST/$d/master.m3u8" ] || { echo "ERROR: $d is missing after unpacking"; exit 1; }
done

echo
echo "Installed in $DEST. Stream addresses (put this server's public address in front):"
echo "  A  /content/enctest/a_cmaf_clear/master.m3u8"
echo "  B  /content/enctest/b_cmaf_aes128/master.m3u8"
echo "  D  /content/enctest/d_ts_aes128/master.m3u8"
echo "  A2 /content/enctest/a2_cmaf_split_clear/master.m3u8"
echo "  B2 /content/enctest/b2_cmaf_split_aes128/master.m3u8"
