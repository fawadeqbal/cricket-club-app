#!/usr/bin/env bash
# Adds the API's site to the server's shared nginx config, or takes it out.
#
#   nginx-site.sh add api.cricket.fawadiqbal.dev   adds the site (after the certificate exists)
#   nginx-site.sh remove                           takes it out again
#   nginx-site.sh show api.cricket.fawadiqbal.dev  prints what add would add
#
# The camera relay's site the same way, under its own markers:
#   SITE=cricket-relay UPSTREAM=http://cricket-relay-mediamtx:8889 nginx-site.sh add cam.cricket.fawadiqbal.dev
#
# The site sits between two marker lines at the end of the file, so the rest
# of the file (the other apps' sites) is never changed. Before the live file
# changes, the new config is tested inside the nginx container; the old file is
# kept beside it; the file is rewritten in place (it is bind-mounted as a single
# file, and replacing it would leave nginx reading the old one); then nginx
# reloads, which keeps every open connection.
set -euo pipefail

NGINX_CONF=${NGINX_CONF:-/home/opc/chat-nest-backend/nginx/nginx.conf}
NGINX_CONTAINER=${NGINX_CONTAINER:-chat-nest-nginx}
# Where the container sees NGINX_CONF.
NGINX_CONF_INSIDE=${NGINX_CONF_INSIDE:-/etc/nginx/conf.d/default.conf}
SITE=${SITE:-cricket-app}
UPSTREAM=${UPSTREAM:-http://cricket-api:3000}
# Where nginx's 443 is reachable from this machine, to check the new site after the reload.
CHECK_PORT=${CHECK_PORT:-443}
# The block is found by these markers' starts, so the words after them may change.
MARK_BEGIN="# --- $SITE: begin"
MARK_END="# --- $SITE: end"
BEGIN="$MARK_BEGIN (deploy/behind-nginx/nginx-site.sh; take out with: SITE=$SITE nginx-site.sh remove) ---"
END="$MARK_END ---"

die() { printf 'nginx-site: %s\n' "$*" >&2; exit 1; }
cmd=${1:-}
domain=${2:-}

site() {
  local connection='$connection_upgrade' v6_80='' v6_443=''
  # Without the usual map in the file, send a plain "upgrade".
  grep -q 'map \$http_upgrade \$connection_upgrade' "$NGINX_CONF" || connection='"upgrade"'
  # IPv6 only where the other sites already listen on it.
  if grep -q 'listen \[::\]' "$NGINX_CONF"; then
    v6_80=$'\n    listen [::]:80;'
    v6_443=$'\n    listen [::]:443 ssl;'
  fi
  cat <<EOF
$BEGIN
server {
    listen 80;$v6_80
    server_name $domain;
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;$v6_443
    http2 on;
    server_name $domain;
    ssl_certificate     /etc/letsencrypt/live/$domain/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$domain/privkey.pem;
    # Looked up per request, so nginx still starts when the API is down.
    resolver 127.0.0.11 valid=30s ipv6=off;
    # The API's biggest upload is a 10 MB support file.
    client_max_body_size 25m;

    location / {
        set \$${SITE//-/_}_up $UPSTREAM;
        proxy_pass \$${SITE//-/_}_up;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        # Live scores (Socket.IO) upgrade to a WebSocket.
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection $connection;
        proxy_read_timeout 300s;
    }
}
$END
EOF
}

# The file without this app's block (and without blank lines at its end).
others() {
  awk -v b="$MARK_BEGIN " -v e="$MARK_END " '
    index($0, b) == 1 { skip = 1 }
    !skip { lines[++n] = $0 }
    index($0, e) == 1 { skip = 0 }
    END { while (n > 0 && lines[n] ~ /^[[:space:]]*$/) n--; for (i = 1; i <= n; i++) print lines[i] }
  ' "$NGINX_CONF"
}

# Tests a whole candidate config inside the container, leaving the live one alone.
test_candidate() {
  local main
  main=$(docker exec "$NGINX_CONTAINER" cat /etc/nginx/nginx.conf)
  grep -q 'include /etc/nginx/conf.d/\*.conf;' <<<"$main" ||
    die "can't test safely: /etc/nginx/nginx.conf in $NGINX_CONTAINER has no 'include /etc/nginx/conf.d/*.conf;'"
  local status=0
  docker cp -q "$1" "$NGINX_CONTAINER:/tmp/cricket-candidate.conf"
  docker exec "$NGINX_CONTAINER" sh -c \
    "sed 's#include /etc/nginx/conf.d/\*.conf;#include /tmp/cricket-candidate.conf;#' /etc/nginx/nginx.conf >/tmp/cricket-test-main.conf && nginx -t -q -c /tmp/cricket-test-main.conf" ||
    status=1
  docker exec "$NGINX_CONTAINER" rm -f /tmp/cricket-candidate.conf /tmp/cricket-test-main.conf
  return $status
}

apply() {
  local candidate=$1 backup
  test_candidate "$candidate" || die "the new config failed nginx's test; nothing was changed"
  backup="$NGINX_CONF.before-cricket-$(date +%Y%m%d-%H%M%S)"
  cp -p "$NGINX_CONF" "$backup"
  # In place: keeps the file the container has mounted.
  cat "$candidate" >"$NGINX_CONF"
  if [ "$(docker exec "$NGINX_CONTAINER" sha256sum "$NGINX_CONF_INSIDE" | cut -d' ' -f1)" != "$(sha256sum "$candidate" | cut -d' ' -f1)" ]; then
    cat "$backup" >"$NGINX_CONF"
    die "the container doesn't see the new file at $NGINX_CONF_INSIDE; put the old one back"
  fi
  if ! docker exec "$NGINX_CONTAINER" nginx -t -q; then
    cat "$backup" >"$NGINX_CONF"
    die "nginx's test failed on the live file; put the old one back (nothing was reloaded)"
  fi
  docker exec "$NGINX_CONTAINER" nginx -s reload
  echo "nginx reloaded. The previous config is $backup"
}

# After a reload: which certificate nginx now hands out for the domain.
served_subject() {
  openssl s_client -connect "127.0.0.1:$CHECK_PORT" -servername "$domain" </dev/null 2>/dev/null |
    openssl x509 -noout -subject 2>/dev/null || true
}

[ -f "$NGINX_CONF" ] || die "no nginx config at $NGINX_CONF (set NGINX_CONF)"
[ -w "$NGINX_CONF" ] && [ -w "$(dirname "$NGINX_CONF")" ] || [ "$cmd" = show ] ||
  die "run this as the owner of $NGINX_CONF"
docker inspect "$NGINX_CONTAINER" >/dev/null 2>&1 || die "no container $NGINX_CONTAINER (set NGINX_CONTAINER)"
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT

case "$cmd" in
  show)
    [ -n "$domain" ] || die "give the domain: $0 show api.example.com"
    site
    ;;
  add)
    [ -n "$domain" ] || die "give the domain: $0 add api.example.com"
    docker exec "$NGINX_CONTAINER" test -f "/etc/letsencrypt/live/$domain/fullchain.pem" ||
      die "no certificate for $domain yet: get it first (README.md, \"HTTPS certificate\")"
    if others | grep -q "server_name[^;]*[[:space:]]${domain//./\\.}[[:space:];]"; then
      die "another site in $NGINX_CONF already serves $domain"
    fi
    { others; printf '\n'; site; } >"$tmp"
    apply "$tmp"
    # A reload that can't open a socket keeps the old config without saying so.
    for _ in 1 2 3 4 5; do
      sleep 1
      if served_subject | grep -qF "$domain"; then
        echo "nginx serves $domain: $(curl -sk --noproxy '*' -o /dev/null -w 'HTTP %{http_code}' --resolve "$domain:$CHECK_PORT:127.0.0.1" "https://$domain:$CHECK_PORT/health") for /health"
        exit 0
      fi
    done
    die "after the reload nginx still doesn't serve $domain's certificate; see: docker logs --tail 20 $NGINX_CONTAINER"
    ;;
  remove)
    grep -qF "$MARK_BEGIN " "$NGINX_CONF" || { echo "The site isn't in $NGINX_CONF; nothing to do."; exit 0; }
    others >"$tmp"
    apply "$tmp"
    ;;
  *)
    die "use: $0 add <domain> | remove | show <domain>"
    ;;
esac
