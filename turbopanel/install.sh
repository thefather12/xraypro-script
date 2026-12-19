#!/bin/bash
# TURBO PANEL — instalador propio para XRAYPRO (Ubuntu/Debian, root)
# Uso: bash install.sh [puerto]   (defecto 8081)
# No toca el bloque nginx por defecto, no mata Docker, no pide licencia, sin ionCube.
set -e
PORT="${1:-8081}"
SRC="$(cd "$(dirname "$0")" && pwd)"
DEST=/var/www/turbopanel
[ "$(id -u)" = 0 ] || { echo "Ejecuta como root"; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y nginx php-fpm php-sqlite3 curl sqlite3 cron
PHPV=$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')
SOCK="/run/php/php${PHPV}-fpm.sock"
systemctl enable --now "php${PHPV}-fpm" nginx cron

mkdir -p "$DEST/data"
cp "$SRC/index.php" "$SRC/lib.php" "$SRC/checkuser.php" "$SRC/apply-ssh.php" "$SRC/apply-xray.php" "$SRC/apply-singbox.php" "$DEST/"
# Permisos correctos DESDE la instalación (la causa del 500 en XPanel)
chown -R www-data:www-data "$DEST"
chmod 775 "$DEST/data"; chmod 644 "$DEST"/*.php
# Inicializar BD como www-data para que nunca nazca con dueño root
sudo -u www-data php -r 'require "/var/www/turbopanel/lib.php"; tp_db();'

# Bloque nginx PROPIO (no el default): si el puerto está ocupado, avisa y no rompe nada
if ss -ltn | grep -q ":${PORT} "; then
  echo "ERROR: el puerto $PORT ya está ocupado; elige otro: bash install.sh <puerto>"
  exit 1
fi
cat > /etc/nginx/sites-available/turbopanel <<EOF
server {
    listen ${PORT};
    listen [::]:${PORT};
    server_name _;
    root ${DEST};
    index index.php;
    client_max_body_size 20m;
    location / { try_files \$uri \$uri/ /index.php?\$query_string; }
    location ~ \.php\$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:${SOCK};
    }
    location ~ /(data|apply-ssh\.php|apply-xray\.php|apply-singbox\.php) { deny all; }
}
EOF
ln -sf /etc/nginx/sites-available/turbopanel /etc/nginx/sites-enabled/turbopanel
nginx -t && systemctl reload nginx

# CheckUser V2Ray puerto 89 (chip TURBO-VPN)
cat > /etc/systemd/system/turbopanel-checkuser.service <<EOF
[Unit]
Description=TURBO PANEL CheckUser 89
After=network.target
[Service]
ExecStart=/usr/bin/php -S 0.0.0.0:89 -t ${DEST} ${DEST}/checkuser.php
User=www-data
Restart=always
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now turbopanel-checkuser || echo "AVISO: puerto 89 ocupado (¿CheckUser del script?) — el panel igual funciona; decide cuál dejas."

# sing-box (motor TUIC/Hysteria2): binario oficial SagerNet, compartido con
# XRAYPRO en /usr/local/bin/sing-box. Si la descarga falla aquí, el cron
# apply-singbox.php lo reintenta solo cada minuto.
if [ ! -x /usr/local/bin/sing-box ]; then
  case "$(uname -m)" in x86_64|amd64) SB_ARCH=amd64;; aarch64|arm64) SB_ARCH=arm64;; *) SB_ARCH="";; esac
  if [ -n "$SB_ARCH" ]; then
    SB_TAG=$(curl -sI --max-time 20 https://github.com/SagerNet/sing-box/releases/latest | tr -d '\r' | awk -F/ 'tolower($0) ~ /^location:/ {print $NF}')
    [ -n "$SB_TAG" ] || SB_TAG=v1.14.10
    SB_VER=${SB_TAG#v}; SB_TMP=$(mktemp -d)
    if curl -L --fail --max-time 180 -o "$SB_TMP/sb.tar.gz" \
        "https://github.com/SagerNet/sing-box/releases/download/${SB_TAG}/sing-box-${SB_VER}-linux-${SB_ARCH}.tar.gz" \
       && tar --no-same-owner -xzf "$SB_TMP/sb.tar.gz" -C "$SB_TMP"; then
      install -m 755 "$SB_TMP/sing-box-${SB_VER}-linux-${SB_ARCH}/sing-box" /usr/local/bin/sing-box
      echo "sing-box $SB_TAG instalado (TUIC/Hysteria2)."
    else
      echo "AVISO: no pude bajar sing-box; apply-singbox.php lo reintentará por cron."
    fi
    rm -rf "$SB_TMP"
  fi
fi
mkdir -p /etc/xraypro/singbox/certs
cat > /etc/systemd/system/xraypro-singbox.service <<EOF
[Unit]
Description=TURBO PANEL sing-box (TUIC/Hysteria2)
After=network.target
[Service]
User=root
ExecStart=/usr/local/bin/sing-box run -c /etc/xraypro/singbox/panel.json
Restart=on-failure
RestartSec=3
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable xraypro-singbox >/dev/null 2>&1 || true

# Aplicar usuarios SSH cada 5 min como root (el panel web no tiene sudo)
{ echo "*/5 * * * * root /usr/bin/php ${DEST}/apply-ssh.php >/dev/null 2>&1"
  echo "* * * * * root /usr/bin/php ${DEST}/apply-xray.php >/dev/null 2>&1"
  echo "* * * * * root /usr/bin/php ${DEST}/apply-singbox.php >/dev/null 2>&1"; } > /etc/cron.d/turbopanel

if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then ufw allow "${PORT}/tcp"; ufw allow 89/tcp; fi

sleep 1
CODE=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${PORT}/login" || echo 000)
CU=$(curl -s "http://127.0.0.1:89/?uuid=prueba" || echo sin-respuesta)
IP=$(curl -s --max-time 5 https://api.ipify.org || hostname -I | awk '{print $1}')
echo "==============================================="
echo " TURBO PANEL instalado"
echo " URL: http://${IP}:${PORT}/   (prueba local /login: HTTP $CODE)"
[ "$CODE" = 200 ] || echo " AVISO: /login no dio 200; revisa nginx/PHP antes de usarlo."
echo " CheckUser 89: $CU"
echo " Primera entrada: crea tu administrador en la web."
echo "==============================================="
