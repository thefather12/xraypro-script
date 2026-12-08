#!/usr/bin/env bash
# ============================================================
#  XRAYPRO — Panel Xray 100% por terminal (sin navegador)
#  Instala el núcleo Xray, crea inbounds y usuarios UUID con
#  vencimiento, y sirve el chequeo de UUID en el puerto 89
#  (compatible con TURBO-VPN: GET /?uuid= -> {"days":N}).
#
#  Instalación (Ubuntu 20.04+ / Debian 11+, como root):
#    bash <(curl -Ls https://raw.githubusercontent.com/thefather12/xraypro-script/main/xraypro.sh)
#  Después, el menú se abre con el comando:  xraypro
# ============================================================
set -u

BASE_DIR="/etc/xraypro"
DATA_FILE="$BASE_DIR/users.json"
XRAY_BIN="/usr/local/bin/xray"
XRAY_CONF_DIR="/usr/local/etc/xray"
XRAY_CONF="$XRAY_CONF_DIR/config.json"
CHECK_PY="$BASE_DIR/check_server.py"
MENU_CMD="/usr/local/bin/xraypro"
REPO_RAW="https://raw.githubusercontent.com/thefather12/xraypro-script/main"
XRAY_RELEASES="https://github.com/XTLS/Xray-core/releases/latest/download"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'; CYAN='\033[0;36m'; PLAIN='\033[0m'

info()  { echo -e "${CYAN}[XRAYPRO]${PLAIN} $*"; }
ok()    { echo -e "${GREEN}[OK]${PLAIN} $*"; }
warn()  { echo -e "${YELLOW}[AVISO]${PLAIN} $*"; }
err()   { echo -e "${RED}[ERROR]${PLAIN} $*"; }
pause() { read -rp "Pulsa Enter para continuar..." _; }

require_root() {
    if [[ $EUID -ne 0 ]]; then
        err "Ejecuta como root (sudo -i y vuelve a correrlo)."
        exit 1
    fi
}

# ---------- datos ----------
init_data() {
    mkdir -p "$BASE_DIR" "$XRAY_CONF_DIR"
    if [[ ! -f "$DATA_FILE" ]]; then
        cat > "$DATA_FILE" <<'JSON'
{"checkPort": 89, "domain": "", "telegram": {"token": "", "chatId": ""}, "inbounds": []}
JSON
    fi
}

py() { python3 - "$@"; }

# Lee un valor del JSON de datos: py_get "clave.subclave"
py_get() {
    python3 - "$DATA_FILE" "$1" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
cur = data
for part in sys.argv[2].split("."):
    cur = cur[part]
print(cur)
PY
}

# ---------- instalación ----------
detect_arch() {
    case "$(uname -m)" in
        x86_64|amd64) echo "64" ;;
        aarch64|arm64) echo "arm64-v8a" ;;
        *) echo "" ;;
    esac
}

install_deps() {
    info "Instalando dependencias (curl, unzip, python3, jq)..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -y >/dev/null 2>&1
    apt-get install -y curl unzip python3 jq ca-certificates qrencode >/dev/null 2>&1
    ok "Dependencias listas."
}

install_xray() {
    local arch; arch="$(detect_arch)"
    if [[ -z "$arch" ]]; then err "Arquitectura no soportada: $(uname -m)"; exit 1; fi
    info "Descargando núcleo Xray ($arch)..."
    local tmp; tmp="$(mktemp -d)"
    if ! curl -Ls -o "$tmp/xray.zip" "$XRAY_RELEASES/Xray-linux-$arch.zip"; then
        err "No se pudo descargar Xray. Revisa la conexión."
        exit 1
    fi
    unzip -qo "$tmp/xray.zip" -d "$tmp"
    install -m 755 "$tmp/xray" "$XRAY_BIN"
    mkdir -p /usr/local/share/xray
    cp -f "$tmp/geoip.dat" "$tmp/geosite.dat" /usr/local/share/xray/ 2>/dev/null || true
    rm -rf "$tmp"
    ok "Xray instalado: $("$XRAY_BIN" version | head -1)"
}

write_check_server() {
    cat > "$CHECK_PY" <<'PYEOF'
#!/usr/bin/env python3
"""Chequeo de vencimiento de UUID para TURBO-VPN.
GET /?uuid=<uuid>  ->  {"found":true,"days":N,...}
N>0 activo; N<=0 vencido/deshabilitado/no encontrado.
Sin fecha de vencimiento -> 3650 (sin vencimiento)."""
import json, math, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

DATA = "/etc/xraypro/users.json"

def load():
    try:
        return json.load(open(DATA))
    except Exception:
        return {"checkPort": 89, "inbounds": []}

def status(uuid):
    data = load()
    now = time.time()
    for ib in data.get("inbounds", []):
        for c in ib.get("clients", []):
            if c.get("uuid", "").lower() == uuid.lower():
                if not c.get("enable", True):
                    return {"found": True, "days": 0, "enable": False,
                            "expiryTime": c.get("expiry", 0)}
                exp = c.get("expiry", 0)
                if not exp:
                    return {"found": True, "days": 3650, "enable": True,
                            "expiryTime": 0}
                if exp <= now:
                    return {"found": True, "days": 0, "enable": True,
                            "expiryTime": exp}
                days = int(math.ceil((exp - now) / 86400))
                return {"found": True, "days": days, "enable": True,
                        "expiryTime": exp}
    return {"found": False, "days": 0, "enable": False, "expiryTime": 0}

class H(BaseHTTPRequestHandler):
    def do_GET(self):
        q = parse_qs(urlparse(self.path).query)
        uuid = (q.get("uuid") or [""])[0]
        body = json.dumps(status(uuid)).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a):
        pass

if __name__ == "__main__":
    port = int(load().get("checkPort", 89))
    print(f"Turbo UUID check server running HTTP on :{port}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", port), H).serve_forever()
PYEOF
    chmod 755 "$CHECK_PY"
}

write_services() {
    cat > /etc/systemd/system/xray.service <<EOF
[Unit]
Description=Xray Service (XRAYPRO)
After=network.target nss-lookup.target

[Service]
User=root
ExecStart=$XRAY_BIN run -config $XRAY_CONF
Restart=on-failure
RestartPreventExitStatus=23
LimitNPROC=10000
LimitNOFILE=1000000

[Install]
WantedBy=multi-user.target
EOF
    cat > /etc/systemd/system/xraypro-check.service <<EOF
[Unit]
Description=XRAYPRO UUID expiry check (puerto 89)
After=network.target

[Service]
User=root
ExecStart=/usr/bin/python3 $CHECK_PY
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    cat > /etc/systemd/system/xraypro-expire.service <<EOF
[Unit]
Description=XRAYPRO: apaga usuarios vencidos

[Service]
Type=oneshot
ExecStart=/bin/bash $MENU_CMD expire-now
EOF
    cat > /etc/systemd/system/xraypro-expire.timer <<'EOF'
[Unit]
Description=XRAYPRO: revisión de vencimientos y GB cada 5 minutos

[Timer]
OnBootSec=5min
OnUnitActiveSec=5min

[Install]
WantedBy=timers.target
EOF
    systemctl daemon-reload
    systemctl enable xray xraypro-check xraypro-expire.timer >/dev/null 2>&1
}

open_ports() {
    local port; port="$(py_get checkPort)"
    if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
        ufw allow "$port/tcp" >/dev/null 2>&1
        python3 - "$DATA_FILE" <<'PY' | while read -r p; do ufw allow "$p/tcp" >/dev/null 2>&1; done
import json, sys
for ib in json.load(open(sys.argv[1])).get("inbounds", []):
    print(ib["port"])
PY
    fi
}

# ---------- generación de config ----------
gen_config() {
    python3 - "$DATA_FILE" "$XRAY_CONF" <<'PY'
import json, sys, time
data = json.load(open(sys.argv[1]))
now = time.time()
inbounds = []
for ib in data.get("inbounds", []):
    clients = []
    for c in ib.get("clients", []):
        if not c.get("enable", True):
            continue
        exp = c.get("expiry", 0)
        if exp and exp <= now:
            continue  # vencido: no entra a la config
        quota = c.get("quotaGB", 0)
        if quota and c.get("usedBytes", 0) >= quota * 1000000000:
            continue  # cuota de GB agotada
        if ib["protocol"] == "vmess":
            clients.append({"id": c["uuid"], "alterId": 0, "email": c["name"]})
        else:
            clients.append({"id": c["uuid"], "email": c["name"]})
    if ib["protocol"] == "vmess":
        settings = {"clients": clients}
    else:
        settings = {"clients": clients, "decryption": "none"}
    net = ib.get("network", "xhttp")
    stream = {"network": net, "security": "none"}
    if net == "xhttp":
        stream["xhttpSettings"] = {
            "host": ib.get("host", ""), "path": ib.get("path", "/"),
            "mode": ib.get("mode", "packet-up"),
            "extra": {"xmux": {"hKeepAlivePeriod": 15}},
        }
    elif net == "ws":
        stream["wsSettings"] = {"host": ib.get("host", ""), "path": ib.get("path", "/")}
    elif net == "tcp":
        stream["tcpSettings"] = {"header": {"type": "none"}}
    inbounds.append({
        "tag": ib["tag"], "listen": "0.0.0.0", "port": ib["port"],
        "protocol": ib["protocol"], "settings": settings,
        "streamSettings": stream,
        "sniffing": {"enabled": False, "destOverride": ["http", "tls"]},
    })
config = {
    "log": {"loglevel": "warning"},
    "stats": {},
    "api": {"tag": "api", "services": ["StatsService"]},
    "policy": {"levels": {"0": {"statsUserUplink": True, "statsUserDownlink": True}},
               "system": {"statsInboundUplink": True, "statsInboundDownlink": True}},
    "inbounds": inbounds + [{
        "tag": "api", "listen": "127.0.0.1", "port": 10085,
        "protocol": "dokodemo-door",
        "settings": {"address": "127.0.0.1"},
    }],
    "outbounds": [
        {"tag": "direct", "protocol": "freedom", "settings": {"domainStrategy": "UseIP"}},
        {"tag": "block", "protocol": "blackhole", "settings": {}},
    ],
    "routing": {"domainStrategy": "IPIfNonMatch", "rules": [
        {"type": "field", "inboundTag": ["api"], "outboundTag": "api"},
    ]},
}
json.dump(config, open(sys.argv[2], "w"), indent=2)
PY
}

apply_config() {
    gen_config
    if ! "$XRAY_BIN" run -test -config "$XRAY_CONF" >/dev/null 2>&1; then
        err "La configuración generada no pasó la prueba de Xray. No se aplicó."
        "$XRAY_BIN" run -test -config "$XRAY_CONF" 2>&1 | tail -5
        return 1
    fi
    systemctl restart xray
    systemctl restart xraypro-check
    open_ports
    ok "Configuración aplicada y servicios reiniciados."
}

# ---------- inbounds ----------
list_inbounds() {
    python3 - "$DATA_FILE" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
if not data["inbounds"]:
    print("  (sin inbounds todavía)")
for i, ib in enumerate(data["inbounds"], 1):
    print(f"  {i}) {ib['tag']}  {ib['protocol'].upper()} {ib['network']}  puerto {ib['port']}  host {ib.get('host','-')}  usuarios {len(ib['clients'])}")
PY
}

pick_inbound() {
    list_inbounds >&2
    read -rp "Número de inbound: " n
    local count; count="$(python3 -c "import json;print(len(json.load(open('$DATA_FILE'))['inbounds']))")"
    if ! [[ "$n" =~ ^[0-9]+$ ]] || (( n < 1 || n > count )); then
        err "Número inválido."; return 1
    fi
    echo $((n - 1))
}

create_inbound() {
    echo "Protocolo:"
    echo "  1) VMess   2) VLESS   3) Trojan"
    echo "  4) Shadowsocks   5) SOCKS   6) HTTP"
    read -rp "Elige [1]: " proto; proto="${proto:-1}"
    local protocol="vmess"
    case "$proto" in
        2) protocol="vless" ;; 3) protocol="trojan" ;;
        4) protocol="shadowsocks" ;; 5) protocol="socks" ;;
        6) protocol="http" ;; *) protocol="vmess" ;;
    esac
    local network="tcp" security="none" host="" path="/" xmode="packet-up" xpadding="default"
    if [[ "$protocol" != "shadowsocks" && "$protocol" != "socks" && "$protocol" != "http" ]]; then
        echo "Transporte:"
        echo "  1) XHTTP   2) WebSocket   3) TCP"
        echo "  4) gRPC    5) HTTPUpgrade   6) mKCP"
        read -rp "Elige [1]: " net; net="${net:-1}"
        case "$net" in
            2) network="ws" ;; 3) network="tcp" ;; 4) network="grpc" ;;
            5) network="httpupgrade" ;; 6) network="mkcp" ;; *) network="xhttp" ;;
        esac
        if [[ "$protocol" == "vless" || "$protocol" == "trojan" ]]; then
            echo "Seguridad: 1) Ninguna   2) Reality   3) TLS"
            read -rp "Elige [1]: " sec; sec="${sec:-1}"
            case "$sec" in
                2) security="reality" ;; 3) security="tls" ;; *) security="none" ;;
            esac
        elif [[ "$protocol" == "vmess" ]]; then
            echo "Seguridad: 1) Ninguna   2) TLS"
            read -rp "Elige [1]: " sec; sec="${sec:-1}"
            [[ "$sec" == "2" ]] && security="tls"
        fi
        if [[ "$network" == "xhttp" ]]; then
            echo "Mode XHTTP: 1) packet-up   2) auto   3) stream-up   4) stream-one"
            read -rp "Elige [1]: " md; md="${md:-1}"
            case "$md" in
                2) xmode="auto" ;; 3) xmode="stream-up" ;; 4) xmode="stream-one" ;; *) xmode="packet-up" ;;
            esac
            echo "Padding XHTTP: 1) Por defecto   2) Sin padding   3) Personalizado"
            read -rp "Elige [1]: " pd; pd="${pd:-1}"
            case "$pd" in
                2) xpadding="0" ;;
                3) read -rp "Rango de padding (ej. 100-1000): " xpadding; xpadding="${xpadding:-default}" ;;
                *) xpadding="default" ;;
            esac
        fi
        if [[ "$network" == "grpc" ]]; then
            read -rp "ServiceName gRPC [grpc]: " host; host="${host:-grpc}"
        elif [[ "$network" != "tcp" && "$network" != "mkcp" ]]; then
            read -rp "Host (ej. www.msftconnecttest.com): " host
            read -rp "Ruta (path) [/]: " path; path="${path:-/}"
        fi
    fi
    read -rp "Puerto [443]: " port; port="${port:-443}"
    read -rp "Nombre del inbound [${protocol}-${port}]: " tag; tag="${tag:-${protocol}-${port}}"
    local dest=""
    if [[ "$security" == "reality" ]]; then
        read -rp "Destino Reality [www.microsoft.com:443]: " dest; dest="${dest:-www.microsoft.com:443}"
    fi
    local result
    result="$(python3 - "$DATA_FILE" "$tag" "$protocol" "$network" "$port" "$host" "$path" "$security" "$dest" "$xmode" "$xpadding" <<'PY'
import json, sys, base64, os, subprocess
f, tag, protocol, network, port, host, path, security, dest, xmode, xpadding = sys.argv[1:12]
data = json.load(open(f))
if any(ib["port"] == int(port) for ib in data["inbounds"]):
    print("PUERTO_OCUPADO"); sys.exit(0)
if any(ib["tag"] == tag for ib in data["inbounds"]):
    print("NOMBRE_OCUPADO"); sys.exit(0)
ib = {"tag": tag, "protocol": protocol, "network": network,
      "port": int(port), "host": host, "path": path,
      "mode": xmode, "padding": xpadding, "clients": [], "security": security}
if protocol == "shadowsocks":
    ib["method"] = "2022-blake3-aes-128-gcm"
    ib["serverPassword"] = base64.b64encode(os.urandom(16)).decode()
