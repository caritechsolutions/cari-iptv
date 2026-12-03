#!/usr/bin/env bash
#
# Gets (and keeps renewed) the certificate the edges present to viewers.
#
# One wildcard certificate from Let's Encrypt, proved through Cloudflare DNS, so
# no port 80 or 443 has to be open anywhere. It is kept on this server only; the
# edges collect it from the middleware when they report, and never see the
# Cloudflare token.
#
#   sudo bash scripts/edge-cert.sh --domain edge.example.net --email you@example.net \
#        --cf-token TOKEN --cf-zone-id ZONE_ID --cf-account-id ACCOUNT_ID
#
#   --domain    the certificate covers *.DOMAIN and DOMAIN (edges are then named
#               edge1.DOMAIN, edge2.DOMAIN ... in DNS and on the Edges page)
#   --cf-token  a Cloudflare API token allowed to edit DNS for that zone only
#               (Cloudflare: My Profile > API Tokens > "Edit zone DNS" template)
#   --cf-zone-id, --cf-account-id
#               needed when the token is limited to one zone, as it should be: the
#               token cannot look these up by itself. Both are on the zone's Overview
#               page in Cloudflare (right-hand side, under "API").
#   --dir       where the middleware reads it (default /etc/cari-iptv/edge-cert,
#               the default on the Geo-blocking & delivery page)
#   --staging   use Let's Encrypt's test service first (no rate limits, not trusted)
#
# Renewal is automatic (acme.sh installs a daily cron job); each renewal is copied
# into place and the edges pick it up within seconds.
set -euo pipefail

DOMAIN=""; EMAIL=""; CF_TOKEN=""; CF_ZONE=""; CF_ACCOUNT=""; DIR="/etc/cari-iptv/edge-cert"; STAGING=0
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
while [ $# -gt 0 ]; do
    case "$1" in
        --staging) STAGING=1; shift; continue ;;
    esac
    [ $# -ge 2 ] || die "$1 needs a value"
    case "$1" in
        --domain) DOMAIN="$2" ;;
        --email) EMAIL="$2" ;;
        --cf-token) CF_TOKEN="$2" ;;
        --cf-zone-id) CF_ZONE="$2" ;;
        --cf-account-id) CF_ACCOUNT="$2" ;;
        --dir) DIR="$2" ;;
        *) die "unknown option: $1" ;;
    esac
    shift 2
done
[ "$(id -u)" = "0" ] || die "run this with sudo"
[ -n "$DOMAIN" ] && [ -n "$EMAIL" ] && [ -n "$CF_TOKEN" ] || die "--domain, --email and --cf-token are needed"
command -v curl >/dev/null 2>&1 || die "curl is needed"
case "$CF_ZONE$CF_ACCOUNT" in *[!0-9a-f]*) die "--cf-zone-id and --cf-account-id are 32 characters of 0-9 and a-f" ;; esac

WEB_GROUP="www-data"
getent group "$WEB_GROUP" >/dev/null 2>&1 || WEB_GROUP="root"
ACME="/root/.acme.sh/acme.sh"
if [ ! -x "$ACME" ]; then
    echo "== Installing acme.sh"
    curl -fsSL https://get.acme.sh | sh -s email="$EMAIL" >/dev/null
fi
[ -x "$ACME" ] || die "acme.sh did not install"

mkdir -p "$DIR"
chown root:"$WEB_GROUP" "$DIR"; chmod 0750 "$DIR"
SERVER="letsencrypt"; [ "$STAGING" = "1" ] && SERVER="letsencrypt_test"

echo "== Asking Let's Encrypt for *.$DOMAIN (through Cloudflare DNS; this takes a minute or two)"
export CF_Token="$CF_TOKEN"
# a token limited to one zone cannot list zones: acme.sh is then told the zone and account
[ -n "$CF_ZONE" ] && export CF_Zone_ID="$CF_ZONE"
[ -n "$CF_ACCOUNT" ] && export CF_Account_ID="$CF_ACCOUNT"
# A certificate already here from the other service (a test one when the real one is
# wanted, or the reverse) is not "still good": it is replaced.
FORCE=""
CONF="/root/.acme.sh/*.${DOMAIN}_ecc/*.${DOMAIN}.conf"
if [ -f "$CONF" ]; then
    if grep -q "^Le_API=.*staging" "$CONF"; then HAVE=1; else HAVE=0; fi
    [ "$HAVE" != "$STAGING" ] && FORCE="--force"
fi
"$ACME" --issue $FORCE --server "$SERVER" --dns dns_cf -d "*.$DOMAIN" -d "$DOMAIN" --keylength ec-256 || {
    rc=$?
    # 2 = the certificate is still good and was not renewed: carry on and install it
    [ "$rc" = "2" ] || die "the certificate was not issued (see the lines above)"
}
"$ACME" --install-cert -d "*.$DOMAIN" --ecc \
    --fullchain-file "$DIR/fullchain.pem" --key-file "$DIR/privkey.pem" \
    --reloadcmd "chown root:$WEB_GROUP '$DIR/fullchain.pem' '$DIR/privkey.pem'; chmod 0640 '$DIR/fullchain.pem' '$DIR/privkey.pem'"

echo
echo "== Done"
echo "  certificate  $DIR/fullchain.pem  (covers *.$DOMAIN and $DOMAIN)"
echo "  renewal      automatic (acme.sh cron job as root)"
echo "  edges        collect it at their next report: the Edges page shows 'Certificate: installed'"
ISSUER=$(openssl x509 -in "$DIR/fullchain.pem" -noout -issuer 2>/dev/null || true)
echo "  issued by    ${ISSUER#issuer=}"
if [ "$STAGING" = "1" ]; then
    echo "  NOTE: this is a TEST certificate (browsers will not trust it). Run again without --staging."
elif printf '%s' "$ISSUER" | grep -qi "staging"; then
    die "the certificate in place is still the TEST one; the real one was not issued (see the lines above)"
fi
exit 0
