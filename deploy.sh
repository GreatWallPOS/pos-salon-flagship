#!/usr/bin/env bash
# Deploy this static site to https://www.pos-salon.com/introduction
# on the prod box (same server as bsp-backend / BSP-UI).
#
# Usage: [SSH_KEY=/path/to/key.pem] ./deploy.sh <user@your-server>
# The remote user needs passwordless sudo. Safe to re-run: files are synced,
# and the nginx include is only added once (backup + nginx -t + rollback).
set -euo pipefail

HOST="${1:?usage: ./deploy.sh <ssh-host>}"
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
STAGE=/tmp/pos-salon-introduction
WEB_DIR=/var/www/pos-salon-introduction
SSH_CMD="ssh${SSH_KEY:+ -i $SSH_KEY}"

echo "==> Uploading files to $HOST:$STAGE"
rsync -az --delete -e "$SSH_CMD" \
  --exclude .git --exclude .gitignore --exclude .DS_Store \
  --exclude '*.docx' --exclude '.~lock.*' --exclude deploy.sh \
  "$SRC_DIR/" "$HOST:$STAGE/"

echo "==> Installing site and nginx config"
$SSH_CMD "$HOST" 'bash -s' <<'REMOTE'
set -euo pipefail
STAGE=/tmp/pos-salon-introduction
WEB_DIR=/var/www/pos-salon-introduction
SSH_CMD="ssh${SSH_KEY:+ -i $SSH_KEY}"
SNIPPET=/etc/nginx/snippets/pos-salon-introduction.conf
SITE=/etc/nginx/sites-enabled/default

sudo mkdir -p "$WEB_DIR"
sudo rsync -a --delete "$STAGE/" "$WEB_DIR/"
sudo chown -R root:root "$WEB_DIR"
sudo find "$WEB_DIR" -type d -exec chmod 755 {} +
sudo find "$WEB_DIR" -type f -exec chmod 644 {} +

sudo mkdir -p /etc/nginx/snippets
sudo tee "$SNIPPET" >/dev/null <<'NGINX'
# pos-salon-flagship marketing site -> /introduction
location = /introduction { return 301 /introduction/; }
location /introduction/ {
    alias /var/www/pos-salon-introduction/;
    index index.html;
    try_files $uri $uri/ /introduction/index.html;
    location ~* \.(css|js|jpg|jpeg|png|svg|webp|ico)$ {
        expires 7d;
        add_header Cache-Control "public";
    }
}
NGINX

if sudo grep -q 'pos-salon-introduction.conf' "$SITE"; then
  echo "nginx include already present"
else
  BACKUP="/etc/nginx/default.bak.$(date +%Y%m%d%H%M%S)"   # outside sites-enabled so nginx won't load it
  sudo cp "$SITE" "$BACKUP"
  echo "backed up $SITE -> $BACKUP"
  # Insert before the catch-all "location / {" inside the server block that listens on 443.
  sudo awk '
    /^[[:space:]]*server[[:space:]]*\{/ { in443=0 }
    /listen[[:space:]]+(\[::\]:)?443/   { in443=1 }
    in443 && !done && /^[[:space:]]*location[[:space:]]+\/[[:space:]]*\{/ {
      print "    include snippets/pos-salon-introduction.conf;"
      done=1
    }
    { print }
    END { if (!done) exit 3 }
  ' "$BACKUP" | sudo tee /tmp/nginx-default.new >/dev/null || { echo "could not find location / in the 443 server block; nothing changed" >&2; exit 1; }
  sudo cp /tmp/nginx-default.new "$SITE"   # cp writes through a sites-available symlink
  sudo rm -f /tmp/nginx-default.new
  if ! sudo nginx -t; then
    echo "nginx -t failed, restoring backup" >&2
    sudo cp "$BACKUP" "$SITE"
    exit 1
  fi
fi

sudo nginx -t
sudo nginx -s reload
rm -rf "$STAGE"
echo "deployed to $WEB_DIR"
REMOTE

echo "==> Done: https://www.pos-salon.com/introduction/"