if security == "reality":
    out = subprocess.run(["xray", "x25519"], capture_output=True, text=True).stdout
    priv = pub = ""
    for line in out.splitlines():
        if "PrivateKey" in line or "Private key" in line:
            priv = line.split(":", 1)[1].strip()
        if "Password" in line or "PublicKey" in line or "Public key" in line:
            pub = line.split(":", 1)[1].strip()
    ib["realityPrivateKey"] = priv
    ib["realityPublicKey"] = pub
    ib["realityShortId"] = os.urandom(4).hex()
    ib["realityDest"] = dest
elif security == "tls":
    os.makedirs("/etc/xraypro/certs", exist_ok=True)
    cn = data.get("domain") or "xraypro"
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                    "-keyout", f"/etc/xraypro/certs/{tag}.key",
                    "-out", f"/etc/xraypro/certs/{tag}.crt",
                    "-days", "3650", "-subj", f"/CN={cn}"], capture_output=True)
data["inbounds"].append(ib)
json.dump(data, open(f, "w"), indent=2)
print("OK")
PY
)"
    case "$result" in
        PUERTO_OCUPADO) err "Ese puerto ya está en uso."; return ;;
        NOMBRE_OCUPADO) err "Ese nombre ya existe."; return ;;
    esac
    ok "Inbound creado: $tag ($protocol/$network :$port seguridad $security)"
    apply_config
}

delete_inbound() {
    local idx; idx="$(pick_inbound)" || return
    read -rp "¿Borrar ese inbound y sus usuarios? (s/n): " c
    [[ "$c" == "s" ]] || return
    python3 - "$DATA_FILE" "$idx" <<'PY'
import json, sys
f, idx = sys.argv[1], int(sys.argv[2])
data = json.load(open(f)); del data["inbounds"][idx]
json.dump(data, open(f, "w"), indent=2)
PY
    apply_config
}

# ---------- usuarios ----------
gen_uuid() { cat /proc/sys/kernel/random/uuid; }

days_to_expiry() { python3 -c "import time,sys; d=int(sys.argv[1]); print(int(time.time())+d*86400 if d>0 else 0)" "$1"; }

add_user() {
    local idx; idx="$(pick_inbound)" || return
    [[ "$idx" =~ ^[0-9]+$ ]] || { err "Inbound no válido."; return; }
    read -rp "Nombre del usuario: " name
    [[ -z "$name" ]] && { err "El nombre no puede ir vacío."; return; }
    local protocol
    protocol="$(python3 -c "import json;print(json.load(open('$DATA_FILE'))['inbounds'][$idx]['protocol'])")"
    local uuid
    if [[ "$protocol" == "vmess" || "$protocol" == "vless" ]]; then
        echo "UUID: 1) Generar uno nuevo   2) Pegar uno existente"
        read -rp "Elige [1]: " opt; opt="${opt:-1}"
        if [[ "$opt" == "2" ]]; then
            read -rp "Pega el UUID: " uuid
        else
            uuid="$(gen_uuid)"
        fi
    elif [[ "$protocol" == "shadowsocks" ]]; then
        echo "Contraseña Shadowsocks: 1) Generar   2) Pegar (base64 16/32 bytes)"
        read -rp "Elige [1]: " opt; opt="${opt:-1}"
        if [[ "$opt" == "2" ]]; then
            read -rp "Pega la contraseña: " uuid
        else
            uuid="$(python3 -c "import base64,os;print(base64.b64encode(os.urandom(16)).decode())")"
        fi
    else
        echo "Contraseña: 1) Generar   2) Pegar una"
        read -rp "Elige [1]: " opt; opt="${opt:-1}"
        if [[ "$opt" == "2" ]]; then
            read -rp "Pega la contraseña: " uuid
        else
            uuid="$(gen_uuid)"
        fi
    fi
    read -rp "Días de vigencia (0 = sin vencimiento) [30]: " days; days="${days:-30}"
    read -rp "Cantidad de GB (0 = ilimitado) [0]: " gb; gb="${gb:-0}"
    local expiry; expiry="$(days_to_expiry "$days")"
    python3 - "$DATA_FILE" "$idx" "$name" "$uuid" "$expiry" "$gb" <<'PY'
import json, sys
f, idx, name, uuid, expiry, gb = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], int(sys.argv[5]), float(sys.argv[6])
data = json.load(open(f))
for ib in data["inbounds"]:
    for c in ib["clients"]:
        if c["uuid"].lower() == uuid.lower():
            print("UUID_REPETIDO"); sys.exit(0)
data["inbounds"][idx]["clients"].append(
    {"name": name, "uuid": uuid, "expiry": expiry, "enable": True,
     "quotaGB": gb, "usedBytes": 0})
json.dump(data, open(f, "w"), indent=2)
print("OK")
PY
    ok "Usuario creado: $name"
    echo -e "  Credencial: ${GREEN}$uuid${PLAIN}"
    if [[ "$days" != "0" ]]; then echo "  Vence en $days días."; else echo "  Sin vencimiento."; fi
    if [[ "$gb" != "0" ]]; then echo "  Cuota: $gb GB."; else echo "  GB ilimitados."; fi
    apply_config
    print_user_link "$idx" "$uuid"
}

list_users() {
    python3 - "$DATA_FILE" <<'PY'
import json, sys, time, math
data = json.load(open(sys.argv[1])); now = time.time()
for ib in data["inbounds"]:
    print(f"[{ib['tag']}] {ib['protocol'].upper()} :{ib['port']}")
    if not ib["clients"]:
        print("   (sin usuarios)")
    for c in ib["clients"]:
        exp = c.get("expiry", 0)
        if not exp:
            estado = "sin vencimiento"
        elif exp <= now:
            estado = "VENCIDO"
        else:
            estado = f"{int(math.ceil((exp-now)/86400))} días"
        activo = "activo" if c.get("enable", True) else "deshabilitado"
        quota = c.get("quotaGB", 0)
        usado = c.get("usedBytes", 0) / 1e9
        if quota:
            consumo = f"{usado:.2f}/{quota:g} GB"
            if usado >= quota:
                consumo += " AGOTADO"
        else:
            consumo = f"{usado:.2f} GB (ilimitado)"
        print(f"   - {c['name']}  {c['uuid']}  {estado}  {consumo}  ({activo})")
PY
}

pick_user() {
    list_users >&2
    read -rp "UUID o nombre del usuario: " q
    python3 - "$DATA_FILE" "$q" <<'PY'
import json, sys
data = json.load(open(sys.argv[1])); q = sys.argv[2].lower()
for i, ib in enumerate(data["inbounds"]):
    for j, c in enumerate(ib["clients"]):
        if c["uuid"].lower() == q or c["name"].lower() == q:
            print(f"{i} {j}"); sys.exit(0)
print("")
PY
}

renew_user() {
    local pos; pos="$(pick_user)"
    [[ -z "$pos" ]] && { err "Usuario no encontrado."; return; }
    read -rp "Días a sumar desde hoy [30]: " days; days="${days:-30}"
    python3 - "$DATA_FILE" $pos "$days" <<'PY'
import json, sys, time
f, i, j, days = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
data = json.load(open(f)); c = data["inbounds"][i]["clients"][j]
base = max(c.get("expiry", 0), int(time.time()))
c["expiry"] = base + days * 86400 if days > 0 else 0
c["enable"] = True
json.dump(data, open(f, "w"), indent=2)
PY
    ok "Usuario renovado."
    apply_config
}

toggle_user() {
    local pos; pos="$(pick_user)"
    [[ -z "$pos" ]] && { err "Usuario no encontrado."; return; }
    python3 - "$DATA_FILE" $pos <<'PY'
import json, sys
f, i, j = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
data = json.load(open(f)); c = data["inbounds"][i]["clients"][j]
c["enable"] = not c.get("enable", True)
json.dump(data, open(f, "w"), indent=2)
print("activado" if c["enable"] else "deshabilitado")
PY
    apply_config
}

delete_user() {
    local pos; pos="$(pick_user)"
    [[ -z "$pos" ]] && { err "Usuario no encontrado."; return; }
    read -rp "¿Borrar ese usuario? (s/n): " c; [[ "$c" == "s" ]] || return
    python3 - "$DATA_FILE" $pos <<'PY'
import json, sys
f, i, j = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
data = json.load(open(f)); del data["inbounds"][i]["clients"][j]
json.dump(data, open(f, "w"), indent=2)
PY
    ok "Usuario borrado."
    apply_config
}

server_address() {
    local d; d="$(py_get domain 2>/dev/null)"
    if [[ -n "$d" && "$d" != "None" ]]; then
        echo "$d"
    else
        curl -s -4 https://api.ipify.org || hostname -I | awk '{print $1}'
    fi
}

# Imprime el enlace vmess:// o vless:// de un usuario, listo
# para pegar en el GEN (el GEN lo convierte solo). También lo
# guarda en /etc/xraypro/enlaces.txt y muestra su QR.
print_user_link() {
    local idx="$1" uuid="$2"
    local addr; addr="$(server_address)"
    local link
    link="$(python3 - "$DATA_FILE" "$idx" "$uuid" "$addr" <<'PY'
import json, sys, base64
f, idx, uuid, addr = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
data = json.load(open(f)); ib = data["inbounds"][idx]
c = next(x for x in ib["clients"] if x["uuid"].lower() == uuid.lower())
proto = ib["protocol"]; net = ib.get("network", "xhttp")
sec = ib.get("security", "none"); host = ib.get("host", ""); path = ib.get("path", "/")
if proto == "vmess":
    v = {"v": "2", "ps": c["name"], "add": addr, "port": str(ib["port"]),
         "id": c["uuid"], "aid": "0", "scy": "auto", "net": net,
         "type": "none", "host": host, "path": path,
         "tls": "tls" if sec == "tls" else "", "sni": addr if sec == "tls" else ""}
    print("vmess://" + base64.b64encode(json.dumps(v).encode()).decode())
elif proto in ("vless", "trojan"):
    q = f"type={net}&host={host}&path={path}"
    if proto == "vless":
        q = "encryption=none&" + q
    if sec == "reality":
        dest = ib.get("realityDest", "www.microsoft.com:443")
        q += (f"&security=reality&sni={dest.rsplit(':',1)[0]}&fp=chrome"
              f"&pbk={ib.get('realityPublicKey','')}&sid={ib.get('realityShortId','')}")
        if proto == "vless" and net == "tcp":
            q += "&flow=xtls-rprx-vision"
    elif sec == "tls":
        q += f"&security=tls&sni={addr}"
    print(f"{proto}://{c['uuid']}@{addr}:{ib['port']}?{q}#{c['name']}")
elif proto == "shadowsocks":
    userinfo = base64.urlsafe_b64encode(
        f"{ib.get('method','2022-blake3-aes-128-gcm')}:{ib.get('serverPassword','')}:{c['uuid']}".encode()
    ).decode().rstrip("=")
    print(f"ss://{userinfo}@{addr}:{ib['port']}#{c['name']}")
else:
    print(f"{proto.upper()} {addr}:{ib['port']} usuario {c['name']} contraseña {c['uuid']}")
PY
)"
    echo
    echo -e "${GREEN}Enlace / datos de conexión:${PLAIN}"
    echo "$link"
    echo
    echo "Chequeo de vencimiento (CheckUser en el GEN): $addr:$(py_get checkPort)"
    mkdir -p "$BASE_DIR"
    echo "$link" >> "$BASE_DIR/enlaces.txt"
    if command -v qrencode >/dev/null 2>&1; then
        echo "QR del enlace:"
        qrencode -t ANSIUTF8 "$link" 2>/dev/null || true
    fi
}

show_link() {
    local pos; pos="$(pick_user)"
    [[ -z "$pos" ]] && { err "Usuario no encontrado."; return; }
    local idx j
    read -r idx j <<< "$pos"
    local uuid
    uuid="$(python3 -c "import json;d=json.load(open('$DATA_FILE'));print(d['inbounds'][$idx]['clients'][$j]['uuid'])")"
    print_user_link "$idx" "$uuid"
}

change_gb() {
    local pos; pos="$(pick_user)"
    [[ -z "$pos" ]] && { err "Usuario no encontrado."; return; }
    read -rp "Nueva cantidad de GB (0 = ilimitado): " gb
    read -rp "¿Reiniciar su consumo a 0? (s/n) [s]: " r; r="${r:-s}"
    python3 - "$DATA_FILE" $pos "$gb" "$r" <<'PY'
import json, sys
f, i, j, gb, r = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), float(sys.argv[4]), sys.argv[5]
data = json.load(open(f)); c = data["inbounds"][i]["clients"][j]
c["quotaGB"] = gb
if r == "s":
    c["usedBytes"] = 0
c["enable"] = True
json.dump(data, open(f, "w"), indent=2)
PY
    ok "GB actualizados."
    apply_config
}

set_domain() {
    echo "Dominio actual: $(py_get domain)"
    read -rp "Dominio del servidor (vacío = usar la IP): " d
    python3 - "$DATA_FILE" "$d" <<'PY'
import json, sys
f = sys.argv[1]; data = json.load(open(f))
data["domain"] = sys.argv[2]; json.dump(data, open(f, "w"), indent=2)
PY
    ok "Dominio guardado. Los enlaces nuevos lo usarán."
}

# ---------- consumo GB y avisos ----------
# Suma el tráfico de Xray (statsquery con reset) a usedBytes.
collect_usage() {
    local stats
    stats="$("$XRAY_BIN" api statsquery --server=127.0.0.1:10085 -reset 2>/dev/null)" || return 0
    [[ -z "$stats" ]] && return 0
    echo "$stats" > /tmp/xraypro_stats.json
    python3 - "$DATA_FILE" <<'PY'
import json, sys
f = sys.argv[1]
try:
    stats = json.load(open("/tmp/xraypro_stats.json"))
except Exception:
    sys.exit(0)
data = json.load(open(f))
usage = {}
for s in stats.get("stat", []):
    name = s.get("name", "")
    parts = name.split(">>>")
    if len(parts) == 4 and parts[0] == "user":
        usage[parts[1]] = usage.get(parts[1], 0) + int(s.get("value", 0))
for ib in data["inbounds"]:
    for c in ib["clients"]:
        if c["name"] in usage:
            c["usedBytes"] = c.get("usedBytes", 0) + usage[c["name"]]
json.dump(data, open(f, "w"), indent=2)
PY
}

telegram_send() {
    local token chat
    token="$(python3 -c "import json;print(json.load(open('$DATA_FILE')).get('telegram',{}).get('token',''))" 2>/dev/null)"
    chat="$(python3 -c "import json;print(json.load(open('$DATA_FILE')).get('telegram',{}).get('chatId',''))" 2>/dev/null)"
    [[ -z "$token" || -z "$chat" ]] && return 0
    curl -s -X POST "https://api.telegram.org/bot$token/sendMessage"         -d chat_id="$chat" --data-urlencode text="$1" >/dev/null 2>&1 || true
}

expire_now() {
    ssh_expire_check 2>/dev/null || true
    # Lo corre el timer cada 5 minutos: acumula el consumo de
    # GB, regenera la config sin vencidos ni agotados, avisa
    # por Telegram y reinicia Xray solo si algo cambió.
    collect_usage
    local before after avisos
    before="$(md5sum "$XRAY_CONF" 2>/dev/null | awk '{print $1}')"
    avisos="$(python3 - "$DATA_FILE" <<'PY'
import json, sys, time
data = json.load(open(sys.argv[1])); now = time.time()
msgs = []
for ib in data["inbounds"]:
    for c in ib["clients"]:
        exp = c.get("expiry", 0)
        if exp and exp <= now and not c.get("notifiedExpired"):
            msgs.append(f"⏰ Usuario vencido: {c['name']}")
            c["notifiedExpired"] = True
        quota = c.get("quotaGB", 0)
        if quota and c.get("usedBytes", 0) >= quota * 1e9 and not c.get("notifiedQuota"):
            msgs.append(f"📶 GB agotados: {c['name']} ({quota:g} GB)")
            c["notifiedQuota"] = True
        if exp and exp > now:
            c["notifiedExpired"] = False
        if not quota or c.get("usedBytes", 0) < quota * 1e9:
            c["notifiedQuota"] = False
json.dump(data, open(sys.argv[1], "w"), indent=2)
print("\n".join(msgs))
PY
)"
    gen_config
    after="$(md5sum "$XRAY_CONF" | awk '{print $1}')"
    if [[ "$before" != "$after" ]]; then
        systemctl restart xray
    fi
    if [[ -n "$avisos" ]]; then
        telegram_send "$avisos"
    fi
}


# ---------- bot de Telegram ----------
write_bot() {
    cat > "$BASE_DIR/bot.py" <<'PYEOF'
#!/usr/bin/env python3
"""Bot de Telegram de XRAYPRO v2: menú con botones.
Crear/renovar/borrar usuarios, enlaces, inbounds, estado,
reiniciar Xray y avisos (80/90% GB, vencimiento en 3 días).
Solo responde al chat configurado en users.json."""
import base64, json, math, os, subprocess, time, uuid as uuidlib
import urllib.request, urllib.parse

DATA = "/etc/xraypro/users.json"
XRAY_CONF = "/usr/local/etc/xray/config.json"

def load():
    try:
        return json.load(open(DATA))
    except Exception:
        return {"checkPort": 89, "domain": "", "telegram": {}, "inbounds": []}

def save(data):
    json.dump(data, open(DATA, "w"), indent=2)

def api(token, method, params=None):
    url = f"https://api.telegram.org/bot{token}/{method}"
    data = urllib.parse.urlencode(params or {}).encode()
    try:
        with urllib.request.urlopen(url, data=data, timeout=35) as r:
            return json.load(r)
    except Exception:
        return {}

def send(token, chat, text, buttons=None):
    p = {"chat_id": chat, "text": text}
    if buttons:
        p["reply_markup"] = json.dumps({"inline_keyboard": buttons})
    return api(token, "sendMessage", p)

def btn(text, data):
    return {"text": text, "callback_data": data}

def gen_config(data):
    now = time.time()
    inbounds = []
    for ib in data.get("inbounds", []):
        if not ib.get("enable", True):
            continue
        proto = ib["protocol"]
        clients = []
        for c in ib.get("clients", []):
            if not c.get("enable", True):
                continue
            exp = c.get("expiry", 0)
            if exp and exp <= now:
                continue
            quota = c.get("quotaGB", 0)
            if quota and c.get("usedBytes", 0) >= quota * 1000000000:
                continue
            cred = c["uuid"]
            if proto == "vmess":
                clients.append({"id": cred, "alterId": 0, "email": c["name"]})
            elif proto == "vless":
                cl = {"id": cred, "email": c["name"]}
                if ib.get("security") == "reality" and ib.get("network") == "tcp":
                    cl["flow"] = "xtls-rprx-vision"
                clients.append(cl)
            elif proto == "trojan":
                clients.append({"password": cred, "email": c["name"]})
            elif proto == "shadowsocks":
                clients.append({"password": cred, "email": c["name"]})
            elif proto in ("socks", "http"):
                clients.append({"user": c["name"], "pass": cred})
        if proto == "vmess":
            settings = {"clients": clients}
        elif proto == "vless":
            settings = {"clients": clients, "decryption": "none"}
        elif proto == "trojan":
            settings = {"clients": clients}
        elif proto == "shadowsocks":
            settings = {"method": ib.get("method", "2022-blake3-aes-128-gcm"),
                        "password": ib.get("serverPassword", ""),
                        "network": "tcp,udp", "clients": clients}
        elif proto == "socks":
            settings = {"auth": "password", "accounts": clients, "udp": True}
        elif proto == "http":
            settings = {"accounts": clients}
        else:
            settings = {"clients": clients}
        entry = {"tag": ib["tag"], "listen": "0.0.0.0", "port": ib["port"],
                 "protocol": proto, "settings": settings,
                 "sniffing": {"enabled": False, "destOverride": ["http", "tls"]}}
        if proto not in ("shadowsocks", "socks", "http"):
            net = ib.get("network", "xhttp")
            sec = ib.get("security", "none")
            stream = {"network": net, "security": sec}
            if net == "xhttp":
                extra = {"xmux": {"hKeepAlivePeriod": 15}}
                pad = ib.get("padding", "")
                if pad and pad != "default":
                    extra["xPaddingBytes"] = pad
                stream["xhttpSettings"] = {"host": ib.get("host", ""), "path": ib.get("path", "/"),
                                           "mode": ib.get("mode", "packet-up"),
                                           "extra": extra}
            elif net == "ws":
                stream["wsSettings"] = {"host": ib.get("host", ""), "path": ib.get("path", "/")}
            elif net == "tcp":
                stream["tcpSettings"] = {"header": {"type": "none"}}
            elif net == "grpc":
                stream["grpcSettings"] = {"serviceName": ib.get("host", "") or "grpc"}
            elif net == "httpupgrade":
                stream["httpupgradeSettings"] = {"host": ib.get("host", ""), "path": ib.get("path", "/")}
            elif net == "mkcp":
                stream["kcpSettings"] = {"header": {"type": "none"}}
            if sec == "reality":
                dest = ib.get("realityDest", "www.microsoft.com:443")
                stream["realitySettings"] = {
                    "show": False, "dest": dest, "xver": 0,
                    "serverNames": [dest.rsplit(":", 1)[0]],
                    "privateKey": ib.get("realityPrivateKey", ""),
                    "shortIds": [ib.get("realityShortId", "")]}
            elif sec == "tls":
                stream["tlsSettings"] = {"certificates": [{
                    "certificateFile": f"/etc/xraypro/certs/{ib['tag']}.crt",
                    "keyFile": f"/etc/xraypro/certs/{ib['tag']}.key"}]}
            entry["streamSettings"] = stream
        inbounds.append(entry)
    config = {"log": {"loglevel": "warning"}, "stats": {},
              "api": {"tag": "api", "services": ["StatsService"]},
              "policy": {"levels": {"0": {"statsUserUplink": True, "statsUserDownlink": True}},
                         "system": {"statsInboundUplink": True, "statsInboundDownlink": True}},
              "inbounds": inbounds + [{"tag": "api", "listen": "127.0.0.1", "port": 10085,
                                       "protocol": "dokodemo-door",
                                       "settings": {"address": "127.0.0.1"}}],
              "outbounds": [{"tag": "direct", "protocol": "freedom", "settings": {"domainStrategy": "UseIP"}},
                            {"tag": "block", "protocol": "blackhole", "settings": {}}],
              "routing": {"domainStrategy": "IPIfNonMatch", "rules": [
                  {"type": "field", "inboundTag": ["api"], "outboundTag": "api"}]}}
    json.dump(config, open(XRAY_CONF, "w"), indent=2)

def apply(data):
    save(data)
    gen_config(data)
    subprocess.run(["systemctl", "restart", "xray"], capture_output=True)

def server_addr(data):
    if data.get("domain"):
        return data["domain"]
    try:
        with urllib.request.urlopen("https://api.ipify.org", timeout=5) as r:
            return r.read().decode().strip()
    except Exception:
        return "TU-IP"

def user_link(data, ib, c):
    addr = server_addr(data)
    proto = ib["protocol"]
    net = ib.get("network", "xhttp")
    sec = ib.get("security", "none")
    host = ib.get("host", "")
    path = ib.get("path", "/")
    if proto == "vmess":
        v = {"v": "2", "ps": c["name"], "add": addr, "port": str(ib["port"]),
             "id": c["uuid"], "aid": "0", "scy": "auto", "net": net,
             "type": "none", "host": host, "path": path,
             "tls": "tls" if sec == "tls" else "", "sni": addr if sec == "tls" else ""}
        return "vmess://" + base64.b64encode(json.dumps(v).encode()).decode()
    if proto == "vless":
        q = f"encryption=none&type={net}&host={host}&path={path}"
        if sec == "reality":
            dest = ib.get("realityDest", "www.microsoft.com:443")
            q += (f"&security=reality&sni={dest.rsplit(':',1)[0]}&fp=chrome"
                  f"&pbk={ib.get('realityPublicKey','')}&sid={ib.get('realityShortId','')}")
            if net == "tcp":
                q += "&flow=xtls-rprx-vision"
        elif sec == "tls":
            q += f"&security=tls&sni={addr}"
        return f"vless://{c['uuid']}@{addr}:{ib['port']}?{q}#{c['name']}"
    if proto == "trojan":
        q = f"type={net}&host={host}&path={path}"
        if sec == "reality":
            dest = ib.get("realityDest", "www.microsoft.com:443")
            q += (f"&security=reality&sni={dest.rsplit(':',1)[0]}&fp=chrome"
                  f"&pbk={ib.get('realityPublicKey','')}&sid={ib.get('realityShortId','')}")
        elif sec == "tls":
            q += f"&security=tls&sni={addr}"
        return f"trojan://{c['uuid']}@{addr}:{ib['port']}?{q}#{c['name']}"
    if proto == "shadowsocks":
        userinfo = base64.urlsafe_b64encode(
            f"{ib.get('method','2022-blake3-aes-128-gcm')}:{ib.get('serverPassword','')}:{c['uuid']}".encode()
        ).decode().rstrip("=")
        return f"ss://{userinfo}@{addr}:{ib['port']}#{c['name']}"
    if proto in ("socks", "http"):
        return (f"{proto.upper()} {addr}:{ib['port']}\n"
                f"Usuario: {c['name']}\nContraseña: {c['uuid']}")
    return ""

def user_info(c):
    now = time.time()
    exp = c.get("expiry", 0)
    dias = "sin vencimiento" if not exp else ("VENCIDO" if exp <= now else f"{int(math.ceil((exp-now)/86400))} días")
    quota = c.get("quotaGB", 0)
    usado = c.get("usedBytes", 0) / 1e9
    gb = f"{usado:.2f}/{quota:g} GB" if quota else f"{usado:.2f} GB (ilimitado)"
    estado = "activo" if c.get("enable", True) else "deshabilitado"
    return f"{c['name']}\n⏳ {dias} · 📶 {gb} · {estado}\nUUID: {c['uuid']}"

def main_menu():
    return [[btn("📊 Estado", "estado"), btn("👥 Usuarios", "usuarios")],
            [btn("➕ Crear usuario", "crear_usuario"), btn("🔌 Inbounds", "inbounds")],
            [btn("🔐 SSH", "ssh_menu"), btn("🔄 Reiniciar Xray", "reiniciar")],
            [btn("📈 Consumo total", "consumo")]]

def estado_text(data):
    total = sum(len(ib["clients"]) for ib in data.get("inbounds", []))
    usado = sum(c.get("usedBytes", 0) for ib in data.get("inbounds", []) for c in ib["clients"]) / 1e9
    lines = ["🟢 XRAYPRO activo", f"Inbounds: {len(data.get('inbounds', []))}",
             f"Usuarios: {total}", f"Consumo total: {usado:.2f} GB",
             f"Chequeo UUID: puerto {data.get('checkPort', 89)}"]
    for ib in data.get("inbounds", []):
        lines.append(f"• {ib['tag']} {ib['protocol'].upper()} :{ib['port']} ({len(ib['clients'])} usuarios)")
    return "\n".join(lines)


# ---------- SSH ----------
SSH_UNITS = {"openssh": "ssh", "dropbear": "dropbear", "stunnel": "stunnel4",
             "sslh": "sslh", "ws": "xraypro-ws", "wss": "stunnel4", "udpgw": "xraypro-udpgw",
             "slowdns": "xraypro-slowdns", "bhttp": "xraypro-bhttp"}

def ssh_puertos(svc, nombre):
    s = svc.get(nombre, {})
    return ",".join(str(p) for p in s.get("ports", [s.get("port", "-")]))

def ssh_users(data):
    return data.setdefault("ssh", {}).setdefault("users", [])

def ssh_info(u):
    now = time.time()
    exp = u.get("expiry", 0)
    dias = "sin vencimiento" if not exp else ("VENCIDO" if exp <= now else f"{int(math.ceil((exp-now)/86400))} días")
    estado = "activo" if u.get("enable", True) else "bloqueado"
    return f"{u['name']}\n⏳ {dias} · conexiones máx {u.get('maxConn', 1)} · {estado}"

def ssh_estado_text(data):
    svc = data.get("ssh", {}).get("services", {})
    lines = ["🔐 SSH / túneles"]
    for nombre, unit in SSH_UNITS.items():
        r = subprocess.run(["systemctl", "is-active", unit], capture_output=True, text=True)
        estado = "activo" if r.stdout.strip() == "active" else "apagado"
        lines.append(f"• {nombre}: puertos {ssh_puertos(svc, nombre)} ({estado})")
    lines.append(f"Usuarios SSH: {len(ssh_users(data))}")
    return "\n".join(lines)

def ssh_sys(nombre, *args):
    return subprocess.run([nombre, *args], capture_output=True)

states = {}

def handle_callback(token, chat, data_cb, data):
    parts = data_cb.split(":")
    act = parts[0]
    if act == "menu":
        send(token, chat, "Menú XRAYPRO:", main_menu())
    elif act == "estado":
        send(token, chat, estado_text(data), main_menu())
    elif act == "consumo":
        send(token, chat, estado_text(data), main_menu())
    elif act == "reiniciar":
        subprocess.run(["systemctl", "restart", "xray"], capture_output=True)
        send(token, chat, "🔄 Xray reiniciado.", main_menu())
    elif act == "usuarios":
        rows = []
        for i, ib in enumerate(data["inbounds"]):
            for j, c in enumerate(ib["clients"]):
                rows.append([btn(f"{c['name']} ({ib['tag']})", f"u:{i}:{j}")])
        rows.append([btn("➕ Crear usuario", "crear_usuario"), btn("⬅ Menú", "menu")])
        send(token, chat, "Toca un usuario:" if rows else "Sin usuarios todavía.", rows)
    elif act == "u":
        i, j = int(parts[1]), int(parts[2])
        c = data["inbounds"][i]["clients"][j]
        rows = [[btn("🔗 Enlace", f"link:{i}:{j}"), btn("➕30 días", f"renovar:{i}:{j}")],
                [btn("📶 Cambiar GB", f"gb:{i}:{j}"), btn("⏯ Activar/Desactivar", f"toggle:{i}:{j}")],
                [btn("🗑 Borrar", f"borrar:{i}:{j}"), btn("⬅ Usuarios", "usuarios")]]
        send(token, chat, user_info(c), rows)
    elif act == "link":
        i, j = int(parts[1]), int(parts[2])
        ib = data["inbounds"][i]; c = ib["clients"][j]
        send(token, chat, f"Enlace de {c['name']} para el GEN:\n\n{user_link(data, ib, c)}", main_menu())
    elif act == "renovar":
        i, j = int(parts[1]), int(parts[2])
        c = data["inbounds"][i]["clients"][j]
        base = max(c.get("expiry", 0), int(time.time()))
        c["expiry"] = base + 30 * 86400
        c["enable"] = True
        apply(data)
        send(token, chat, f"✅ {c['name']} renovado +30 días.", main_menu())
    elif act == "toggle":
        i, j = int(parts[1]), int(parts[2])
        c = data["inbounds"][i]["clients"][j]
        c["enable"] = not c.get("enable", True)
        apply(data)
        send(token, chat, f"{c['name']}: {'activado' if c['enable'] else 'deshabilitado'}.", main_menu())
    elif act == "borrar":
        i, j = int(parts[1]), int(parts[2])
        c = data["inbounds"][i]["clients"][j]
        send(token, chat, f"¿Borrar a {c['name']}?",
             [[btn("✅ Sí, borrar", f"borrar_ok:{i}:{j}"), btn("❌ No", "usuarios")]])
    elif act == "borrar_ok":
        i, j = int(parts[1]), int(parts[2])
        c = data["inbounds"][i]["clients"].pop(j)
        apply(data)
        send(token, chat, f"🗑 {c['name']} borrado.", main_menu())
    elif act == "gb":
        i, j = int(parts[1]), int(parts[2])
        states[chat] = {"flow": "gb", "i": i, "j": j}
        send(token, chat, "Escribe la nueva cantidad de GB (0 = ilimitado):")
    elif act == "crear_usuario":
        if not data["inbounds"]:
            send(token, chat, "Primero crea un inbound.", main_menu())
            return
        rows = [[btn(ib["tag"], f"cu_ib:{i}")] for i, ib in enumerate(data["inbounds"])]
        send(token, chat, "¿En qué inbound?", rows)
    elif act == "cu_ib":
        states[chat] = {"flow": "crear_usuario", "i": int(parts[1]), "step": "nombre"}
        send(token, chat, "Nombre del usuario:")

    elif act == "cu_uuid_gen":
        proto = data["inbounds"][states[chat]["i"]]["protocol"]
        if proto == "shadowsocks":
            finish_create_user(token, chat, data, base64.b64encode(os.urandom(16)).decode())
        else:
            finish_create_user(token, chat, data, str(uuidlib.uuid4()))
    elif act == "cu_uuid_paste":
        states[chat]["step"] = "uuid"
        proto = data["inbounds"][states[chat]["i"]]["protocol"]
        if proto in ("vmess", "vless"):
            send(token, chat, "Pega el UUID de la app (el de la tarjeta UUID V2RAY):")
        else:
            send(token, chat, "Pega la contraseña:")

    elif act == "ssh_menu":
        rows = [[btn("👥 Usuarios SSH", "ssh_usuarios"), btn("➕ Crear usuario SSH", "ssh_crear")],
                [btn("📊 Estado SSH", "ssh_estado"), btn("🔌 Servicios", "ssh_servicios")],
                [btn("⬅ Menú", "menu")]]
        send(token, chat, "🔐 SSH / túneles:", rows)
    elif act == "ssh_estado":
        send(token, chat, ssh_estado_text(data), main_menu())
    elif act == "ssh_servicios":
        svc = data.get("ssh", {}).get("services", {})
        rows = []
        for nombre, unit in SSH_UNITS.items():
            r = subprocess.run(["systemctl", "is-active", unit], capture_output=True, text=True)
            icono = "🟢" if r.stdout.strip() == "active" else "🔴"
            rows.append([btn(f"{icono} {nombre} :{ssh_puertos(svc, nombre)}", f"ssh_svc:{nombre}")])
        rows.append([btn("⬅ SSH", "ssh_menu")])
        send(token, chat, "Toca un servicio para encenderlo/apagarlo (la configuración de puertos se hace en el menú SSH de la terminal):", rows)
    elif act == "ssh_svc":
        nombre = parts[1]
        unit = SSH_UNITS[nombre]
        r = subprocess.run(["systemctl", "is-active", unit], capture_output=True, text=True)
        if r.stdout.strip() == "active":
            subprocess.run(["systemctl", "stop", unit], capture_output=True)
            send(token, chat, f"🔴 {nombre} apagado.", main_menu())
        else:
            subprocess.run(["systemctl", "start", unit], capture_output=True)
            send(token, chat, f"🟢 {nombre} encendido (si no arranca, configúralo primero en el menú SSH de la terminal).", main_menu())
    elif act == "ssh_usuarios":
        rows = [[btn(u["name"], f"sshu:{i}")] for i, u in enumerate(ssh_users(data))]
        rows.append([btn("➕ Crear usuario SSH", "ssh_crear"), btn("⬅ SSH", "ssh_menu")])
        send(token, chat, "Usuarios SSH:", rows)
    elif act == "sshu":
        i = int(parts[1])
        u = ssh_users(data)[i]
        rows = [[btn("➕30 días", f"ssh_renovar:{i}"), btn("🔑 Contraseña", f"ssh_pass:{i}")],
                [btn("⏯ Bloquear/Desbloquear", f"ssh_toggle:{i}")],
                [btn("🗑 Borrar", f"ssh_borrar:{i}"), btn("⬅ Usuarios SSH", "ssh_usuarios")]]
        send(token, chat, ssh_info(u), rows)
    elif act == "ssh_renovar":
        i = int(parts[1])
        u = ssh_users(data)[i]
        u["expiry"] = max(u.get("expiry", 0), int(time.time())) + 30 * 86400
        u["enable"] = True
        save(data)
        ssh_sys("usermod", "-U", u["name"])
        send(token, chat, f"✅ {u['name']} renovado +30 días.", main_menu())
    elif act == "ssh_toggle":
        i = int(parts[1])
        u = ssh_users(data)[i]
        u["enable"] = not u.get("enable", True)
        save(data)
        if u["enable"]:
            ssh_sys("usermod", "-U", u["name"])
        else:
            ssh_sys("usermod", "-L", u["name"])
            ssh_sys("pkill", "-u", u["name"])
        send(token, chat, f"{u['name']}: {'activo' if u['enable'] else 'bloqueado'}.", main_menu())
    elif act == "ssh_borrar":
        i = int(parts[1])
        u = ssh_users(data)[i]
        send(token, chat, f"¿Borrar el usuario SSH {u['name']}?",
             [[btn("✅ Sí, borrar", f"ssh_borrar_ok:{i}"), btn("❌ No", "ssh_usuarios")]])
    elif act == "ssh_borrar_ok":
        i = int(parts[1])
        u = ssh_users(data).pop(i)
        save(data)
        ssh_sys("pkill", "-u", u["name"])
        ssh_sys("userdel", "-r", u["name"])
        send(token, chat, f"🗑 {u['name']} borrado.", main_menu())
    elif act == "ssh_pass":
        states[chat] = {"flow": "ssh_pass", "i": int(parts[1])}
        send(token, chat, "Nueva contraseña:",
             [[btn("🎲 Generar", "ssh_pass_gen")]])
    elif act == "ssh_pass_gen":
        import secrets, string
        i = states[chat]["i"]
        u = ssh_users(data)[i]
        nueva = "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(10))
        subprocess.run(["chpasswd"], input=f"{u['name']}:{nueva}", text=True, capture_output=True)
        states.pop(chat, None)
        send(token, chat, f"🔑 {u['name']}: {nueva}", main_menu())
    elif act == "ssh_crear":
        states[chat] = {"flow": "ssh_crear", "step": "nombre"}
        send(token, chat, "Nombre de usuario SSH (minúsculas):")

    elif act == "ssh_crear_gen":
        import secrets, string
        states[chat]["pass"] = "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(10))
        states[chat]["step"] = "dias"
        send(token, chat, "Días de vigencia (0 = sin vencimiento):")
    elif act == "inbounds":
        rows = [[btn(f"{ib['tag']} :{ib['port']}", f"ib:{i}")] for i, ib in enumerate(data["inbounds"])]
        rows.append([btn("➕ Crear inbound", "crear_inbound"), btn("⬅ Menú", "menu")])
        txt = "\n".join(f"• {ib['tag']} {ib['protocol'].upper()} {ib['network']} :{ib['port']} ({len(ib['clients'])} usuarios)" for ib in data["inbounds"]) or "Sin inbounds."
        send(token, chat, txt, rows)
    elif act == "ib":
        i = int(parts[1])
        ib = data["inbounds"][i]
        estado_ib = "activo" if ib.get("enable", True) else "PAUSADO"
        rows = [[btn("✏️ Nombre", f"ib_nombre:{i}"), btn("🔢 Puerto", f"ib_puerto:{i}")],
                [btn("🌐 Host", f"ib_host:{i}"), btn("⏯ Pausar/Activar", f"ib_pausa:{i}")],
                [btn("🗑 Borrar inbound", f"ib_borrar:{i}")], [btn("⬅ Inbounds", "inbounds")]]
        send(token, chat, f"{ib['tag']} ({estado_ib})\n{ib['protocol'].upper()} {ib['network'].upper()} :{ib['port']}\nHost: {ib.get('host','') or '-'}\nUsuarios: {len(ib['clients'])}", rows)
    elif act == "ib_pausa":
        i = int(parts[1])
        ib = data["inbounds"][i]
        ib["enable"] = not ib.get("enable", True)
        apply(data)
        send(token, chat, f"{ib['tag']}: {'activado' if ib['enable'] else 'pausado (no acepta conexiones)'}.", main_menu())
    elif act == "ib_nombre":
        states[chat] = {"flow": "ib_edit", "i": int(parts[1]), "campo": "nombre"}
        send(token, chat, "Nuevo nombre del inbound:")
    elif act == "ib_puerto":
        states[chat] = {"flow": "ib_edit", "i": int(parts[1]), "campo": "puerto"}
        send(token, chat, "Nuevo puerto:")
    elif act == "ib_host":
        states[chat] = {"flow": "ib_edit", "i": int(parts[1]), "campo": "host"}
        send(token, chat, "Nuevo host:")
    elif act == "ib_borrar":
        i = int(parts[1])
        ib = data["inbounds"][i]
        aviso = f" Se borrarán también sus {len(ib['clients'])} usuario(s)." if ib["clients"] else ""
        send(token, chat, f"¿Borrar el inbound {ib['tag']}?{aviso}",
             [[btn("✅ Sí, borrar", f"ib_borrar_ok:{i}"), btn("❌ No", "inbounds")]])
    elif act == "ib_borrar_ok":
        i = int(parts[1])
        ib = data["inbounds"].pop(i)
        apply(data)
        send(token, chat, f"🗑 Inbound {ib['tag']} borrado.", main_menu())
    elif act == "crear_inbound":
        send(token, chat, "Protocolo:",
             [[btn("VMess", "ci_proto:vmess"), btn("VLESS", "ci_proto:vless"), btn("Trojan", "ci_proto:trojan")],
              [btn("Shadowsocks", "ci_proto:shadowsocks"), btn("SOCKS", "ci_proto:socks"), btn("HTTP", "ci_proto:http")]])
    elif act == "ci_proto":
        states[chat] = {"flow": "crear_inbound", "protocol": parts[1], "security": "none", "step": "red"}
        if parts[1] in ("shadowsocks", "socks", "http"):
            states[chat]["network"] = "tcp"
            states[chat]["step"] = "nombre"
            send(token, chat, "Nombre del inbound (ej. USA-1):")
        else:
            send(token, chat, "¿Qué red (transporte)?",
                 [[btn("XHTTP", "ci_net:xhttp"), btn("WS", "ci_net:ws"), btn("TCP", "ci_net:tcp")],
                  [btn("gRPC", "ci_net:grpc"), btn("HTTPUpgrade", "ci_net:httpupgrade"), btn("mKCP", "ci_net:mkcp")]])
    elif act == "ci_net":
        states[chat]["network"] = parts[1]
        if parts[1] == "xhttp":
            send(token, chat, "Mode de XHTTP:",
                 [[btn("packet-up", "ci_mode:packet-up"), btn("auto", "ci_mode:auto")],
                  [btn("stream-up", "ci_mode:stream-up"), btn("stream-one", "ci_mode:stream-one")]])
            return
        proto = states[chat]["protocol"]
        if proto in ("vless", "trojan"):
            send(token, chat, "Seguridad:",
                 [[btn("Ninguna", "ci_sec:none"), btn("Reality", "ci_sec:reality"), btn("TLS", "ci_sec:tls")]])
        elif proto == "vmess":
            send(token, chat, "Seguridad:",
                 [[btn("Ninguna", "ci_sec:none"), btn("TLS", "ci_sec:tls")]])
        else:
            states[chat]["step"] = "nombre"
            send(token, chat, "Nombre del inbound (ej. USA-1):")
    elif act == "ci_mode":
        states[chat]["mode"] = parts[1]
        send(token, chat, "Padding (relleno que disfraza el tamaño de los paquetes):",
             [[btn("Por defecto", "ci_pad:default"), btn("Sin padding", "ci_pad:0")],
              [btn("Personalizado", "ci_pad:custom")]])
    elif act == "ci_pad":
        if parts[1] == "custom":
            states[chat]["step"] = "padding"
            send(token, chat, "Rango de padding (ej. 100-1000):")
            return
        states[chat]["padding"] = parts[1]
        proto = states[chat]["protocol"]
        if proto in ("vless", "trojan"):
            send(token, chat, "Seguridad:",
                 [[btn("Ninguna", "ci_sec:none"), btn("Reality", "ci_sec:reality"), btn("TLS", "ci_sec:tls")]])
        elif proto == "vmess":
            send(token, chat, "Seguridad:",
                 [[btn("Ninguna", "ci_sec:none"), btn("TLS", "ci_sec:tls")]])
        else:
            states[chat]["step"] = "nombre"
            send(token, chat, "Nombre del inbound (ej. USA-1):")
    elif act == "ci_sec":
        states[chat]["security"] = parts[1]
        if parts[1] == "reality":
            states[chat]["step"] = "dest"
            send(token, chat, "Destino Reality (Enter = www.microsoft.com:443). Escribe el destino o escribe ok:")
        else:
            states[chat]["step"] = "nombre"
            send(token, chat, "Nombre del inbound (ej. USA-1):")



def make_reality_keys():
    try:
        out = subprocess.run(["xray", "x25519"], capture_output=True, text=True).stdout
        priv = pub = ""
        for line in out.splitlines():
            if "PrivateKey" in line or "Private key" in line:
                priv = line.split(":", 1)[1].strip()
            if "Password" in line or "PublicKey" in line or "Public key" in line:
                pub = line.split(":", 1)[1].strip()
        return priv, pub
    except Exception:
        return "", ""

def make_tls_cert(tag, cn):
    import os
    os.makedirs("/etc/xraypro/certs", exist_ok=True)
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                    "-keyout", f"/etc/xraypro/certs/{tag}.key",
                    "-out", f"/etc/xraypro/certs/{tag}.crt",
                    "-days", "3650", "-subj", f"/CN={cn}"], capture_output=True)

def finish_create_inbound(token, chat, data, host):
    st = states.get(chat, {})
    tag = st["nombre"]
    if any(ib["port"] == st["port"] for ib in data["inbounds"]):
        states.pop(chat, None)
        send(token, chat, "Ese puerto ya está en uso.", main_menu())
        return
    ib = {"tag": tag, "protocol": st["protocol"],
          "network": st["network"], "port": st["port"],
          "host": host, "path": "/",
          "mode": st.get("mode", "packet-up"), "clients": [],
          "padding": st.get("padding", "default"),
          "security": st.get("security", "none")}
    if st["protocol"] == "shadowsocks":
        ib["method"] = "2022-blake3-aes-128-gcm"
        ib["serverPassword"] = base64.b64encode(os.urandom(16)).decode()
    if ib["security"] == "reality":
        priv, pub = make_reality_keys()
        ib["realityPrivateKey"] = priv
        ib["realityPublicKey"] = pub
        ib["realityShortId"] = os.urandom(4).hex()
        ib["realityDest"] = st.get("realityDest", "www.microsoft.com:443")
    elif ib["security"] == "tls":
        make_tls_cert(tag, server_addr(data))
    data["inbounds"].append(ib)
    apply(data)
    states.pop(chat, None)
    send(token, chat, f"✅ Inbound creado: {tag} ({st['protocol'].upper()} {st['network'].upper()} :{st['port']} seguridad {ib['security']})", main_menu())

def finish_create_user(token, chat, data, u):
    st = states.get(chat, {})
    ib = data["inbounds"][st["i"]]
    c = {"name": st["nombre"], "uuid": u,
         "expiry": int(time.time()) + st["dias"] * 86400 if st["dias"] > 0 else 0,
         "enable": True, "quotaGB": st["gb"], "usedBytes": 0}
    ib["clients"].append(c)
    apply(data)
    states.pop(chat, None)
    send(token, chat, f"✅ Usuario creado: {c['name']}\n\n{user_info(c)}\n\nEnlace para el GEN:\n{user_link(data, ib, c)}", main_menu())

def handle_text(token, chat, text, data):
    st = states.get(chat)
    if text.startswith("/start") or text.startswith("/menu") or text.startswith("/ayuda"):
        states.pop(chat, None)
        send(token, chat, "Menú XRAYPRO:", main_menu())
        return
    if text.startswith("/estado"):
        send(token, chat, estado_text(data), main_menu())
        return
    if not st:
        send(token, chat, "Menú XRAYPRO:", main_menu())
        return
    if st["flow"] == "gb":
        try:
            gb = float(text)
        except ValueError:
            send(token, chat, "Escribe solo el número de GB (ej. 50):")
            return
        c = data["inbounds"][st["i"]]["clients"][st["j"]]
        c["quotaGB"] = gb
        c["usedBytes"] = 0
        c["enable"] = True
        apply(data)
        states.pop(chat, None)
        send(token, chat, f"✅ {c['name']}: {gb:g} GB (consumo reiniciado).", main_menu())
    elif st["flow"] == "crear_usuario":
        if st["step"] == "nombre":
            st["nombre"] = text.strip()
            st["step"] = "dias"
            send(token, chat, "Días de vigencia (0 = sin vencimiento):")
        elif st["step"] == "dias":
            try:
                st["dias"] = int(text)
            except ValueError:
                send(token, chat, "Escribe solo el número de días (ej. 30):")
                return
            st["step"] = "gb"
            send(token, chat, "Cantidad de GB (0 = ilimitado):")
        elif st["step"] == "gb":
            try:
                st["gb"] = float(text)
            except ValueError:
                send(token, chat, "Escribe solo el número de GB (ej. 50):")
                return
            proto = data["inbounds"][st["i"]]["protocol"]
            if proto in ("vmess", "vless"):
                send(token, chat, "¿El UUID?",
                     [[btn("🎲 Generar uno nuevo", "cu_uuid_gen")],
                      [btn("📋 Pegar el de la app", "cu_uuid_paste")]])
            else:
                send(token, chat, "¿La contraseña?",
                     [[btn("🎲 Generar una nueva", "cu_uuid_gen")],
                      [btn("📋 Pegar una", "cu_uuid_paste")]])
        elif st["step"] == "uuid":
            proto = data["inbounds"][st["i"]]["protocol"]
            u = text.strip()
            if proto in ("vmess", "vless"):
                try:
                    u = str(uuidlib.UUID(u))
                except ValueError:
                    send(token, chat, "Ese UUID no se ve válido. Pégalo completo:")
                    return
            elif proto == "shadowsocks":
                try:
                    if len(base64.b64decode(u, validate=True)) not in (16, 32):
                        raise ValueError
                except Exception:
                    send(token, chat, "Para Shadowsocks la contraseña debe ser base64 de 16 o 32 bytes. Pega otra o genera una:")
                    return
            if any(c["uuid"] == u for ib in data["inbounds"] for c in ib["clients"]):
                send(token, chat, "Esa credencial ya está en uso por otro usuario. Pega otra:")
                return
            finish_create_user(token, chat, data, u)

    elif st["flow"] == "ssh_pass":
        u = ssh_users(data)[st["i"]]
        subprocess.run(["chpasswd"], input=f"{u['name']}:{text.strip()}", text=True, capture_output=True)
        states.pop(chat, None)
        send(token, chat, f"🔑 Contraseña de {u['name']} cambiada.", main_menu())
    elif st["flow"] == "ssh_crear":
        if st["step"] == "nombre":
            nombre = text.strip()
            import re as _re
            if not _re.fullmatch(r"[a-z_][a-z0-9_-]*", nombre):
                send(token, chat, "Nombre no válido (minúsculas, números, - y _):")
                return
            if any(u["name"] == nombre for u in ssh_users(data)):
                send(token, chat, "Ese usuario ya existe. Escribe otro:")
                return
            st["nombre"] = nombre
            st["step"] = "pass"
            send(token, chat, "Contraseña:", [[btn("🎲 Generar", "ssh_crear_gen")]])
        elif st["step"] == "pass":
            st["pass"] = text.strip()
            st["step"] = "dias"
            send(token, chat, "Días de vigencia (0 = sin vencimiento):")
        elif st["step"] == "dias":
            try:
                st["dias"] = int(text)
            except ValueError:
                send(token, chat, "Escribe solo el número de días (ej. 30):")
                return
            st["step"] = "maxc"
            send(token, chat, "Conexiones simultáneas máximas:")
        elif st["step"] == "maxc":
            try:
                maxc = int(text)
            except ValueError:
                send(token, chat, "Escribe solo el número (ej. 1):")
                return
            nombre = st["nombre"]
            r = ssh_sys("useradd", "-m", "-s", "/bin/false", nombre)
            if r.returncode != 0:
                states.pop(chat, None)
                send(token, chat, "No se pudo crear el usuario del sistema.", main_menu())
                return
            subprocess.run(["chpasswd"], input=f"{nombre}:{st['pass']}", text=True, capture_output=True)
            u = {"name": nombre,
                 "expiry": int(time.time()) + st["dias"] * 86400 if st["dias"] > 0 else 0,
                 "enable": True, "maxConn": maxc}
            ssh_users(data).append(u)
            save(data)
            states.pop(chat, None)
            svc = data.get("ssh", {}).get("services", {})
            send(token, chat, f"✅ Usuario SSH creado: {nombre}\n🔑 {st['pass']}\nServidor: {server_addr(data)}:{svc.get('openssh', {}).get('port', 22)}\nUDPGW: {svc.get('udpgw', {}).get('port', 7300)}", main_menu())
    elif st["flow"] == "ib_edit":
        ib = data["inbounds"][st["i"]]
        if st["campo"] == "nombre":
            nombre = text.strip()
            if any(x["tag"] == nombre for x in data["inbounds"] if x is not ib):
                send(token, chat, "Ese nombre ya existe. Escribe otro:")
                return
            ib["tag"] = nombre
        elif st["campo"] == "puerto":
            try:
                puerto = int(text)
            except ValueError:
                send(token, chat, "Escribe solo el puerto (ej. 443):")
                return
            if any(x["port"] == puerto for x in data["inbounds"] if x is not ib):
                send(token, chat, "Ese puerto ya está en uso. Escribe otro:")
                return
            ib["port"] = puerto
        elif st["campo"] == "host":
            ib["host"] = text.strip()
        apply(data)
        states.pop(chat, None)
        send(token, chat, f"✅ {ib['tag']} actualizado: {ib['protocol'].upper()} {ib['network'].upper()} :{ib['port']} host {ib.get('host','') or '-'}", main_menu())
    elif st["flow"] == "crear_inbound":
        if st["step"] == "padding":
            pad = text.strip()
            import re as _re
            if not _re.fullmatch(r"\d+(-\d+)?", pad):
                send(token, chat, "Escribe un rango válido (ej. 100-1000):")
                return
            st["padding"] = pad
            proto = st["protocol"]
            if proto in ("vless", "trojan"):
                send(token, chat, "Seguridad:",
                     [[btn("Ninguna", "ci_sec:none"), btn("Reality", "ci_sec:reality"), btn("TLS", "ci_sec:tls")]])
            elif proto == "vmess":
                send(token, chat, "Seguridad:",
                     [[btn("Ninguna", "ci_sec:none"), btn("TLS", "ci_sec:tls")]])
            else:
                st["step"] = "nombre"
                send(token, chat, "Nombre del inbound (ej. USA-1):")
        elif st["step"] == "dest":
            st["realityDest"] = "www.microsoft.com:443" if text.strip().lower() in ("ok", "") else text.strip()
            st["step"] = "nombre"
            send(token, chat, "Nombre del inbound (ej. USA-1):")
        elif st["step"] == "nombre":
            nombre = text.strip()
            if any(ib["tag"] == nombre for ib in data["inbounds"]):
                send(token, chat, "Ese nombre ya existe. Escribe otro:")
                return
            st["nombre"] = nombre
            st["step"] = "puerto"
            send(token, chat, "Puerto (ej. 443):")
        elif st["step"] == "puerto":
            try:
                st["port"] = int(text)
            except ValueError:
                send(token, chat, "Escribe solo el puerto (ej. 443):")
                return
            if st["network"] in ("tcp", "mkcp"):
                finish_create_inbound(token, chat, data, "")
            else:
                st["step"] = "host"
                send(token, chat, "Host (ej. www.msftconnecttest.com):")
        elif st["step"] == "host":
            finish_create_inbound(token, chat, data, text.strip())

def check_alerts(token, chat, data):
    now = time.time()
    changed = False
    for ib in data.get("inbounds", []):
        for c in ib["clients"]:
            quota = c.get("quotaGB", 0)
            usado = c.get("usedBytes", 0) / 1e9
            if quota:
                pct = usado / quota * 100
                if pct >= 90 and not c.get("notified90"):
                    send(token, chat, f"⚠️ {c['name']} llegó al 90% de sus GB ({usado:.1f}/{quota:g} GB).")
                    c["notified90"] = True; changed = True
                elif pct >= 80 and not c.get("notified80"):
                    send(token, chat, f"📶 {c['name']} llegó al 80% de sus GB ({usado:.1f}/{quota:g} GB).")
                    c["notified80"] = True; changed = True
                if pct < 80:
                    c["notified80"] = c["notified90"] = False
            exp = c.get("expiry", 0)
            if exp and 0 < exp - now <= 3 * 86400 and not c.get("notified3d"):
                dias = int(math.ceil((exp - now) / 86400))
                send(token, chat, f"⏰ {c['name']} vence en {dias} día(s).")
                c["notified3d"] = True; changed = True
            if exp and exp - now > 3 * 86400:
                c["notified3d"] = False
    for u in data.get("ssh", {}).get("users", []):
        exp = u.get("expiry", 0)
        if exp and 0 < exp - now <= 3 * 86400 and not u.get("notified3d"):
            dias = int(math.ceil((exp - now) / 86400))
            send(token, chat, f"⏰ SSH: {u['name']} vence en {dias} día(s).")
            u["notified3d"] = True; changed = True
        if exp and exp - now > 3 * 86400:
            u["notified3d"] = False
    if changed:
        save(data)

def main():
    offset = 0
    last_alert = 0
    while True:
        data = load()
        cfg = data.get("telegram", {})
        token = cfg.get("token", ""); chat = str(cfg.get("chatId", ""))
        if not token or not chat:
            time.sleep(10); continue
        if time.time() - last_alert > 300:
            check_alerts(token, chat, data)
            last_alert = time.time()
        res = api(token, "getUpdates", {"offset": offset, "timeout": 30})
        for upd in res.get("result", []):
            offset = upd["update_id"] + 1
            data = load()
            if "callback_query" in upd:
                cq = upd["callback_query"]
                if str(cq.get("message", {}).get("chat", {}).get("id", "")) != chat:
                    continue
                api(token, "answerCallbackQuery", {"callback_query_id": cq["id"]})
                handle_callback(token, chat, cq.get("data", ""), data)
            elif "message" in upd:
                msg = upd["message"]
                if str(msg.get("chat", {}).get("id", "")) != chat:
                    continue
                handle_text(token, chat, (msg.get("text") or "").strip(), data)

if __name__ == "__main__":
    main()
PYEOF
    chmod 755 "$BASE_DIR/bot.py"
    cat > /etc/systemd/system/xraypro-bot.service <<EOF
[Unit]
Description=XRAYPRO Telegram bot
After=network.target

[Service]
User=root
ExecStart=/usr/bin/python3 $BASE_DIR/bot.py
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable xraypro-bot >/dev/null 2>&1
}

telegram_menu() {
    echo "Bot de Telegram: te informa del servicio y avisa"
    echo "cuando un usuario vence o agota sus GB."
    echo
    echo "1) Configurar token y chat"
    echo "2) Enviar mensaje de prueba"
    echo "3) Estado del bot"
    echo "0) Volver"
    read -rp "Elige: " o
    case "$o" in
        1)
            echo "Crea el bot con @BotFather en Telegram (/newbot)"
            echo "y copia el token. Tu chat ID lo ves con @userinfobot."
            read -rp "Token del bot: " token
            read -rp "Tu chat ID: " chat
            python3 - "$DATA_FILE" "$token" "$chat" <<'PY'
import json, sys
f = sys.argv[1]; data = json.load(open(f))
data["telegram"] = {"token": sys.argv[2], "chatId": sys.argv[3]}
json.dump(data, open(f, "w"), indent=2)
PY
            write_bot
            systemctl restart xraypro-bot
            telegram_send "✅ Bot XRAYPRO conectado. Escribe /estado para ver el servicio."
            ok "Bot configurado. Revisa tu Telegram: debe llegar el mensaje de conexión."
            ;;
        2)
            telegram_send "🔔 Prueba de XRAYPRO: el bot funciona."
            ok "Mensaje de prueba enviado (si el token y el chat están bien)."
            ;;
        3)
            echo "Bot: $(systemctl is-active xraypro-bot)"
            ;;
    esac
}

# ---------- servicio ----------
svc_status() {
    echo "Xray:          $(systemctl is-active xray)"
    echo "Chequeo UUID:  $(systemctl is-active xraypro-check) (puerto $(py_get checkPort))"
    if [[ "$(systemctl is-active xraypro-check)" != "active" ]]; then
        local quien
        quien="$(ss -ltnp 2>/dev/null | grep ":$(py_get checkPort) " | head -1)"
        [[ -n "$quien" ]] && warn "El puerto de chequeo lo ocupa otro proceso: $quien"
        warn "Si es el panel viejo (x-ui), apágalo: systemctl stop x-ui && systemctl disable x-ui"
        warn "Luego: systemctl restart xraypro-check"
    fi
    echo "Versión:       $("$XRAY_BIN" version 2>/dev/null | head -1)"
    local ip; ip="$(curl -s -4 https://api.ipify.org || echo '?')"
    echo "IP pública:    $ip"
    echo "Prueba chequeo: $(curl -s "http://127.0.0.1:$(py_get checkPort)/?uuid=prueba")"
}

change_check_port() {
    read -rp "Nuevo puerto de chequeo UUID [89]: " p; p="${p:-89}"
    python3 - "$DATA_FILE" "$p" <<'PY'
import json, sys
f = sys.argv[1]; data = json.load(open(f))
data["checkPort"] = int(sys.argv[2]); json.dump(data, open(f, "w"), indent=2)
PY
    systemctl restart xraypro-check
    open_ports
    ok "Puerto de chequeo: $p"
    warn "Actualiza el CheckUser V2Ray en el GEN con este puerto."
}

backup_data() {
    local f="$BASE_DIR/respaldo-$(date +%Y%m%d-%H%M).json"
    cp "$DATA_FILE" "$f"
    ok "Respaldo guardado: $f"
}

restore_data() {
    ls -1 "$BASE_DIR"/respaldo-*.json 2>/dev/null || { warn "No hay respaldos."; return; }
    read -rp "Ruta del respaldo a restaurar: " f
    [[ -f "$f" ]] || { err "Archivo no encontrado."; return; }
    cp "$f" "$DATA_FILE"
    apply_config
}

update_xray() {
    install_xray
    systemctl restart xray
    ok "Núcleo actualizado."
}

uninstall_all() {
    read -rp "¿Desinstalar XRAYPRO completo? (s/n): " c; [[ "$c" == "s" ]] || return
    systemctl disable --now xray xraypro-check xraypro-expire.timer >/dev/null 2>&1
    rm -f /etc/systemd/system/xray.service /etc/systemd/system/xraypro-check.service \
          /etc/systemd/system/xraypro-expire.service /etc/systemd/system/xraypro-expire.timer
    systemctl daemon-reload
    rm -rf "$BASE_DIR" "$XRAY_CONF_DIR" "$XRAY_BIN" "$MENU_CMD"
    ok "XRAYPRO desinstalado."
    exit 0
}

install_all() {
    require_root
    info "Instalando XRAYPRO (panel por terminal, sin navegador)..."
    install_deps
    init_data
    install_xray
    write_check_server
    write_services
    write_bot
    systemctl restart xraypro-bot 2>/dev/null || true
    # El propio script queda como comando «xraypro».
    if [[ "$0" != "$MENU_CMD" ]]; then
        if [[ -f "$0" && "$0" != "/dev/fd/"* ]]; then
            cp "$0" "$MENU_CMD" 2>/dev/null || curl -Ls -o "$MENU_CMD" "$REPO_RAW/xraypro.sh"
        else
            curl -Ls -o "$MENU_CMD" "$REPO_RAW/xraypro.sh"
        fi
        chmod 755 "$MENU_CMD"
    fi
    write_bot
    systemctl restart xraypro-bot 2>/dev/null || true
    gen_config
    if systemctl list-unit-files 2>/dev/null | grep -q "^x-ui\.service"; then
        warn "Detectado el panel viejo (x-ui): ocupa el puerto 89 y los puertos de sus inbounds."
        warn "Para migrar del todo: systemctl stop x-ui && systemctl disable x-ui"
    fi
    systemctl restart xray xraypro-check
    systemctl start xraypro-expire.timer
    open_ports
    echo
    ok "XRAYPRO instalado."
    svc_status
    echo
    echo "Abre el menú cuando quieras con el comando:  xraypro"
    echo "Primer paso: crea un inbound y luego un usuario UUID."
}


self_update() {
    info "Buscando la versión más nueva de XRAYPRO..."
    local tmp; tmp="$(mktemp)"
    if ! curl -Ls -o "$tmp" "$REPO_RAW/xraypro.sh?v=$(date +%s)"; then
        err "No se pudo descargar. Revisa la conexión."
        rm -f "$tmp"; return
    fi
    if ! bash -n "$tmp" 2>/dev/null || ! grep -q "render_menu" "$tmp"; then
        err "La descarga no llegó completa. Inténtalo otra vez."
        rm -f "$tmp"; return
    fi
    cp "$tmp" "$MENU_CMD"
    chmod 755 "$MENU_CMD"
    rm -f "$tmp"
    # Refrescar también el bot y el chequeo con la versión nueva
    bash "$MENU_CMD" refresh-services >/dev/null 2>&1 || true
    ok "XRAYPRO actualizado. Reabriendo el menú..."
    sleep 1
    exec "$MENU_CMD"
}

write_ws_proxy() {
    cat > "$BASE_DIR/ws_proxy.py" <<'PYEOF'
#!/usr/bin/env python3
"""Proxy WebSocket -> SSH para XRAYPRO.
Responde 101 Switching Protocols y puentea el flujo crudo
hacia el SSH local. Compatible con apps tipo HTTP Injector
y con el modo HTTP Proxy de TURBO-VPN.
Uso: python3 ws_proxy.py [puerto] [ssh_host] [ssh_port]"""
import socket
import sys
import threading

LISTEN_PORTS = [int(p) for p in (sys.argv[1] if len(sys.argv) > 1 else "8080").split(",") if p.strip()]
SSH_HOST = sys.argv[2] if len(sys.argv) > 2 else "127.0.0.1"
SSH_PORT = int(sys.argv[3]) if len(sys.argv) > 3 else 22

RESPUESTA = (b"HTTP/1.1 101 Switching Protocols\r\n"
             b"Upgrade: websocket\r\n"
             b"Connection: Upgrade\r\n\r\n")


def puente(a, b):
    try:
        while True:
            datos = a.recv(65536)
            if not datos:
                break
            b.sendall(datos)
    except OSError:
        pass
    finally:
        for s in (a, b):
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass


def atiende(cliente):
    try:
        cliente.settimeout(15)
        peticion = b""
        while b"\r\n\r\n" not in peticion and len(peticion) < 16384:
            trozo = cliente.recv(4096)
            if not trozo:
                return
            peticion += trozo
        cliente.sendall(RESPUESTA)
        cliente.settimeout(None)
        destino = socket.create_connection((SSH_HOST, SSH_PORT), timeout=10)
        t = threading.Thread(target=puente, args=(cliente, destino), daemon=True)
        t.start()
        puente(destino, cliente)
    except OSError:
        pass
    finally:
        try:
            cliente.close()
        except OSError:
            pass


def escucha(puerto):
    servidor = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    servidor.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    servidor.bind(("0.0.0.0", puerto))
    servidor.listen(128)
    while True:
        cliente, _ = servidor.accept()
        threading.Thread(target=atiende, args=(cliente,), daemon=True).start()


def main():
    for puerto in LISTEN_PORTS:
        threading.Thread(target=escucha, args=(puerto,), daemon=True).start()
    threading.Event().wait()


if __name__ == "__main__":
    main()
PYEOF
    chmod 755 "$BASE_DIR/ws_proxy.py"
}

write_bhttp_server() {
    cat > "$BASE_DIR/bhttp_server.py" <<'PYEOF'
#!/usr/bin/env python3
# Servidor BHTTP (protocolo BTUN/BHP1) compatible con el bridge BhttpBridge
# de Fenix/TURBO-VPN. Recibe frames binarios por TCP, rearma el flujo SSH
# por sesion (sid) y lo pasa a un servidor SSH local.
#
# Uso: python3 bhttp_server.py [puerto] [ssh_host] [ssh_port]
#   puerto   : puerto de escucha BHTTP (defecto 8082)
#   ssh_host : host del SSH destino (defecto 127.0.0.1)
#   ssh_port : puerto del SSH destino (defecto 22)
#
# Protocolo (del cliente BhttpBridge):
#   Peticion : [mode:1][sid:16][seq:8 BE][len:4 BE][payload]
#   Respuesta: [status:1][len:4 BE][body]   status 0=OK, 2=DATA
#   crypt(data,mode,seq,dir): XOR con SHA256(sid||mode||seq||dir||bloque)
#   mode 0 probe, 1 upload (seq 0 vacio = registro), 3 batch download, 4 ack
import hashlib
import socket
import struct
import sys
import threading
import time

LISTEN_PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8082
SSH_HOST = sys.argv[2] if len(sys.argv) > 2 else "127.0.0.1"
SSH_PORT = int(sys.argv[3]) if len(sys.argv) > 3 else 22

MAX_PAYLOAD = 2 * 1024 * 1024
SESSION_IDLE = 180  # segundos sin actividad para cerrar la sesion
FLUSH_MS = 0.05     # sellar chunk parcial tras 50 ms sin datos nuevos

sessions = {}
sessions_lock = threading.Lock()


def crypt(sid, data, mode, seq, direction):
    out = bytearray(len(data))
    block = 0
    off = 0
    while off < len(data):
        seed = sid + bytes([mode & 0xFF]) + struct.pack(">q", seq) + bytes([direction & 0xFF]) + struct.pack(">i", block)
        ks = hashlib.sha256(seed).digest()
        n = min(32, len(data) - off)
        for i in range(n):
            out[off + i] = data[off + i] ^ ks[i]
        off += n
        block += 1
    return bytes(out)


def recv_exact(conn, n):
    buf = bytearray()
    while len(buf) < n:
        chunk = conn.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("eof")
        buf += chunk
    return bytes(buf)


def send_response(conn, status, body=b""):
    conn.sendall(bytes([status]) + struct.pack(">i", len(body)) + body)


class Session:
    def __init__(self, sid):
        self.sid = sid
        self.lock = threading.Lock()
        self.last_seen = time.time()
        self.ssh = socket.create_connection((SSH_HOST, SSH_PORT), timeout=10)
        self.ssh.settimeout(None)
        # subida (cliente -> SSH): reordenar por seq
        self.next_up = 0
        self.up_pending = {}
        # bajada (SSH -> cliente): chunks producidos en orden de seq.
        # El cliente nunca re-pide un seq respondido: cada seq se produce
        # una sola vez (con datos o vacio) y el flujo se reconstruye en orden.
        self.cond = threading.Condition()
        self.chunk_size = None
        self.chunks = {}
        self.next_produce = 0
        self.buffer = bytearray()
        self.last_data = 0.0
        self.ssh_closed = False
        t = threading.Thread(target=self._ssh_reader, daemon=True)
        t.start()

    def touch(self):
        self.last_seen = time.time()

    def _ssh_reader(self):
        try:
            while True:
                data = self.ssh.recv(65536)
                if not data:
                    break
                with self.cond:
                    self.buffer += data
                    self.last_data = time.time()
                    self.cond.notify_all()
        except OSError:
            pass
        with self.cond:
            self.ssh_closed = True
            self.cond.notify_all()

    def _produce_locked(self, upto_seq, deadline):
        # Produce chunks en orden hasta upto_seq (exclusivo).
        while self.next_produce < upto_seq:
            if self.chunk_size and len(self.buffer) >= self.chunk_size:
                self.chunks[self.next_produce] = bytes(self.buffer[: self.chunk_size])
                del self.buffer[: self.chunk_size]
                self.next_produce += 1
                continue
            if self.buffer and (self.ssh_closed or (time.time() - self.last_data) >= FLUSH_MS):
                self.chunks[self.next_produce] = bytes(self.buffer)
                self.buffer = bytearray()
                self.next_produce += 1
                continue
            if self.ssh_closed or time.time() >= deadline:
                # Sin datos: producir vacios (el cliente los salta en orden)
                while self.next_produce < upto_seq:
                    self.chunks[self.next_produce] = b""
                    self.next_produce += 1
                break
            self.cond.wait(timeout=0.02)

    def handle_upload(self, seq, payload):
        self.touch()
        if seq == 0 and len(payload) == 0:
            return  # registro de sesion
        data = crypt(self.sid, payload, 1, seq, 0)
        with self.lock:
            if seq < self.next_up:
                return  # duplicado ya escrito
            self.up_pending[seq] = data
            while self.next_up in self.up_pending:
                chunk = self.up_pending.pop(self.next_up)
                self.next_up += 1
                try:
                    self.ssh.sendall(chunk)
                except OSError:
                    self.ssh_closed = True
                    break

    def handle_batch(self, claim, payload):
        self.touch()
        plain = crypt(self.sid, payload, 3, claim, 0)
        if len(plain) < 6:
            return None
        chunk_size = struct.unpack(">i", plain[0:4])[0]
        count = struct.unpack(">H", plain[4:6])[0]
        if chunk_size <= 0 or chunk_size > 1048576 or count <= 0 or count > 64:
            return None
        bodies = []
        with self.cond:
            if self.chunk_size is None:
                self.chunk_size = chunk_size
            self._produce_locked(claim + count, time.time() + 10)
            for i in range(count):
                seq = claim + i
                chunk = self.chunks.get(seq, b"")
                if chunk:
                    bodies.append(struct.pack(">i", len(chunk)) + crypt(self.sid, chunk, 3, seq, 1))
                else:
                    bodies.append(struct.pack(">i", 0))
        return bodies

    def handle_ack(self, seq):
        self.touch()
        with self.cond:
            for s in [s for s in self.chunks if s < seq]:
                del self.chunks[s]

    def close(self):
        try:
            self.ssh.close()
        except OSError:
            pass


def get_session(sid, create=False):
    with sessions_lock:
        s = sessions.get(sid)
        if s is None and create:
            s = Session(sid)
            sessions[sid] = s
            print(f"[BHTTP] sesion nueva sid={sid.hex()[:8]} -> SSH {SSH_HOST}:{SSH_PORT}", flush=True)
        return s


def handle_probe(conn, sid, payload):
    plain = crypt(sid, payload, 0, 0, 0)
    if len(plain) < 10 or plain[0:4] != b"BHP1":
        send_response(conn, 1)
        return
    probe_mode = plain[5]
    param = struct.unpack(">i", plain[6:10])[0]
    resp = bytearray()
    resp += b"BHP1"
    resp.append(1)
    resp.append(probe_mode)
    resp += struct.pack(">i", param)
    if probe_mode == 2:
        target = max(10, param)
        i = 10
        while len(resp) < target:
            resp.append((i * 31) & 0xFF)
            i += 1
    send_response(conn, 0, crypt(sid, bytes(resp), 0, 0, 1))


def handle_conn(conn):
    try:
        header = recv_exact(conn, 1 + 16 + 8 + 4)
        mode = header[0]
        sid = header[1:17]
        seq = struct.unpack(">q", header[17:25])[0]
        length = struct.unpack(">i", header[25:29])[0]
        if length < 0 or length > MAX_PAYLOAD:
            return
        payload = recv_exact(conn, length) if length else b""

        if mode == 0:
            handle_probe(conn, sid, payload)
        elif mode == 1:
            session = get_session(sid, create=True)
            session.handle_upload(seq, payload)
            send_response(conn, 0)
        elif mode == 3:
            session = get_session(sid)
            if session is None:
                send_response(conn, 1)
                return
            bodies = session.handle_batch(seq, payload)
            if bodies is None:
                send_response(conn, 1)
                return
            for body in bodies:
                send_response(conn, 2, body)
        elif mode == 4:
            session = get_session(sid)
            if session is not None:
                session.handle_ack(seq)
            send_response(conn, 0)
        else:
            send_response(conn, 1)
    except (ConnectionError, OSError, struct.error):
        pass
    finally:
        try:
            conn.close()
        except OSError:
            pass


def janitor():
    while True:
        time.sleep(15)
        now = time.time()
        with sessions_lock:
            dead = [sid for sid, s in sessions.items() if now - s.last_seen > SESSION_IDLE or (s.ssh_closed and not s.chunks)]
            for sid in dead:
                sessions.pop(sid).close()
                print(f"[BHTTP] sesion cerrada sid={sid.hex()[:8]}", flush=True)


def main():
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("0.0.0.0", LISTEN_PORT))
    srv.listen(128)
    print(f"[BHTTP] escuchando en 0.0.0.0:{LISTEN_PORT} -> SSH {SSH_HOST}:{SSH_PORT}", flush=True)
    threading.Thread(target=janitor, daemon=True).start()
    while True:
        conn, _ = srv.accept()
        conn.settimeout(20)
        threading.Thread(target=handle_conn, args=(conn,), daemon=True).start()


if __name__ == "__main__":
    main()
PYEOF
    chmod 755 "$BASE_DIR/bhttp_server.py"
}

# ---------- SSH / túneles ----------
# Usuarios SSH del sistema (/bin/false) con vencimiento y límite
# de conexiones; servicios: OpenSSH, Dropbear, Stunnel, SSLH,
# WebSocket, UDPGW, SlowDNS (dnstt) y BHTTP.

ssh_init_data() {
    python3 - "$DATA_FILE" <<'PY'
import json, sys
f = sys.argv[1]
data = json.load(open(f))
ssh = data.setdefault("ssh", {})
ssh.setdefault("users", [])
svc = ssh.setdefault("services", {})
for nombre, defecto in [("openssh", {"port": 22, "enabled": True}),
                        ("dropbear", {"port": 2222, "enabled": False}),
                        ("stunnel", {"port": 443, "enabled": False}),
                        ("sslh", {"port": 8443, "enabled": False}),
                        ("ws", {"port": 8080, "enabled": False}),
                        ("udpgw", {"port": 7300, "enabled": False}),
                        ("slowdns", {"domain": "", "port": 5300, "enabled": False, "pubkey": ""}),
                        ("bhttp", {"port": 8082, "enabled": False}),
                        ("wss", {"port": 8444, "enabled": False})]:
    svc.setdefault(nombre, defecto)
    for s in svc.values():
        s.setdefault("ports", [s.get("port", 0)])
json.dump(data, open(f, "w"), indent=2)
PY
}

ssh_svc_get() {  # nombre campo
    python3 -c "import json,sys;d=json.load(open('$DATA_FILE'));print(d['ssh']['services']['$1']['$2'])"
}

ssh_svc_set() {  # nombre campo valor
    python3 - "$DATA_FILE" "$1" "$2" "$3" <<'PY'
import json, sys
f, nombre, campo, valor = sys.argv[1:5]
data = json.load(open(f))
if valor in ("True", "False"):
    valor = valor == "True"
elif valor.isdigit():
    valor = int(valor)
data["ssh"]["services"][nombre][campo] = valor
json.dump(data, open(f, "w"), indent=2)
PY
}

ssh_pick_user() {
    python3 - "$DATA_FILE" >&2 <<'PY'
import json, sys, time, math
data = json.load(open(sys.argv[1])); now = time.time()
users = data.get("ssh", {}).get("users", [])
if not users:
    print("  (sin usuarios SSH todavía)")
for i, u in enumerate(users, 1):
    exp = u.get("expiry", 0)
    dias = "sin vencimiento" if not exp else ("VENCIDO" if exp <= now else f"{int(math.ceil((exp-now)/86400))} días")
    estado = "activo" if u.get("enable", True) else "bloqueado"
    print(f"  {i}) {u['name']}  {dias}  conexiones máx {u.get('maxConn', 1)}  {estado}")
PY
    read -rp "Número de usuario: " n
    local count; count="$(python3 -c "import json;print(len(json.load(open('$DATA_FILE'))['ssh']['users']))")"
    if ! [[ "$n" =~ ^[0-9]+$ ]] || (( n < 1 || n > count )); then
        err "Número inválido."; return 1
    fi
    echo $((n - 1))
}

ssh_sys_create() {  # nombre contraseña
    if id "$1" >/dev/null 2>&1; then return 1; fi
    useradd -m -s /bin/false "$1" 2>/dev/null || return 1
    echo "$1:$2" | chpasswd 2>/dev/null || return 1
    return 0
}

ssh_create_user() {
    read -rp "Nombre de usuario SSH: " name
    [[ "$name" =~ ^[a-z_][a-z0-9_-]*$ ]] || { err "Nombre no válido (minúsculas, números, - y _)."; return; }
    if python3 -c "import json,sys;d=json.load(open('$DATA_FILE'));sys.exit(0 if any(u['name']=='$name' for u in d['ssh']['users']) else 1)"; then
        err "Ese usuario ya existe."; return
    fi
    echo "Contraseña: 1) Generar   2) Escribir una"
    read -rp "Elige [1]: " opt; opt="${opt:-1}"
    local pass
    if [[ "$opt" == "2" ]]; then
        read -rp "Contraseña: " pass
    else
        pass="$(python3 -c "import secrets,string;print(''.join(secrets.choice(string.ascii_letters+string.digits) for _ in range(10)))")"
    fi
    read -rp "Días de vigencia (0 = sin vencimiento) [30]: " days; days="${days:-30}"
    read -rp "Conexiones simultáneas máximas [1]: " maxc; maxc="${maxc:-1}"
    if ! ssh_sys_create "$name" "$pass"; then
        err "No se pudo crear el usuario del sistema."; return
    fi
    local expiry; expiry="$(days_to_expiry "$days")"
    python3 - "$DATA_FILE" "$name" "$expiry" "$maxc" <<'PY'
import json, sys
f, name, expiry, maxc = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
data = json.load(open(f))
data["ssh"]["users"].append({"name": name, "expiry": expiry, "enable": True, "maxConn": maxc})
json.dump(data, open(f, "w"), indent=2)
PY
    ok "Usuario SSH creado: $name"
    echo -e "  Contraseña: ${GREEN}$pass${PLAIN}"
    echo "  Servidor: $(server_address)  Puerto SSH: $(ssh_svc_get openssh port)"
    echo "  UDPGW: $(server_address):$(ssh_svc_get udpgw port)"
}

ssh_list_users() {
    ssh_pick_user >/dev/null || true
}

ssh_renew_user() {
    local idx; idx="$(ssh_pick_user)" || return
    read -rp "Días a sumar [30]: " days; days="${days:-30}"
    python3 - "$DATA_FILE" "$idx" "$days" <<'PY'
import json, sys, time
f, idx, days = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
data = json.load(open(f)); u = data["ssh"]["users"][idx]
base = max(u.get("expiry", 0), int(time.time()))
u["expiry"] = base + days * 86400
u["enable"] = True
json.dump(data, open(f, "w"), indent=2)
print(u["name"])
PY
    local name; name="$(python3 -c "import json;print(json.load(open('$DATA_FILE'))['ssh']['users'][$idx]['name'])")"
    usermod -U "$name" 2>/dev/null || true
    ok "$name renovado +$days días y desbloqueado."
}

ssh_change_pass() {
    local idx; idx="$(ssh_pick_user)" || return
    local name; name="$(python3 -c "import json;print(json.load(open('$DATA_FILE'))['ssh']['users'][$idx]['name'])")"
    echo "Contraseña: 1) Generar   2) Escribir una"
    read -rp "Elige [1]: " opt; opt="${opt:-1}"
    local pass
    if [[ "$opt" == "2" ]]; then
        read -rp "Nueva contraseña: " pass
    else
        pass="$(python3 -c "import secrets,string;print(''.join(secrets.choice(string.ascii_letters+string.digits) for _ in range(10)))")"
    fi
    echo "$name:$pass" | chpasswd 2>/dev/null || { err "No se pudo cambiar."; return; }
    ok "Contraseña de $name cambiada: $pass"
}

ssh_toggle_user() {
    local idx; idx="$(ssh_pick_user)" || return
    local name; name="$(python3 -c "import json;print(json.load(open('$DATA_FILE'))['ssh']['users'][$idx]['name'])")"
    local nuevo
    nuevo="$(python3 - "$DATA_FILE" "$idx" <<'PY'
import json, sys
f, idx = sys.argv[1], int(sys.argv[2])
data = json.load(open(f)); u = data["ssh"]["users"][idx]
u["enable"] = not u.get("enable", True)
json.dump(data, open(f, "w"), indent=2)
print("activo" if u["enable"] else "bloqueado")
PY
)"
    if [[ "$nuevo" == "activo" ]]; then
        usermod -U "$name" 2>/dev/null || true
    else
        usermod -L "$name" 2>/dev/null || true
        pkill -u "$name" 2>/dev/null || true
    fi
    ok "$name: $nuevo."
}

ssh_delete_user() {
    local idx; idx="$(ssh_pick_user)" || return
    local name; name="$(python3 -c "import json;print(json.load(open('$DATA_FILE'))['ssh']['users'][$idx]['name'])")"
    read -rp "¿Borrar el usuario SSH $name? (s/n): " c
    [[ "$c" == "s" ]] || return
    pkill -u "$name" 2>/dev/null || true
    userdel -r "$name" 2>/dev/null || userdel "$name" 2>/dev/null || true
    python3 - "$DATA_FILE" "$idx" <<'PY'
import json, sys
f, idx = sys.argv[1], int(sys.argv[2])
data = json.load(open(f)); del data["ssh"]["users"][idx]
json.dump(data, open(f, "w"), indent=2)
PY
    ok "$name borrado."
}

ssh_connected() {
    echo "Sesiones SSH activas:"
    who 2>/dev/null | grep -v "root" || true
    echo
    echo "Procesos por usuario (sshd/dropbear):"
    ps -eo user,comm 2>/dev/null | grep -E "sshd|dropbear" | grep -v "root" | sort | uniq -c || true
}

# Bloquea vencidos y corta conexiones que pasan el límite.
ssh_expire_check() {
    ssh_init_data
    python3 - "$DATA_FILE" <<'PY' | while read -r accion nombre; do
import json, sys, time
data = json.load(open(sys.argv[1])); now = time.time()
for u in data.get("ssh", {}).get("users", []):
    exp = u.get("expiry", 0)
    if exp and exp <= now and u.get("enable", True):
        print(f"bloquear {u['name']}")
PY
        usermod -L "$nombre" 2>/dev/null || true
        pkill -u "$nombre" 2>/dev/null || true
    done
    python3 - "$DATA_FILE" <<'PY' | while read -r nombre maxc; do
import json, sys
data = json.load(open(sys.argv[1]))
for u in data.get("ssh", {}).get("users", []):
    if u.get("enable", True):
        print(u["name"], u.get("maxConn", 1))
PY
        local sesiones
        sesiones="$(pgrep -u "$nombre" -c 2>/dev/null || echo 0)"
        if (( sesiones > maxc )); then
            pkill -u "$nombre" 2>/dev/null || true
        fi
    done
}

# ---------- servicios SSH ----------
ssh_apt() {
    if ! dpkg -s "$1" >/dev/null 2>&1; then
        info "Instalando $1..."
        DEBIAN_FRONTEND=noninteractive apt-get install -y "$1" >/dev/null 2>&1
    fi
}

ssh_fw_open() {  # puerto protocolo
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
        ufw allow "$1/$2" >/dev/null 2>&1 || true
    fi
}

setup_udpgw() {
    read -rp "Puerto UDPGW [$(ssh_svc_get udpgw port)]: " port; port="${port:-$(ssh_svc_get udpgw port)}"
    ssh_svc_set udpgw port "$port"; ssh_svc_set udpgw enabled True
    if ! command -v badvpn-udpgw >/dev/null 2>&1; then
        ssh_apt badvpn
    fi
    if ! command -v badvpn-udpgw >/dev/null 2>&1; then
        info "Compilando badvpn-udpgw..."
        ssh_apt build-essential; ssh_apt cmake; ssh_apt git
        local tmpd; tmpd="$(mktemp -d)"
        git clone -q https://github.com/ambrop72/badvpn "$tmpd/badvpn" 2>/dev/null
        (cd "$tmpd/badvpn" && cmake -DBUILD_NOTHING_BY_DEFAULT=1 -DBUILD_UDPGW=1 . >/dev/null 2>&1 && make >/dev/null 2>&1 && cp udpgw/badvpn-udpgw /usr/local/bin/ 2>/dev/null)
        rm -rf "$tmpd"
    fi
    cat > /etc/systemd/system/xraypro-udpgw.service <<EOF
[Unit]
Description=XRAYPRO UDPGW
After=network.target

[Service]
User=root
ExecStart=/usr/local/bin/badvpn-udpgw --listen-addr 127.0.0.1:$port --max-clients 500
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable xraypro-udpgw >/dev/null 2>&1
    systemctl restart xraypro-udpgw 2>/dev/null || true
    ok "UDPGW en 127.0.0.1:$port (para usar por el túnel SSH)."
}

setup_slowdns() {
    echo "SlowDNS necesita un dominio NS delegado a esta IP"
    echo "(registro NS ns.tudominio.com -> $(server_address))."
    read -rp "Dominio NS (ej. ns.tudominio.com): " dominio
    [[ -z "$dominio" ]] && { err "Sin dominio no se puede."; return; }
    ssh_svc_set slowdns domain "$dominio"; ssh_svc_set slowdns enabled True
    if [[ ! -x /usr/local/bin/dnstt-server ]]; then
        info "Descargando dnstt..."
        local arch; arch="$(uname -m)"
        local asset="dnstt-server-linux-amd64"
        [[ "$arch" == "aarch64" ]] && asset="dnstt-server-linux-arm64"
        curl -Ls -o /usr/local/bin/dnstt-server "https://www.bamsoftware.com/software/dnstt/$asset" 2>/dev/null || true
        chmod +x /usr/local/bin/dnstt-server 2>/dev/null || true
    fi
    mkdir -p "$BASE_DIR/slowdns"
    if [[ ! -f "$BASE_DIR/slowdns/server.key" ]]; then
        (cd "$BASE_DIR/slowdns" && /usr/local/bin/dnstt-server -gen-key -privkey-file server.key -pubkey-file server.pub 2>/dev/null)
    fi
    local pub; pub="$(cat "$BASE_DIR/slowdns/server.pub" 2>/dev/null)"
    ssh_svc_set slowdns pubkey "$pub"
    cat > /etc/systemd/system/xraypro-slowdns.service <<EOF
[Unit]
Description=XRAYPRO SlowDNS (dnstt)
After=network.target

[Service]
User=root
ExecStart=/usr/local/bin/dnstt-server -udp :$(ssh_svc_get slowdns port) -privkey-file $BASE_DIR/slowdns/server.key $dominio 127.0.0.1:$(ssh_svc_get openssh port)
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable xraypro-slowdns >/dev/null 2>&1
    systemctl restart xraypro-slowdns 2>/dev/null || true
    ssh_fw_open "$(ssh_svc_get slowdns port)" udp
    ok "SlowDNS activo: $dominio"
    echo -e "  Llave pública (para la app): ${GREEN}$pub${PLAIN}"
    echo "  Recuerda redirigir el puerto 53 UDP a $(ssh_svc_get slowdns port) si tu DNS lo exige."
}

setup_bhttp() {
    read -rp "Puerto BHTTP [$(ssh_svc_get bhttp port)]: " port; port="${port:-$(ssh_svc_get bhttp port)}"
    ssh_svc_set bhttp port "$port"; ssh_svc_set bhttp enabled True
    write_bhttp_server
    cat > /etc/systemd/system/xraypro-bhttp.service <<EOF
[Unit]
Description=XRAYPRO BHTTP -> SSH
After=network.target

[Service]
User=root
ExecStart=/usr/bin/python3 $BASE_DIR/bhttp_server.py $port 127.0.0.1 $(ssh_svc_get openssh port)
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable xraypro-bhttp >/dev/null 2>&1
    systemctl restart xraypro-bhttp 2>/dev/null || true
    ssh_fw_open "$port" tcp
    ok "BHTTP en puerto $port -> SSH."
}

ssh_status() {
    echo "Servicios SSH / túneles:"
    for svc in openssh dropbear stunnel sslh ws wss udpgw slowdns bhttp; do
        local port; port="$(ssh_svc_get "$svc" port)"
        local en; en="$(ssh_svc_get "$svc" enabled)"
        local estado="apagado"
        case "$svc" in
            openssh) systemctl is-active --quiet ssh 2>/dev/null && estado="activo" ;;
            dropbear) systemctl is-active --quiet dropbear 2>/dev/null && estado="activo" ;;
            stunnel) systemctl is-active --quiet stunnel4 2>/dev/null && estado="activo" ;;
            sslh) systemctl is-active --quiet sslh 2>/dev/null && estado="activo" ;;
            ws) systemctl is-active --quiet xraypro-ws 2>/dev/null && estado="activo" ;;
            udpgw) systemctl is-active --quiet xraypro-udpgw 2>/dev/null && estado="activo" ;;
            slowdns) systemctl is-active --quiet xraypro-slowdns 2>/dev/null && estado="activo" ;;
            bhttp) systemctl is-active --quiet xraypro-bhttp 2>/dev/null && estado="activo" ;;
        esac
        echo "  $svc: puerto $port  ($estado)"
    done
    local n; n="$(python3 -c "import json;print(len(json.load(open('$DATA_FILE'))['ssh']['users']))")"
    echo "Usuarios SSH: $n"
}

# ---------- puertos editables / multipuerto ----------
# Cada servicio guarda "ports": [..] (y "port" = el primero,
# por compatibilidad). WSS = WebSocket envuelto en SSL
# (Stunnel -> proxy WS -> SSH).

ssh_ports_get() {  # clave -> "8080,8880"
    python3 -c "import json;d=json.load(open('$DATA_FILE'));s=d['ssh']['services']['$1'];print(','.join(str(p) for p in s.get('ports',[s.get('port',0)])))"
}

ssh_ports_set() {  # clave "8080,8880"
    python3 - "$DATA_FILE" "$1" "$2" <<'PY'
import json, sys
f, clave, lista = sys.argv[1], sys.argv[2], sys.argv[3]
puertos = [int(p) for p in lista.replace(" ", "").split(",") if p.isdigit()]
data = json.load(open(f))
s = data["ssh"]["services"][clave]
s["ports"] = puertos
s["port"] = puertos[0] if puertos else 0
json.dump(data, open(f, "w"), indent=2)
PY
}

ssh_ask_ports() {  # clave -> eco de la lista elegida
    local actual; actual="$(ssh_ports_get "$1")"
    read -rp "Puertos (separados por coma) [$actual]: " lista
    lista="${lista:-$actual}"
    echo "$lista"
}

gen_stunnel_conf() {
    mkdir -p /etc/stunnel
    if [[ ! -f /etc/stunnel/xraypro.pem ]]; then
        openssl req -x509 -newkey rsa:2048 -nodes -keyout /tmp/xp_key.pem \
            -out /tmp/xp_cert.pem -days 3650 -subj "/CN=$(server_address)" >/dev/null 2>&1
        cat /tmp/xp_cert.pem /tmp/xp_key.pem > /etc/stunnel/xraypro.pem
        rm -f /tmp/xp_key.pem /tmp/xp_cert.pem
    fi
    {
        echo "cert = /etc/stunnel/xraypro.pem"
        echo "client = no"
        local i=1
        for p in $(ssh_ports_get stunnel | tr ',' ' '); do
            echo "[ssh-ssl-$i]"
            echo "accept = $p"
            echo "connect = 127.0.0.1:$(ssh_svc_get openssh port)"
            i=$((i+1))
        done
        i=1
        for p in $(ssh_ports_get wss | tr ',' ' '); do
            echo "[ws-ssl-$i]"
            echo "accept = $p"
            echo "connect = 127.0.0.1:$(ssh_svc_get ws port)"
            i=$((i+1))
        done
    } > /etc/stunnel/xraypro.conf
    systemctl restart stunnel4 2>/dev/null || true
}

setup_openssh() {
    local lista; lista="$(ssh_ask_ports openssh)"
    ssh_ports_set openssh "$lista"
    mkdir -p /etc/ssh/sshd_config.d
    {
        for p in $(echo "$lista" | tr ',' ' '); do echo "Port $p"; done
        echo "PasswordAuthentication yes"
        echo "PermitRootLogin prohibit-password"
        echo "MaxSessions 10"
        echo "ClientAliveInterval 60"
    } > /etc/ssh/sshd_config.d/xraypro.conf
    for p in $(echo "$lista" | tr ',' ' '); do ssh_fw_open "$p" tcp; done
    systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null || true
    ok "OpenSSH en puertos: $lista"
}

setup_dropbear() {
    ssh_apt dropbear
    local lista; lista="$(ssh_ask_ports dropbear)"
    ssh_ports_set dropbear "$lista"; ssh_svc_set dropbear enabled True
    local primero; primero="$(echo "$lista" | cut -d, -f1)"
    local extra=""
    for p in $(echo "$lista" | tr ',' ' '); do
        [[ "$p" != "$primero" ]] && extra="$extra -p $p"
    done
    cat > /etc/default/dropbear <<EOF
NO_START=0
DROPBEAR_PORT=$primero
DROPBEAR_EXTRA_ARGS="-w -g$extra"
DROPBEAR_BANNER=""
EOF
    for p in $(echo "$lista" | tr ',' ' '); do ssh_fw_open "$p" tcp; done
    systemctl enable dropbear >/dev/null 2>&1
    systemctl restart dropbear 2>/dev/null || true
    ok "Dropbear en puertos: $lista"
}

setup_stunnel() {
    ssh_apt stunnel4
    local lista; lista="$(ssh_ask_ports stunnel)"
    ssh_ports_set stunnel "$lista"; ssh_svc_set stunnel enabled True
    gen_stunnel_conf
    for p in $(echo "$lista" | tr ',' ' '); do ssh_fw_open "$p" tcp; done
    systemctl enable stunnel4 >/dev/null 2>&1
    ok "Stunnel (SSL) en puertos: $lista -> SSH"
}

setup_wss() {
    ssh_apt stunnel4
    local lista; lista="$(ssh_ask_ports wss)"
    ssh_ports_set wss "$lista"; ssh_svc_set wss enabled True
    # WSS necesita el proxy WS corriendo
    if ! systemctl is-active --quiet xraypro-ws 2>/dev/null; then
        setup_ws
    fi
    gen_stunnel_conf
    for p in $(echo "$lista" | tr ',' ' '); do ssh_fw_open "$p" tcp; done
    systemctl enable stunnel4 >/dev/null 2>&1
    ok "WebSocket+SSL (WSS) en puertos: $lista -> WS -> SSH"
}

setup_ws() {
    local lista; lista="$(ssh_ask_ports ws)"
    ssh_ports_set ws "$lista"; ssh_svc_set ws enabled True
    write_ws_proxy
    cat > /etc/systemd/system/xraypro-ws.service <<EOF
[Unit]
Description=XRAYPRO WebSocket -> SSH
After=network.target

[Service]
User=root
ExecStart=/usr/bin/python3 $BASE_DIR/ws_proxy.py $lista 127.0.0.1 $(ssh_svc_get openssh port)
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable xraypro-ws >/dev/null 2>&1
    systemctl restart xraypro-ws 2>/dev/null || true
    for p in $(echo "$lista" | tr ',' ' '); do ssh_fw_open "$p" tcp; done
    ok "WebSocket en puertos: $lista -> SSH"
}

setup_sslh() {
    ssh_apt sslh
    local lista; lista="$(ssh_ask_ports sslh)"
    ssh_ports_set sslh "$lista"; ssh_svc_set sslh enabled True
    local primero; primero="$(echo "$lista" | cut -d, -f1)"
    cat > /etc/sslh.cfg <<EOF
verbose: 0;
foreground: true;
inetd: false;
numeric: true;
transparent: false;
timeout: 2;
user: "root";
pidfile: "/var/run/sslh.pid";
listen:
(
    { host: "0.0.0.0"; port: "$primero"; }
);
protocols:
(
    { name: "ssh"; service: "ssh"; host: "127.0.0.1"; port: "$(ssh_svc_get openssh port)"; },
    { name: "ssl"; service: "ssl"; host: "127.0.0.1"; port: "$(ssh_svc_get stunnel port)"; },
    { name: "http"; service: "http"; host: "127.0.0.1"; port: "$(ssh_svc_get ws port)"; }
);
EOF
    ssh_fw_open "$primero" tcp
    systemctl enable sslh >/dev/null 2>&1
    systemctl restart sslh 2>/dev/null || true
    ok "SSLH en puerto $primero (SSH+SSL+HTTP en uno)."
}

ssh_proto_unit() {
    case "$1" in
        openssh) echo "ssh" ;; dropbear) echo "dropbear" ;;
        stunnel) echo "stunnel4" ;; sslh) echo "sslh" ;;
        ws) echo "xraypro-ws" ;; udpgw) echo "xraypro-udpgw" ;;
        slowdns) echo "xraypro-slowdns" ;; bhttp) echo "xraypro-bhttp" ;;
        wss) echo "stunnel4" ;;
    esac
}

ssh_proto_setup() {
    case "$1" in
        openssh) setup_openssh ;; dropbear) setup_dropbear ;;
        stunnel) setup_stunnel ;; sslh) setup_sslh ;;
        ws) setup_ws ;; udpgw) setup_udpgw ;;
        slowdns) setup_slowdns ;; bhttp) setup_bhttp ;; wss) setup_wss ;;
    esac
}

render_ssh_menu() {
    local estados=""
    for svc in openssh dropbear stunnel sslh ws wss udpgw slowdns bhttp; do
        estados="$estados $svc:$(systemctl is-active "$(ssh_proto_unit "$svc")" 2>/dev/null)"
    done
    python3 - "$DATA_FILE" "$estados" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
estados = dict(p.split(":") for p in sys.argv[2].split())
svc = data.get("ssh", {}).get("services", {})
CYAN = "\033[0;36m"; YELLOW = "\033[0;33m"; GREEN = "\033[0;32m"
MAGENTA = "\033[0;35m"; RED = "\033[0;31m"; BOLD = "\033[1m"; OFF = "\033[0m"
GREY = "\033[0;37m"

def top(color, title):
    print(f"{color}╭─{BOLD} {title} {OFF}{color}" + "─" * 46 + f"{OFF}")

def line(color, text):
    print(f"{color}│{OFF} \033[1;37m{text}{OFF}")

def bottom(color):
    print(f"{color}╰" + "─" * 53 + f"{OFF}")

n_users = len(data.get("ssh", {}).get("users", []))
print(f"  {BOLD}{CYAN}SSH / TÚNELES{OFF}   {GREY}Usuarios SSH: {n_users}{OFF}")
print()
top(GREEN, "USUARIOS SSH")
for o in ["1) Crear usuario SSH", "2) Listar usuarios SSH",
          "3) Renovar usuario SSH", "4) Cambiar contraseña",
          "5) Bloquear / desbloquear", "6) Borrar usuario SSH",
          "7) Ver conectados"]:
    line(GREEN, o)
bottom(GREEN)
top(YELLOW, "PROTOCOLOS DE CONEXIÓN")
nombres = [("openssh", "OpenSSH"), ("dropbear", "Dropbear"),
           ("stunnel", "Stunnel (SSL)"), ("sslh", "SSLH multiplexor"),
           ("ws", "WebSocket"), ("udpgw", "UDPGW"),
           ("slowdns", "SlowDNS"), ("bhttp", "BHTTP"), ("wss", "WebSocket+SSL")]
for i, (clave, nombre) in enumerate(nombres, 11):
    activo = estados.get(clave) == "active"
    marca = f"{GREEN}● activo{OFF}" if activo else f"{RED}○ apagado{OFF}"
    puertos = ",".join(str(p) for p in svc.get(clave, {}).get("ports", [svc.get(clave, {}).get("port", "-")]))
    line(YELLOW, f"{i}) {nombre:<18} :{puertos:<14} {marca}")
bottom(YELLOW)
print("  0) Volver al menú principal")
PY
}

ssh_proto_menu() {  # clave nombre
    local clave="$1" nombre="$2" unit; unit="$(ssh_proto_unit "$clave")"
    while true; do
        local estado; estado="$(systemctl is-active "$unit" 2>/dev/null)"
        local marca="○ apagado"; [[ "$estado" == "active" ]] && marca="● activo"
        echo
        echo "╭─ $nombre ─────────────────────────────"
        echo "│  Estado: $marca   Puertos: $(ssh_ports_get "$clave")"
        echo "│  1) Configurar / instalar"
        echo "│  2) Editar puertos"
        echo "│  3) Encender"
        echo "│  4) Apagar"
        echo "│  5) Ver estado (systemctl)"
        echo "╰───────────────────────────────────────"
        echo "  0) Volver"
        read -rp "Elige: " op
        case "$op" in
            1) ssh_proto_setup "$clave" ;;
            2) ssh_proto_setup "$clave" ;;
            3) systemctl start "$unit" 2>/dev/null && ok "$nombre encendido." || err "No arrancó; configúralo primero (opción 1)." ;;
            4) systemctl stop "$unit" 2>/dev/null; ok "$nombre apagado." ;;
            5) systemctl status "$unit" --no-pager 2>/dev/null | head -12 ;;
            0) break ;;
            *) err "Opción no válida." ;;
        esac
    done
}

ssh_menu() {
    ssh_init_data
    while true; do
        render_ssh_menu
        read -rp "Elige: " op
        case "$op" in
            1) ssh_create_user ;; 2) ssh_list_users ;; 3) ssh_renew_user ;;
            4) ssh_change_pass ;; 5) ssh_toggle_user ;; 6) ssh_delete_user ;;
            7) ssh_connected ;;
            11) ssh_proto_menu openssh "OpenSSH" ;;
            12) ssh_proto_menu dropbear "Dropbear" ;;
            13) ssh_proto_menu stunnel "Stunnel (SSL)" ;;
            14) ssh_proto_menu sslh "SSLH multiplexor" ;;
            15) ssh_proto_menu ws "WebSocket" ;;
            16) ssh_proto_menu udpgw "UDPGW" ;;
            17) ssh_proto_menu slowdns "SlowDNS" ;;
            18) ssh_proto_menu bhttp "BHTTP" ;;
            19) ssh_proto_menu wss "WebSocket+SSL (WSS)" ;;
            0) break ;;
            *) err "Opción no válida." ;;
        esac
    done
}

# ---------- menú ----------
# Diseño B: tarjetas por sección con recuadros de colores.
render_main() {
    local xray_st check_st total_users ip
    xray_st="$(systemctl is-active xray 2>/dev/null)"
    check_st="$(systemctl is-active xraypro-check 2>/dev/null)"
    total_users="$(python3 -c "import json;print(sum(len(i['clients']) for i in json.load(open('$DATA_FILE'))['inbounds']))" 2>/dev/null)"
    ip="$(curl -s -4 --max-time 3 https://api.ipify.org || echo '?')"
    python3 - "$ip" "$total_users" "$(py_get checkPort)" "$xray_st" "$check_st" <<'PY'
import sys
ip, users, port, xray_st, check_st = sys.argv[1:6]
CYAN = "\033[0;36m"; YELLOW = "\033[0;33m"; GREEN = "\033[0;32m"
MAGENTA = "\033[0;35m"; RED = "\033[0;31m"; BOLD = "\033[1m"; OFF = "\033[0m"
GREY = "\033[0;37m"; WHITE = "\033[1;37m"

def top(color, title):
    print(f"{color}╭─{BOLD} {title} {OFF}{color}" + "─" * 46 + f"{OFF}")

def line(color, text):
    print(f"{color}│{OFF} {WHITE}{text}{OFF}")

def bottom(color):
    print(f"{color}╰" + "─" * 53 + f"{OFF}")

def center(text, color):
    left = max(0, (54 - len(text)) // 2)
    print(" " * left + f"{BOLD}{color}{text}{OFF}")

print()
center("X R A Y P R O", CYAN)
center("Panel Xray + SSH por terminal", GREY)
center(f"IP {ip} · Usuarios: {users} · Chequeo :{port}", CYAN)
print("─" * 54)
def st(s):
    return f"{GREEN}● activo{OFF}" if s == "active" else f"{RED}○ caído{OFF}"
print(f"  {WHITE}Xray:{OFF} {st(xray_st)}    {WHITE}Chequeo UUID:{OFF} {st(check_st)}")
print()
top(CYAN, "MENÚ PRINCIPAL")
line(CYAN, "1) ⚙  Servicio")
line(CYAN, "2) 🔌 Inbounds")
line(CYAN, "3) 👥 Usuarios UUID")
line(CYAN, "4) 🔐 SSH y protocolos de conexión")
line(CYAN, "5) ✨ Extras")
bottom(CYAN)
print(f"  {WHITE}0) Salir{OFF}")
PY
}

render_submenu() {  # color titulo opcion1 opcion2...
    local color="$1" titulo="$2"; shift 2
    python3 - "$color" "$titulo" "$@" <<'PY'
import sys
color, titulo, opts = sys.argv[1], sys.argv[2], sys.argv[3:]
COLORES = {"cyan": "\033[0;36m", "yellow": "\033[0;33m", "green": "\033[0;32m",
           "magenta": "\033[0;35m", "red": "\033[0;31m"}
C = COLORES.get(color, "\033[0;36m")
BOLD = "\033[1m"; OFF = "\033[0m"; WHITE = "\033[1;37m"
print()
print(f"{C}╭─{BOLD} {titulo} {OFF}{C}" + "─" * 46 + f"{OFF}")
for o in opts:
    print(f"{C}│{OFF} {WHITE}{o}{OFF}")
print(f"{C}╰" + "─" * 53 + f"{OFF}")
print(f"  {WHITE}0) Volver{OFF}")
PY
}

submenu_servicio() {
    while true; do
        render_submenu cyan "SERVICIO" \
            "1) Estado del servicio" \
            "2) Reiniciar servicios" \
            "3) Actualizar núcleo Xray"
        read -rp "Elige: " op
        case "$op" in
            1) svc_status; pause ;; 2) systemctl restart xray xraypro-check; ok "Servicios reiniciados." ;; 3) update_xray; pause ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
    done
}

submenu_inbounds() {
    while true; do
        render_submenu yellow "INBOUNDS" \
            "1) Crear inbound" \
            "2) Listar inbounds" \
            "3) Borrar inbound"
        read -rp "Elige: " op
        case "$op" in
            1) create_inbound; pause ;; 2) list_inbounds; pause ;; 3) delete_inbound; pause ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
    done
}

submenu_usuarios() {
    while true; do
        render_submenu green "USUARIOS UUID" \
            "1) Crear usuario (UUID, días y GB)" \
            "2) Listar usuarios (días y GB)" \
            "3) Renovar usuario (sumar días)" \
            "4) Cambiar GB de un usuario" \
            "5) Activar / deshabilitar usuario" \
            "6) Borrar usuario" \
            "7) Ver enlace de conexión"
        read -rp "Elige: " op
        case "$op" in
            1) add_user; pause ;; 2) list_users; pause ;; 3) renew_user; pause ;;
            4) change_gb; pause ;; 5) toggle_user; pause ;; 6) delete_user; pause ;;
            7) show_link; pause ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
    done
}

submenu_extras() {
    while true; do
        render_submenu magenta "EXTRAS" \
            "1) Bot de Telegram" \
            "2) Dominio del servidor" \
            "3) Cambiar puerto de chequeo UUID" \
            "4) Respaldar datos" \
            "5) Restaurar respaldo" \
            "6) Desinstalar XRAYPRO" \
            "7) Actualizar XRAYPRO (menú)"
        read -rp "Elige: " op
        case "$op" in
            1) telegram_menu; pause ;; 2) set_domain; pause ;; 3) change_check_port; pause ;;
            4) backup_data; pause ;; 5) restore_data; pause ;; 6) uninstall_all ;;
            7) self_update ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
    done
}

menu() {
    while true; do
        render_main
        read -rp "Elige una opción: " choice
        case "$choice" in
            1) submenu_servicio ;;
            2) submenu_inbounds ;;
            3) submenu_usuarios ;;
            4) ssh_menu ;;
            5) submenu_extras ;;
            0) break ;;
            *) err "Opción no válida." ;;
        esac
    done
}

# ---------- entrada ----------
case "${1:-}" in
    expire-now) init_data; expire_now ;;
    refresh-services)
        init_data; write_check_server; write_bot
        systemctl restart xraypro-check xraypro-bot 2>/dev/null || true
        ;;
    install)    install_all ;;
    menu|"")
        if [[ ! -f "$DATA_FILE" || ! -x "$XRAY_BIN" ]]; then
            install_all
        fi
        menu
        ;;
    *) echo "Uso: xraypro [install|menu]"; exit 1 ;;
esac
