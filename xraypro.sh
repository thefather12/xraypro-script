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
XRAYPRO_VERSION="5.58"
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
    if not isinstance(cur, dict):
        cur = ""; break
    cur = cur.get(part, "")
print(cur if cur is not None else "")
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
    cat > "$BASE_DIR/check_server.py" <<'PYEOF'
import json, os, subprocess, sys
from datetime import date
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 89
DATA = sys.argv[2] if len(sys.argv) > 2 else "/etc/xraypro/users.json"

def load():
    try:
        return json.load(open(DATA))
    except Exception:
        return {"inbounds": [], "ssh": {"users": []}}

def dias(fecha):
    if not fecha:
        return 3650
    if isinstance(fecha, (int, float)):
        return max(0, int((fecha - __import__("time").time()) // 86400))
    try:
        y, m, d = map(int, str(fecha).split("-"))
        return (date(y, m, d) - date.today()).days
    except Exception:
        return 0

def conexiones(nombre):
    try:
        out = subprocess.run(["pgrep", "-c", "-u", nombre], capture_output=True, text=True)
        return int(out.stdout.strip() or 0)
    except Exception:
        return 0

def info_ssh(nombre):
    for u in load().get("ssh", {}).get("users", []):
        if u.get("name") == nombre:
            d = dias(u.get("expiry"))
            activo = bool(u.get("enable", True)) and d > 0
            return {
                "username": nombre,
                "status": "active" if activo else "expired",
                "expiration_date": u.get("expiry") or "",
                "expiration_days": d,
                "limit_connections": u.get("maxConn", 1),
                "count_connections": conexiones(nombre),
                "online": conexiones(nombre) > 0,
            }
    return None

def info_uuid(uuid):
    for ib in load().get("inbounds", []):
        for c in ib.get("clients", []):
            if c.get("uuid") == uuid:
                if not c.get("enable", True):
                    return {"days": 0, "found": True, "status": "disabled"}
                d = dias(c.get("expiry"))
                return {"days": d, "found": True, "status": "active" if d > 0 else "expired"}
    return {"days": 0, "found": False, "status": "not_found"}

class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send_json(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        if u.path.rstrip("/") in ("/checkUser", "/checkuser"):
            nombre = (q.get("user") or [""])[0]
            info = info_ssh(nombre)
            if info:
                self.send_json(info)
            else:
                self.send_json({"error": "user not found", "username": nombre}, 404)
            return
        if "user" in q:
            info = info_ssh(q["user"][0])
            self.send_json(info or {"error": "user not found"}, 200 if info else 404)
            return
        uuid = (q.get("uuid") or [""])[0]
        self.send_json(info_uuid(uuid))

    def do_POST(self):
        u = urlparse(self.path)
        try:
            n = int(self.headers.get("Content-Length") or 0)
            datos = json.loads(self.rfile.read(n) or b"{}")
        except Exception:
            datos = {}
        if u.path.rstrip("/") in ("/checkUser", "/checkuser"):
            nombre = datos.get("user") or datos.get("username") or ""
            info = info_ssh(nombre)
            if info:
                self.send_json(info)
            else:
                self.send_json({"error": "user not found", "username": nombre}, 404)
            return
        uuid = datos.get("uuid") or ""
        self.send_json(info_uuid(uuid))

if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
PYEOF
    chmod 755 "$BASE_DIR/check_server.py"
    cat > /etc/systemd/system/xraypro-check.service <<EOF
[Unit]
Description=XRAYPRO check server (UUID + CheckUser SSH)
After=network.target

[Service]
User=root
ExecCondition=/usr/bin/test ! -f $BASE_DIR/panel_mode
ExecStart=/usr/bin/python3 $BASE_DIR/check_server.py $(py_get checkPort) $DATA_FILE
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    if [[ -f "$BASE_DIR/panel_mode" ]]; then
        systemctl disable xraypro-check >/dev/null 2>&1 || true
    else
        systemctl enable xraypro-check >/dev/null 2>&1
    fi
}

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
                 "sniffing": {"enabled": bool(ib.get("sniffing", 0)), "destOverride": ["http", "tls", "quic"]}}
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
                stream["grpcSettings"] = {"serviceName": ib.get("serviceName") or ib.get("host", "") or "grpc"}
            elif net == "httpupgrade":
                stream["httpupgradeSettings"] = {"host": ib.get("host", ""), "path": ib.get("path", "/")}
            elif net == "mkcp":
                stream["kcpSettings"] = {"header": {"type": "none"}}
            if sec == "reality":
                dest = ib.get("realityDest", "www.microsoft.com:443")
                stream["realitySettings"] = {
                    "show": False, "dest": dest, "xver": 0,
                    "serverNames": [ib.get("sni") or dest.rsplit(":", 1)[0]],
                    "privateKey": ib.get("realityPrivateKey", ""),
                    "shortIds": [ib.get("realityShortId", "")]}
            elif sec == "tls":
                _tls = {"certificates": [{
                    "certificateFile": f"/etc/xraypro/certs/{ib['tag']}.crt",
                    "keyFile": f"/etc/xraypro/certs/{ib['tag']}.key"}]}
                if ib.get("alpn"): _tls["alpn"] = [a.strip() for a in ib["alpn"].split(",") if a.strip()]
                if ib.get("sni"): _tls["serverName"] = ib["sni"]
                if ib.get("tlsMin"): _tls["minVersion"] = ib["tlsMin"]
                if ib.get("tlsMax"): _tls["maxVersion"] = ib["tlsMax"]
                stream["tlsSettings"] = _tls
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
             "tls": "tls" if sec == "tls" else "", "sni": (sni or addr) if sec == "tls" else "",
         "fp": (fp if fp != "none" else "") if sec == "tls" else "",
         "alpn": alpn if sec == "tls" else "",
         "allowInsecure": str(int(ib.get("allowInsecure", 1))) if sec == "tls" else ""}
        return "vmess://" + base64.b64encode(json.dumps(v).encode()).decode()
    if proto == "vless":
        q = f"encryption=none&type={net}&host={host}&path={path}"
        if sec == "reality":
            dest = ib.get("realityDest", "www.microsoft.com:443")
            q += (f"&security=reality&sni={ib.get('sni') or dest.rsplit(':',1)[0]}&fp={ib.get('fingerprint','chrome')}"
                  f"&pbk={ib.get('realityPublicKey','')}&sid={ib.get('realityShortId','')}")
            if ib.get("alpn"): q += f"&alpn={ib['alpn']}"
            if net == "tcp":
                q += "&flow=xtls-rprx-vision"
        elif sec == "tls":
            q += f"&security=tls&sni={ib.get('sni') or addr}&fp={ib.get('fingerprint','chrome')}&allowInsecure={int(ib.get('allowInsecure',1))}"
            if ib.get("alpn"): q += f"&alpn={ib['alpn']}"
        return f"vless://{c['uuid']}@{addr}:{ib['port']}?{q}#{c['name']}"
    if proto == "trojan":
        q = f"type={net}&host={host}&path={path}"
        if sec == "reality":
            dest = ib.get("realityDest", "www.microsoft.com:443")
            q += (f"&security=reality&sni={ib.get('sni') or dest.rsplit(':',1)[0]}&fp={ib.get('fingerprint','chrome')}"
                  f"&pbk={ib.get('realityPublicKey','')}&sid={ib.get('realityShortId','')}")
            if ib.get("alpn"): q += f"&alpn={ib['alpn']}"
        elif sec == "tls":
            q += f"&security=tls&sni={ib.get('sni') or addr}&fp={ib.get('fingerprint','chrome')}&allowInsecure={int(ib.get('allowInsecure',1))}"
            if ib.get("alpn"): q += f"&alpn={ib['alpn']}"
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
SSH_UNITS = {"openssh": "ssh", "dropbear": "dropbear", "stunnel": "xraypro-stunnel",
             "sslh": "sslh", "ws": "xraypro-ws", "wss": "xraypro-stunnel", "udpgw": "xraypro-udpgw",
             "slowdns": "xraypro-slowdns", "bhttp": "xraypro-bhttp",
             "squid": "squid", "openvpn": "openvpn-server@xraypro",
             "udpcustom": "xraypro-udpcustom", "hysteria": "xraypro-hysteria", "tuic": "xraypro-tuic",
             "hcr": "xraypro-hcr",
             "py_simple": "xraypro-py_simple", "py_secured": "xraypro-py_secured",
             "py_direct": "xraypro-py_direct", "py_openvpn": "xraypro-py_openvpn",
             "py_get": "xraypro-py_get", "py_bypass": "xraypro-py_bypass"}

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

telegram_show_version() {
    echo "Versión instalada: $XRAYPRO_VERSION"
    local remota
    remota="$(curl -Ls --max-time 8 "$REPO_RAW/xraypro.sh?v=$(date +%s)" | grep -m1 'XRAYPRO_VERSION=' | cut -d'"' -f2)"
    if [[ -z "$remota" ]]; then
        warn "No se pudo consultar la versión en línea."
    elif [[ "$remota" == "$XRAYPRO_VERSION" ]]; then
        ok "Estás en la versión más nueva."
    else
        warn "Hay una versión nueva: $remota (actualiza con la opción 7)."
    fi
}

# ---------- panel web TX-UI ----------
PANEL_DIR="/usr/local/x-ui"
PANEL_BIN="$PANEL_DIR/x-ui"
PANEL_PORT=8787
PANEL_URL_BIN="https://github.com/thefather12/xraypro/releases/download/v1.0.0/x-ui-turbo"

panel_instalado() { [[ -x "$PANEL_BIN" ]]; }

panel_install() {
    info "Descargando el panel TX-UI..."
    mkdir -p "$PANEL_DIR/bin" /etc/x-ui
    if ! curl -Ls --max-time 300 -o "$PANEL_BIN.tmp" "$PANEL_URL_BIN"; then
        err "No se pudo descargar el panel. Revisa la conexión."
        return
    fi
    mv "$PANEL_BIN.tmp" "$PANEL_BIN"
    chmod +x "$PANEL_BIN"
    # El panel corre su propio Xray desde bin/: se le copia el núcleo actual.
    cp "$XRAY_BIN" "$PANEL_DIR/bin/xray-linux-amd64" 2>/dev/null || true
    chmod +x "$PANEL_DIR/bin/xray-linux-amd64" 2>/dev/null || true
    local xdir; xdir="$(dirname "$XRAY_BIN")"
    cp "$xdir"/geoip.dat "$xdir"/geosite.dat "$PANEL_DIR/bin/" 2>/dev/null || true
    cat > /etc/systemd/system/x-ui.service <<EOF
[Unit]
Description=TX-UI Panel (XRAYPRO)
After=network.target

[Service]
Type=simple
WorkingDirectory=$PANEL_DIR
ExecStart=$PANEL_BIN
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    if [[ ! -f "$BASE_DIR/panel_cred.txt" ]]; then
        local pass; pass="$(tr -dc 'a-zA-Z0-9' < /dev/urandom | head -c 12)"
        "$PANEL_BIN" setting -username admin -password "$pass" -port "$PANEL_PORT" >/dev/null 2>&1
        printf 'usuario=admin\ncontrasena=%s\npuerto=%s\n' "$pass" "$PANEL_PORT" > "$BASE_DIR/panel_cred.txt"
        chmod 600 "$BASE_DIR/panel_cred.txt"
    fi
    ok "Panel TX-UI instalado. Enciéndelo con la opción 2 (modo panel)."
    panel_estado
}

panel_encender() {
    panel_instalado || { err "Primero instala el panel (opción 1)."; return; }
    touch "$BASE_DIR/panel_mode"
    systemctl stop xray 2>/dev/null || true
    systemctl stop xraypro-check 2>/dev/null || true
    systemctl disable xray xraypro-check >/dev/null 2>&1 || true
    systemctl enable x-ui >/dev/null 2>&1
    systemctl restart x-ui 2>/dev/null || true
    ssh_fw_open "$PANEL_PORT" tcp
    sleep 2
    if systemctl is-active --quiet x-ui; then
        local prueba; prueba="$(curl -s --max-time 4 "http://127.0.0.1:89/?uuid=prueba")"
        if [[ "$prueba" == *'"found"'* ]]; then
            ok "Modo panel ACTIVO: TX-UI manda en Xray y responde el chequeo UUID en el 89."
        else
            warn "El panel arrancó, pero el 89 aún no responde como panel: $prueba"
            ss -ltnp 2>/dev/null | grep ":89 " | head -2
            warn "Si lo ocupa xraypro-check: systemctl stop xraypro-check && systemctl restart x-ui"
        fi
    else
        err "El panel no arrancó. Registro:"
        journalctl -u x-ui -n 8 --no-pager 2>/dev/null | tail -8
    fi
    panel_estado
}

panel_apagar() {
    rm -f "$BASE_DIR/panel_mode"
    systemctl stop x-ui 2>/dev/null || true
    systemctl enable xray xraypro-check >/dev/null 2>&1 || true
    systemctl disable x-ui >/dev/null 2>&1 || true
    ok "Modo panel apagado. El script vuelve a mandar en Xray."
    apply_config
}

panel_url() {
    local d=""
    [[ -f "$BASE_DIR/panel_domain.txt" ]] && d="$(cat "$BASE_DIR/panel_domain.txt")"
    local ruta=""
    [[ -f "$BASE_DIR/panel_path.txt" ]] && ruta="$(cat "$BASE_DIR/panel_path.txt")"
    if [[ -n "$d" && -f "/etc/letsencrypt/live/$d/fullchain.pem" ]]; then
        echo "https://$d:$PANEL_PORT$ruta"
    else
        echo "http://$(server_address):$PANEL_PORT$ruta"
    fi
}

panel_estado() {
    local est modo="script"
    est="$(systemctl is-active x-ui 2>/dev/null)"
    panel_mode_on && modo="panel"
    local usuario="—" contra="—"
    if [[ -f "$BASE_DIR/panel_cred.txt" ]]; then
        usuario="$(grep -m1 '^usuario=' "$BASE_DIR/panel_cred.txt" | cut -d= -f2)"
        contra="$(grep -m1 '^contrasena=' "$BASE_DIR/panel_cred.txt" | cut -d= -f2)"
    fi
    render_card cyan "PANEL WEB TX-UI" \
        "Estado:  $(marca_estado "$est")" \
        "Modo Xray: $modo" \
        "URL: $(panel_url)" \
        "Usuario: $usuario" \
        "Contraseña: $contra" \
        "Chequeo UUID: puerto 89 (lo responde el panel en modo panel)"
}

panel_pass() {
    panel_instalado || { err "Primero instala el panel (opción 1)."; return; }
    local pass; pass="$(tr -dc 'a-zA-Z0-9' < /dev/urandom | head -c 12)"
    "$PANEL_BIN" setting -username admin -password "$pass" >/dev/null 2>&1
    printf 'usuario=admin\ncontrasena=%s\npuerto=%s\n' "$pass" "$PANEL_PORT" > "$BASE_DIR/panel_cred.txt"
    chmod 600 "$BASE_DIR/panel_cred.txt"
    systemctl restart x-ui 2>/dev/null || true
    ok "Contraseña nueva del panel: $pass"
}

panel_https() {
    panel_instalado || { err "Primero instala el panel (opción 1)."; return; }
    local dominio_def dominio
    dominio_def="$(py_get domain 2>/dev/null)"
    read -rp "Dominio del panel [$dominio_def]: " dominio
    dominio="${dominio:-$dominio_def}"
    [[ -z "$dominio" ]] && { err "Escribe el dominio que apunta a esta VPS."; return; }
    local ip_srv ip_dom
    ip_srv="$(server_address)"
    ip_dom="$(curl -s --max-time 6 "https://dns.google/resolve?name=$dominio&type=A" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(next((a["data"] for a in d.get("Answer",[]) if a["type"]==1), ""))' 2>/dev/null)"
    if [[ -n "$ip_dom" && "$ip_dom" != "$ip_srv" ]]; then
        warn "Ojo: $dominio resuelve a $ip_dom y esta VPS es $ip_srv. El certificado fallará si el dominio no apunta aquí."
        read -rp "¿Seguir de todos modos? (s/n) [n]: " r; r="${r:-n}"
        [[ "$r" != "s" ]] && return
    fi
    ssh_apt certbot
    info "Pidiendo el certificado a Let's Encrypt (el panel y el WebSocket se pausan unos segundos)..."
    local ws_on=0 xui_on=0
    systemctl is-active --quiet xraypro-ws 2>/dev/null && ws_on=1
    systemctl is-active --quiet x-ui 2>/dev/null && xui_on=1
    systemctl stop xraypro-ws 2>/dev/null || true
    systemctl stop x-ui 2>/dev/null || true
    systemctl stop xray 2>/dev/null || true
    # Liberar el puerto 80: detener el servicio dueño del proceso que lo ocupa
    local svc80=""
    local pid80; pid80="$(ss -ltnp 2>/dev/null | grep ':80 ' | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2)"
    if [[ -n "$pid80" ]]; then
        svc80="$(grep -aoE '[A-Za-z0-9_.@-]+\.service' /proc/"$pid80"/cgroup 2>/dev/null | head -1)"
        info "El puerto 80 lo ocupa $(ps -p "$pid80" -o comm= 2>/dev/null) (pid $pid80${svc80:+, servicio $svc80}). Lo pauso un momento..."
        if [[ -n "$svc80" ]]; then
            systemctl stop "$svc80" 2>/dev/null || true
        fi
        kill "$pid80" 2>/dev/null || true
        sleep 2
        if ss -ltn 2>/dev/null | grep -q ':80 '; then
            kill -9 "$pid80" 2>/dev/null || true
            sleep 2
        fi
    fi
    local i
    for i in 1 2 3 4 5 6 7 8 9 10; do
        ss -ltn 2>/dev/null | grep -q ':80 ' || break
        sleep 1
    done
    certbot certonly --standalone -d "$dominio" --agree-tos --register-unsafely-without-email -n --keep-until-expiring
    local rc=$?
    [[ "$ws_on" == "1" ]] && systemctl restart xraypro-ws 2>/dev/null || true
    [[ -n "$svc80" && "$svc80" != "xraypro-ws.service" && "$svc80" != "x-ui.service" ]] && systemctl restart "$svc80" 2>/dev/null || true
    if [[ $rc -ne 0 || ! -f "/etc/letsencrypt/live/$dominio/fullchain.pem" ]]; then
        err "No se pudo obtener el certificado. Revisa que el dominio apunte a esta VPS y que el puerto 80 esté libre."
        [[ "$xui_on" == "1" ]] && systemctl restart x-ui 2>/dev/null || true
        return
    fi
    "$PANEL_BIN" cert --cert "/etc/letsencrypt/live/$dominio/fullchain.pem" --key "/etc/letsencrypt/live/$dominio/privkey.pem" >/dev/null 2>&1
    mkdir -p /etc/letsencrypt/renewal-hooks/deploy
    cat > /etc/letsencrypt/renewal-hooks/deploy/xraypro-panel.sh <<'HOOK'
#!/bin/bash
systemctl restart x-ui 2>/dev/null || true
HOOK
    chmod +x /etc/letsencrypt/renewal-hooks/deploy/xraypro-panel.sh
    echo "$dominio" > "$BASE_DIR/panel_domain.txt"
    python3 - "$DATA_FILE" "$dominio" <<'PYEOF'
import json, sys
f, d = sys.argv[1], sys.argv[2]
try:
    data = json.load(open(f)); data["domain"] = d
    json.dump(data, open(f, "w"), indent=2)
except Exception:
    pass
PYEOF
    systemctl restart x-ui 2>/dev/null || true
    sleep 2
    if curl -sk --max-time 5 -o /dev/null "https://127.0.0.1:$PANEL_PORT/"; then
        ok "HTTPS activo: entra por https://$dominio:$PANEL_PORT (se renueva solo cada 60 días)."
    else
        warn "Certificado instalado, pero el panel no respondió en HTTPS local. Revisa el estado (opción 4)."
    fi
    panel_estado
}

panel_ruta() {
    panel_instalado || { err "Primero instala el panel (opción 1)."; return; }
    local ruta; ruta="/tx-$(tr -dc 'a-z0-9' < /dev/urandom | head -c 10)/"
    "$PANEL_BIN" setting -webBasePath "$ruta" >/dev/null 2>&1
    echo "$ruta" > "$BASE_DIR/panel_path.txt"
    systemctl restart x-ui 2>/dev/null || true
    sleep 2
    ok "Ruta secreta aplicada. La nueva dirección del panel es:"
    echo "   $(panel_url)"
    warn "Guarda esa dirección: sin la ruta secreta el panel no abre."
}

# ---------- panel principal XPanel (Laravel + sing-box) ----------
# XPanel queda como panel alterno (su núcleo es ionCube cerrado);
# TURBO PANEL propio es el principal y TX-UI el anterior/alterno. Instala nginx+MariaDB+PHP8.1
# y maneja usuarios SSH/sing-box; puede chocar en 80/443 con inbounds del
# script. Los datos del modo script (BASE_DIR) no se tocan.
XPANEL_INSTALL_URL="https://raw.githubusercontent.com/xpanel-cp/XPanel-SSH-User-Management/master/install.sh"

xpanel_instalado() { [[ -d /var/www/html/app ]] || systemctl list-unit-files 2>/dev/null | grep -q '^checkuser89'; }

xpanel_checkuser_install() {
    mkdir -p /opt/xraypro-checkuser89
    cat > /opt/xraypro-checkuser89/checkuser.php <<'PHP'
<?php
header('Content-Type: application/json');
$uuid = trim($_GET['uuid'] ?? '');
if ($uuid === '') { echo json_encode(['days'=>0]); exit; }
$envFile = getenv('XPANEL_ENV') ?: '';
if (!$envFile) { foreach (['/var/www/html/app/.env','/var/www/html/.env','/var/www/xpanel/.env'] as $c) { if (is_file($c)) { $envFile=$c; break; } } }
$env = [];
if ($envFile && is_file($envFile)) { foreach (file($envFile, FILE_IGNORE_NEW_LINES) as $line) { if (preg_match('/^\s*([A-Z_]+)\s*=\s*(.*)$/', $line, $m)) $env[$m[1]] = trim($m[2], "\"'"); } }
try {
    if (($env['DB_CONNECTION'] ?? 'mysql') === 'sqlite') { $pdo = new PDO('sqlite:'.($env['DB_DATABASE'] ?? '')); }
    else { $pdo = new PDO('mysql:host='.($env['DB_HOST'] ?? '127.0.0.1').';port='.($env['DB_PORT'] ?? '3306').';dbname='.($env['DB_DATABASE'] ?? ''), $env['DB_USERNAME'] ?? '', $env['DB_PASSWORD'] ?? '', [PDO::ATTR_TIMEOUT=>3]); }
    $pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
    $st = $pdo->query("SELECT end_date, status, detail_sb FROM singboxes");
    $days = 0;
    foreach ($st as $row) {
        $d = json_decode($row['detail_sb'] ?? '', true);
        if (!is_array($d) || strcasecmp((string)($d['uuid'] ?? ''), $uuid) !== 0) continue;
        if (strtolower((string)$row['status']) !== 'active') { $days = 0; break; }
        $end = trim((string)($row['end_date'] ?? ''));
        if ($end === '' || $end === '0000-00-00') { $days = 3650; break; }
        $days = max(0, (int)floor((strtotime($end.' 23:59:59') - time()) / 86400));
        break;
    }
    echo json_encode(['days' => $days]);
} catch (Throwable $e) { echo json_encode(['days' => 0]); }
PHP
    local phpbin; phpbin="$(command -v php || echo /usr/bin/php)"
    cat > /etc/systemd/system/checkuser89.service <<EOF
[Unit]
Description=CheckUser V2Ray puerto 89 (XPanel/XRAYPRO)
After=network.target mariadb.service mysql.service

[Service]
Type=simple
ExecStart=$phpbin -S 0.0.0.0:89 -t /opt/xraypro-checkuser89 /opt/xraypro-checkuser89/checkuser.php
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable checkuser89 >/dev/null 2>&1 || true
    # El 89 lo puede ocupar xraypro-check (script) o TX-UI: no pelear.
    if systemctl is-active --quiet checkuser89 2>/dev/null; then
        systemctl restart checkuser89 2>/dev/null || true
        ok "CheckUser V2Ray activo en el puerto 89: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')"
    elif ss -ltn 2>/dev/null | grep -q ':89 '; then
        warn "El puerto 89 ya está ocupado (script o TX-UI). CheckUser XPanel queda instalado pero sin arrancar."
        warn "Para usarlo: apaga el otro chequeo y luego: systemctl restart checkuser89"
    else
        systemctl restart checkuser89 2>/dev/null || true
        ssh_fw_open 89 tcp
        ok "CheckUser V2Ray activo en el puerto 89: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')"
    fi
}

xpanel_install() {
    warn "XPanel es pesado: instala nginx, MariaDB y PHP 8.1, maneja sing-box (no Xray)"
    warn "y puede chocar en 80/443 con tus inbounds. Tus usuarios del script no se tocan."
    warn "Recomendado en VPS limpia o de prueba, no encima de tu OVH en producción."
    if systemctl is-active --quiet x-ui 2>/dev/null; then
        warn "TX-UI está corriendo: puede chocar en puertos (80/443/panel) con XPanel."
        warn "Si algo choca, apaga TX-UI en Panel web > 3) Panel anterior TX-UI > Apagar."
    fi
    read -rp "¿Instalar XPanel de todos modos? (s/N): " r
    [[ "$r" =~ ^[sS]$ ]] || { info "Cancelado."; return; }
    # Respaldo previo de config/datos del script (no se tocan, solo copia)
    local bk="/root/xraypro-respaldo-antes-xpanel-$(date +%Y%m%d-%H%M%S).tar.gz"
    if tar -czf "$bk" "$BASE_DIR" 2>/dev/null; then ok "Respaldo previo: $bk"; else warn "No se pudo crear el respaldo previo."; fi
    info "Descargando instalador oficial de XPanel..."
    if ! curl -Ls --max-time 120 -o /tmp/xpanel-install.sh "$XPANEL_INSTALL_URL"; then
        err "No se pudo descargar el instalador de XPanel."; return
    fi
    bash /tmp/xpanel-install.sh
    xpanel_checkuser_install
    xpanel_estado
}

xpanel_env_val() {  # clave -> valor en el .env del panel
    local f
    for f in /var/www/html/app/.env /var/www/html/.env /var/www/xpanel/.env; do
        [[ -f "$f" ]] && { grep -m1 "^$1=" "$f" | cut -d= -f2- | tr -d "\"'"; return; }
    done
}

xpanel_port_file() {  # Xpanelport|DomainPanel|SSLPanel en /var/www/xpanelport
    [[ -f /var/www/xpanelport ]] && grep -m1 "^$1 " /var/www/xpanelport | cut -d' ' -f2-
}

xpanel_nginx_conf() {
    if [[ -f /etc/nginx/sites-available/default ]]; then echo /etc/nginx/sites-available/default
    elif [[ -f /etc/nginx/sites-enabled/default ]]; then echo /etc/nginx/sites-enabled/default; fi
}

xpanel_nginx_port() {  # puerto del bloque server del panel (root cp)
    local conf; conf="$(xpanel_nginx_conf)"; [[ -n "$conf" ]] || return
    python3 - "$conf" <<'PYEOF'
import re, sys
txt = open(sys.argv[1]).read()
for m in re.finditer(r'server\s*\{', txt):
    i = m.end(); depth = 1; j = i
    while j < len(txt) and depth:
        depth += {'{': 1, '}': -1}.get(txt[j], 0); j += 1
    bloque = txt[i:j]
    if '/var/www/html/cp' in bloque:
        lm = re.search(r'listen\s+(?:\[::\]:)?(\d+)', bloque)
        if lm: print(lm.group(1))
        break
PYEOF
}

xpanel_url_port() {
    local p_env p_file p_nginx p
    p_env="$(xpanel_env_val PORT_PANEL)"
    p_file="$(xpanel_port_file Xpanelport)"
    p_nginx="$(xpanel_nginx_port)"
    for p in "$p_env" "$p_file" "$p_nginx"; do
        [[ "$p" =~ ^[0-9]+$ ]] || continue
        if ss -ltn 2>/dev/null | grep -q ":$p "; then echo "$p"; return; fi
    done
    for p in "$p_env" "$p_file" "$p_nginx"; do
        [[ "$p" =~ ^[0-9]+$ ]] && { echo "$p"; return; }
    done
}

xpanel_url() {
    local puerto dominio host esquema="http"
    puerto="$(xpanel_url_port)"
    dominio="$(xpanel_port_file DomainPanel)"
    if [[ -n "$dominio" ]]; then host="$dominio"; else host="$(server_address)"; fi
    if [[ "$puerto" =~ ^[0-9]+$ ]] && curl -sk --max-time 2 -o /dev/null "https://127.0.0.1:$puerto/"; then
        esquema="https"
    elif [[ "$(xpanel_port_file SSLPanel)" == "True" ]]; then
        esquema="https"
    fi
    if [[ "$puerto" =~ ^[0-9]+$ ]]; then echo "$esquema://$host:$puerto/login"
    else echo "$esquema://$host/login"; fi
}

xpanel_admin() {  # usuario|contrasena del admin (la BD los guarda legibles)
    local fila=""
    if command -v mysql >/dev/null 2>&1; then
        fila="$(mysql -N -B -e "USE XPanel_plus; SELECT username, password FROM admins WHERE permission='admin' LIMIT 1;" 2>/dev/null)"
    fi
    if [[ -n "$fila" ]]; then
        local u p
        u="$(echo "$fila" | cut -f1)"; p="$(echo "$fila" | cut -f2)"
        [[ "$p" == \$2* ]] && p="(cambiada en el panel, no legible)"
        echo "$u|$p"
    else
        echo "$(xpanel_env_val DB_USERNAME)|$(xpanel_env_val DB_PASSWORD)"
    fi
}

xpanel_php_unit() {
    systemctl list-unit-files 2>/dev/null | grep -oE '^php[0-9.]*-fpm\.service' | head -1 | sed 's/\.service//'
}

xpanel_db_unit() {
    if systemctl list-unit-files 2>/dev/null | grep -q '^mariadb\.service'; then echo mariadb
    elif systemctl list-unit-files 2>/dev/null | grep -q '^mysql\.service'; then echo mysql; fi
}

xpanel_estado() {
    local admin usuario contra php_u db_u
    admin="$(xpanel_admin)"; usuario="${admin%%|*}"; contra="${admin#*|}"
    php_u="$(xpanel_php_unit)"; db_u="$(xpanel_db_unit)"
    render_card cyan "PANEL XPANEL (alterno)" \
        "Panel: $([[ -d /var/www/html/app ]] && echo instalado || echo 'no instalado')" \
        "URL: $(xpanel_url)" \
        "Usuario: ${usuario:-—}" \
        "Contraseña: ${contra:-—}" \
        "nginx: $(marca_estado "$(systemctl is-active nginx 2>/dev/null)")   PHP-FPM: $(marca_estado "$(systemctl is-active "${php_u:-php-fpm}" 2>/dev/null)")" \
        "MariaDB: $(marca_estado "$(systemctl is-active "${db_u:-mariadb}" 2>/dev/null)")   CheckUser 89: $(marca_estado "$(systemctl is-active checkuser89 2>/dev/null)")" \
        "CheckUser responde: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')" \
        "SSL: $([[ "$(xpanel_port_file SSLPanel)" == "True" ]] && echo "sí ($(xpanel_port_file DomainPanel))" || echo 'no (HTTP)')" \
        "Nota: TX-UI queda como alterno y el modo script sigue disponible."
}

xpanel_servicios() {  # start|stop|restart
    local accion="$1" php_u db_u u
    php_u="$(xpanel_php_unit)"; db_u="$(xpanel_db_unit)"
    for u in nginx "${php_u:-php8.1-fpm}" "${db_u:-mariadb}"; do
        systemctl "$accion" "$u" 2>/dev/null && ok "$u: $accion OK" || warn "$u: no se pudo $accion"
    done
}

xpanel_puerto_ocupante() {  # puerto -> "proceso pid" segun ss
    ss -ltnp 2>/dev/null | grep -E "[:.]$1[[:space:]]" | head -1 | \
        sed -n 's/.*users:(("\([^"]*\)",pid=\([0-9]*\).*/\1 \2/p'
}

xpanel_puerto_ocupantes() {  # puerto -> lineas "proceso pid" (todos, v4 y v6)
    ss -ltnp 2>/dev/null | awk -v suf=":$1" '$4 ~ suf"$"' | \
        grep -oE '\("[^"]+",pid=[0-9]+' | \
        sed -E 's/\("([^"]+)",pid=([0-9]+)/\1 \2/' | sort -u
}

xpanel_servicio_de_cgroup() {  # texto de /proc/<pid>/cgroup -> unidad sin .service
    echo "$1" | grep -oE '[^/[:space:]]+\.service' | tail -1 | sed 's/\.service$//'
}

# Servicio seguro de pausar unos segundos para liberar el 80, o vacio si no.
# Nunca SSH; nginx se maneja aparte (solo si es el del panel y esta activo).
xpanel_servicio_pausable() {  # proceso servicio_cgroup
    local proc="$1" svc="$2"
    case "$proc" in ssh|sshd|nginx) return ;; esac
    case "$svc" in ssh|sshd|nginx) return ;; esac
    case "$svc" in
        systemd-*|dbus|mariadb|mysql|php*-fpm) return ;;
    esac
    if [[ -n "$svc" ]]; then
        case "$svc" in
            apache2|httpd|xray|x-ui|tx-ui|sing-box|haproxy|caddy|lighttpd|checkuser89|xraypro-*)
                echo "$svc" ;;
            *)
                # Binario conocido bajo una unidad con otro nombre: pausar y
                # restaurar esa unidad es lo mismo; el usuario lo confirma.
                case "$proc" in
                    apache2|httpd|xray|x-ui|tx-ui|sing-box|haproxy|caddy|lighttpd)
                        echo "$svc" ;;
                esac ;;
        esac
        return
    fi
    case "$proc" in
        apache2|httpd) echo apache2 ;;
        xray) echo xray ;;
        x-ui|tx-ui) echo "$proc" ;;
        sing-box|haproxy|caddy|lighttpd) echo "$proc" ;;
    esac
}


# Contenedores Docker que publican el puerto 80 del host: lineas "id nombre".
xpanel_docker_contenedores_80() {
    command -v docker >/dev/null 2>&1 || return 1
    docker ps --format '{{.ID}}\t{{.Names}}\t{{.Ports}}' 2>/dev/null | \
        awk -F'\t' '$3 ~ /(^|[^0-9])80->/ {print $1, $2}'
}

# ¿Algún bloque server escucha en el 80? alcance: default|panel|cualquiera
xpanel_nginx_escucha_80() {  # conf alcance
    [[ -n "$1" && -f "$1" ]] || return 1
    python3 - "$1" "$2" <<'PYEOF'
import re, sys
txt = open(sys.argv[1]).read(); alcance = sys.argv[2]
for m in re.finditer(r'server\s*\{', txt):
    i = m.end(); depth = 1; j = i
    while j < len(txt) and depth:
        depth += {'{': 1, '}': -1}.get(txt[j], 0); j += 1
    bloque = txt[m.start():j]
    es_panel = '/var/www/html/cp' in bloque
    if alcance == 'default' and es_panel: continue
    if alcance == 'panel' and not es_panel: continue
    if re.search(r'listen\s+(\[::\]:)?80\b', bloque):
        sys.exit(0)
sys.exit(1)
PYEOF
}

# Mueve el bloque por defecto (no el del panel) del 80 a un puerto libre.
xpanel_mover_bloque_default() {  # conf puerto_libre
    cp "$1" "$1.xraypro-bak80"
    python3 - "$1" "$2" <<'PYEOF'
import re, sys
conf, libre = sys.argv[1], sys.argv[2]
txt = open(conf).read(); out = []; last = 0
for m in re.finditer(r'server\s*\{', txt):
    i = m.end(); depth = 1; j = i
    while j < len(txt) and depth:
        depth += {'{': 1, '}': -1}.get(txt[j], 0); j += 1
    bloque = txt[m.start():j]
    if '/var/www/html/cp' not in bloque:
        bloque = re.sub(r'listen\s+(\[::\]:)?80\b', r'listen \g<1>' + libre, bloque)
        bloque = re.sub(r'listen\s+80\b', 'listen ' + libre, bloque)
    out.append(txt[last:m.start()]); out.append(bloque); last = j
out.append(txt[last:])
open(conf, 'w').write(''.join(out))
PYEOF
    if nginx -t >/dev/null 2>&1; then ok "Bloque por defecto movido al $2."
    else cp "$1.xraypro-bak80" "$1"; err "La config quedó mal; restauré la anterior."; return 1; fi
}

xpanel_reparar_nginx() {
    local puerto_panel ocupante proc pid conf
    puerto_panel="$(xpanel_url_port)"; puerto_panel="${puerto_panel:-8081}"
    conf="$(xpanel_nginx_conf)"
    info "Revisando quién ocupa los puertos 80, 443 y $puerto_panel..."
    local pt
    for pt in 80 443 "$puerto_panel"; do
        ocupante="$(xpanel_puerto_ocupante "$pt")"
        if [[ -n "$ocupante" ]]; then warn "Puerto $pt ocupado por: $ocupante"
        else info "Puerto $pt libre."; fi
    done
    ocupante="$(xpanel_puerto_ocupante 80)"
    proc="${ocupante%% *}"; pid="${ocupante##* }"
    if [[ "$proc" == "nginx" ]]; then
        info "El 80 ya lo tiene nginx; intento arrancar/reiniciar."
        nginx -t && systemctl restart nginx && ok "nginx activo." || err "nginx no arrancó; revisa Ver logs > nginx."
        return
    fi
    if [[ -n "$ocupante" ]]; then
        case "$proc" in
            apache2|httpd|x-ui|tx-ui|xray)
                local svc="$proc"; [[ "$proc" == "httpd" ]] && svc="apache2"
                [[ "$proc" == "x-ui" || "$proc" == "tx-ui" ]] && svc="x-ui"
                warn "El puerto 80 lo ocupa $proc (pid $pid). El panel va en su puerto $puerto_panel,"
                warn "pero nginx también quiere el 80 por su bloque por defecto."
                read -rp "¿Apagar el servicio $svc para liberar el 80? [s/N]: " r
                if [[ "$r" =~ ^[sS]$ ]]; then
                    systemctl stop "$svc" 2>/dev/null && ok "$svc apagado." || warn "No pude apagar $svc."
                fi
                ;;
            sshd|ssh)
                err "El 80 lo ocupa SSH; no lo toco. Mueve el bloque por defecto de nginx."
                ;;
            *)
                warn "El 80 lo ocupa $proc (pid $pid); no lo apago sin saber qué es."
                ;;
        esac
    fi
    # Si el 80 sigue ocupado y el panel va en otro puerto, mover el bloque
    # por defecto (el que no es del panel) del 80 a un puerto libre.
    if [[ -n "$(xpanel_puerto_ocupante 80)" && "$puerto_panel" != "80" && -n "$conf" ]]; then
        local libre=8082
        while [[ -n "$(xpanel_puerto_ocupante "$libre")" ]]; do libre=$((libre+1)); done
        read -rp "¿Mover el bloque por defecto de nginx del 80 al $libre? [s/N]: " r
        if [[ "$r" =~ ^[sS]$ ]]; then
            xpanel_mover_bloque_default "$conf" "$libre" || return
        fi
    fi
    if nginx -t; then
        systemctl restart nginx && ok "nginx activo. Panel: $(xpanel_url)" \
            || err "nginx no arrancó; revisa Ver logs > nginx."
    else
        err "nginx -t falló; no arranco nada. Revisa la config."
    fi
}


xpanel_servicios_menu() {
    while true; do
        render_submenu cyan "SERVICIOS DEL PANEL XPANEL" \
            "1) Encender servicios (nginx, PHP, MariaDB)" \
            "2) Apagar servicios" \
            "3) Reiniciar servicios" \
            "4) Ver estado y acceso" \
            "5) Reparar nginx (puerto 80 ocupado)"
        read -rp "Elige: " op
        case "$op" in
            1) xpanel_servicios start ;;
            2) xpanel_servicios stop ;;
            3) xpanel_servicios restart ;;
            4) xpanel_estado ;;
            5) xpanel_reparar_nginx ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

# Edita el bloque server del panel en nginx: puerto|ssl cert key|nossl
xpanel_nginx_edit() {
    local conf; conf="$(xpanel_nginx_conf)"
    [[ -n "$conf" ]] || { err "No encontré la config de nginx del panel."; return 1; }
    cp "$conf" "$conf.xraypro-bak"
    python3 - "$conf" "$@" <<'PYEOF'
import re, sys
conf, modo = sys.argv[1], sys.argv[2]
txt = open(conf).read()
salida = None
for m in re.finditer(r'server\s*\{', txt):
    i = m.end(); depth = 1; j = i
    while j < len(txt) and depth:
        depth += {'{': 1, '}': -1}.get(txt[j], 0); j += 1
    bloque = txt[m.start():j]
    if '/var/www/html/cp' not in bloque:
        continue
    nuevo = bloque
    if modo == 'puerto':
        nuevo = re.sub(r'(listen\s+(?:\[::\]:)?)\d+', r'\g<1>' + sys.argv[3], nuevo, count=1)
    elif modo == 'ssl':
        cert, key = sys.argv[3], sys.argv[4]
        nuevo = re.sub(r'(listen\s+(?:\[::\]:)?\d+)(\s+ssl)?\s*;',
                       r'\g<1> ssl;', nuevo, count=1)
        nuevo = re.sub(r'\n\s*ssl_certificate(_key)?\s+[^;]+;', '', nuevo)
        nuevo = nuevo.replace('root /var/www/html/cp;',
            'root /var/www/html/cp;\n    ssl_certificate %s;\n    ssl_certificate_key %s;' % (cert, key), 1)
    elif modo == 'nossl':
        nuevo = re.sub(r'(listen\s+(?:\[::\]:)?\d+)\s+ssl\s*;', r'\g<1>;', nuevo, count=1)
        nuevo = re.sub(r'\n\s*ssl_certificate(_key)?\s+[^;]+;', '', nuevo)
    salida = txt[:m.start()] + nuevo + txt[j:]
    break
if salida is None:
    sys.exit(1)
open(conf, 'w').write(salida)
PYEOF
    if [[ $? -ne 0 ]] || ! nginx -t >/dev/null 2>&1; then
        cp "$conf.xraypro-bak" "$conf"
        err "La config de nginx quedó mal; restauré la anterior."
        return 1
    fi
    # Con "sin-arrancar" solo edita y valida; quien llama arranca nginx
    # después de restaurar el servicio que ocupaba el puerto 80.
    if [[ "${4:-}" != "sin-arrancar" ]]; then
        systemctl reload nginx 2>/dev/null || systemctl restart nginx 2>/dev/null
    fi
}

xpanel_set_port_file() {  # clave valor en /var/www/xpanelport
    touch /var/www/xpanelport
    if grep -q "^$1 " /var/www/xpanelport; then
        sed -i "s|^$1 .*|$1 $2|" /var/www/xpanelport
    else
        echo "$1 $2" >> /var/www/xpanelport
    fi
}

xpanel_cambiar_puerto() {
    local actual nuevo
    actual="$(xpanel_url_port)"
    read -rp "Puerto HTTP nuevo del panel [actual $actual] (HTTPS sigue en $(turbo_ssl_port)): " nuevo
    [[ "$nuevo" =~ ^[0-9]+$ ]] && (( nuevo >= 1 && nuevo <= 65535 )) || { err "Puerto no válido."; return; }
    if ss -ltn 2>/dev/null | grep -q ":$nuevo " && [[ "$nuevo" != "$actual" ]]; then
        err "El puerto $nuevo ya está ocupado."; return
    fi
    xpanel_nginx_edit puerto "$nuevo" || return
    xpanel_set_port_file Xpanelport "$nuevo"
    [[ -f /var/www/html/app/.env ]] && sed -i "s|^PORT_PANEL=.*|PORT_PANEL=$nuevo|" /var/www/html/app/.env
    ssh_fw_open "$nuevo" tcp
    sleep 1
    ok "Puerto del panel cambiado a $nuevo."
    xpanel_estado
}

xpanel_ssl_aplicar() {  # cert key dominio [sin-arrancar]
    xpanel_nginx_edit ssl "$1" "$2" "${4:-}" || return 1
    xpanel_set_port_file DomainPanel "$3"
    xpanel_set_port_file SSLPanel "True"
    local puerto; puerto="$(xpanel_url_port)"
    [[ -n "$puerto" ]] && ssh_fw_open "$puerto" tcp
    if [[ "${4:-}" != "sin-arrancar" ]]; then
        sleep 1
        ok "SSL activo en el panel: $(xpanel_url)"
    fi
}

# Servicios pausados por el flujo SSL; el trap los restaura siempre.
XPANEL_SSL_PAUSADOS=()
XPANEL_SSL_DOCKER_PAUSADOS=()
XPANEL_SSL_NGINX_PAUSADO=0

xpanel_ssl_restaurar() {
    local svc
    for svc in "${XPANEL_SSL_PAUSADOS[@]:-}"; do
        [[ -n "$svc" ]] || continue
        info "Restaurando el servicio $svc..."
        systemctl start "$svc" 2>/dev/null \
            && ok "$svc restaurado." \
            || warn "No pude restaurar $svc; enciéndelo con: systemctl start $svc"
    done
    XPANEL_SSL_PAUSADOS=()
    local cont
    for cont in "${XPANEL_SSL_DOCKER_PAUSADOS[@]:-}"; do
        [[ -n "$cont" ]] || continue
        info "Restaurando el contenedor Docker $cont..."
        docker start "$cont" >/dev/null 2>&1 \
            && ok "Contenedor $cont restaurado." \
            || warn "No pude restaurar el contenedor $cont; enciéndelo con: docker start $cont"
    done
    XPANEL_SSL_DOCKER_PAUSADOS=()
    if [[ "$XPANEL_SSL_NGINX_PAUSADO" == "1" ]]; then
        XPANEL_SSL_NGINX_PAUSADO=0
        systemctl start nginx 2>/dev/null || true
    fi
}

xpanel_ssl_arrancar_nginx() {
    if ! nginx -t; then
        err "nginx -t falló; no arranco nginx. Revisa la config (Servicios > 5 Reparar nginx)."
        return 1
    fi
    if systemctl restart nginx 2>/dev/null && systemctl is-active --quiet nginx; then
        ok "nginx activo. Panel: $(xpanel_url)"
    else
        err "nginx no arrancó (¿sigue el choque en el puerto 80?)."
        err "Prueba Servicios del panel > 5) Reparar nginx y revisa Ver logs > nginx."
        return 1
    fi
}

# Hooks de renovación: certbot standalone necesita el 80 libre también al
# renovar, así que se pausa/restaura lo mismo que en la emisión.
xpanel_ssl_hooks_renovacion() {  # nginx_en_80(0/1) servicio...
    local nginx80="$1"; shift
    mkdir -p /etc/letsencrypt/renewal-hooks/deploy \
             /etc/letsencrypt/renewal-hooks/pre \
             /etc/letsencrypt/renewal-hooks/post
    cat > /etc/letsencrypt/renewal-hooks/deploy/xraypro-xpanel.sh <<'HOOK'
#!/bin/bash
systemctl reload nginx 2>/dev/null || systemctl restart nginx 2>/dev/null || true
HOOK
    chmod +x /etc/letsencrypt/renewal-hooks/deploy/xraypro-xpanel.sh
    local svcs=() svc
    for svc in "$@"; do [[ -n "$svc" ]] && svcs+=("$svc"); done
    if [[ ${#svcs[@]} -eq 0 && "$nginx80" != "1" ]]; then
        rm -f /etc/letsencrypt/renewal-hooks/pre/xraypro-xpanel.sh \
              /etc/letsencrypt/renewal-hooks/post/xraypro-xpanel.sh
        return
    fi
    {
        echo '#!/bin/bash'
        for svc in "${svcs[@]:-}"; do
            [[ -n "$svc" ]] || continue
            case "$svc" in
                docker:*) echo "docker stop ${svc#docker:} >/dev/null 2>&1 || true" ;;
                *) echo "systemctl stop $svc 2>/dev/null || true" ;;
            esac
        done
        [[ "$nginx80" == "1" ]] && echo 'systemctl stop nginx 2>/dev/null || true'
        echo 'exit 0'
    } > /etc/letsencrypt/renewal-hooks/pre/xraypro-xpanel.sh
    {
        echo '#!/bin/bash'
        for svc in "${svcs[@]:-}"; do
            [[ -n "$svc" ]] || continue
            case "$svc" in
                docker:*) echo "docker start ${svc#docker:} >/dev/null 2>&1 || true" ;;
                *) echo "systemctl start $svc 2>/dev/null || true" ;;
            esac
        done
        [[ "$nginx80" == "1" ]] && echo 'systemctl start nginx 2>/dev/null || true'
        echo 'exit 0'
    } > /etc/letsencrypt/renewal-hooks/post/xraypro-xpanel.sh
    chmod +x /etc/letsencrypt/renewal-hooks/pre/xraypro-xpanel.sh \
             /etc/letsencrypt/renewal-hooks/post/xraypro-xpanel.sh
    info "Renovación automática: se pausará lo mismo unos segundos cada ~60 días."
}

xpanel_ssl_letsencrypt() {
    local dominio_def dominio conf puerto_panel r
    dominio_def="$(xpanel_port_file DomainPanel)"
    [[ -z "$dominio_def" ]] && dominio_def="$(py_get domain 2>/dev/null)"
    read -rp "Dominio que apunta a esta VPS [$dominio_def]: " dominio
    dominio="${dominio:-$dominio_def}"
    [[ "$dominio" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && "$dominio" == *.* ]] \
        || { err "Escribe un dominio válido, ej: panel.tudominio.com"; return; }
    ssh_apt certbot
    command -v certbot >/dev/null 2>&1 \
        || { err "certbot no quedó instalado; no toco ningún servicio."; return; }
    conf="$(xpanel_nginx_conf)"
    puerto_panel="$(xpanel_url_port)"; puerto_panel="${puerto_panel:-8081}"

    # Si el bloque por defecto de nginx aún quiere el 80 y el panel va en
    # otro puerto, moverlo: así nginx y el ocupante del 80 dejan de chocar.
    if [[ "$puerto_panel" != "80" ]] && xpanel_nginx_escucha_80 "$conf" default; then
        local libre=8082
        while [[ -n "$(xpanel_puerto_ocupantes "$libre")" ]]; do libre=$((libre+1)); done
        warn "El bloque por defecto de nginx escucha en el puerto 80 y choca con quien lo ocupe."
        read -rp "¿Mover ese bloque al puerto $libre? (el panel sigue en el $puerto_panel) [s/N]: " r
        if [[ "$r" =~ ^[sS]$ ]]; then
            xpanel_mover_bloque_default "$conf" "$libre" || return
            if systemctl is-active --quiet nginx; then
                systemctl restart nginx 2>/dev/null \
                    && ok "nginx reiniciado sin el puerto 80." \
                    || warn "nginx no reinició; sigo y lo intento al final."
            fi
        else
            warn "Sin moverlo, nginx puede seguir sin arrancar tras restaurar el ocupante del 80."
        fi
    fi

    # ¿Quién ocupa el 80? certbot standalone lo necesita libre.
    local ocupantes proc pid svc_cg svc pausar=() no_pausables=() nginx_ocupa=0 docker_ocupa=0 pausar_docker=()
    ocupantes="$(xpanel_puerto_ocupantes 80)"
    if [[ -n "$ocupantes" ]]; then
        warn "El puerto 80 está ocupado; Let's Encrypt lo necesita libre unos segundos:"
        while read -r proc pid; do
            [[ -n "$proc" ]] || continue
            svc_cg="$(xpanel_servicio_de_cgroup "$(cat /proc/"$pid"/cgroup 2>/dev/null)")"
            echo "  - proceso $proc (pid $pid)${svc_cg:+, servicio $svc_cg}"
            if [[ "$proc" == "nginx" && "$svc_cg" == "nginx" ]] \
               && systemctl is-active --quiet nginx; then
                nginx_ocupa=1
                continue
            fi
            if [[ "$proc" == "docker-proxy" || "$svc_cg" == "docker" ]]; then
                docker_ocupa=1
                continue
            fi
            svc="$(xpanel_servicio_pausable "$proc" "$svc_cg")"
            # tx-ui/x-ui: probar también el otro nombre de unidad.
            if [[ -n "$svc" ]] && ! systemctl cat "$svc" >/dev/null 2>&1; then
                case "$svc" in
                    tx-ui) systemctl cat x-ui >/dev/null 2>&1 && svc="x-ui" || svc="" ;;
                    x-ui)  systemctl cat tx-ui >/dev/null 2>&1 && svc="tx-ui" || svc="" ;;
                    *) svc="" ;;
                esac
            fi
            if [[ -n "$svc" ]]; then
                case " ${pausar[*]:-} " in *" $svc "*) ;; *) pausar+=("$svc") ;; esac
            else
                no_pausables+=("$proc (pid $pid)${svc_cg:+, servicio $svc_cg}")
            fi
        done <<< "$ocupantes"
    else
        info "El puerto 80 está libre."
    fi

    if [[ "$docker_ocupa" == "1" ]]; then
        local contenedores cid cnombre
        contenedores="$(xpanel_docker_contenedores_80)"
        if [[ -n "$contenedores" ]]; then
            warn "El puerto 80 lo publica Docker. Contenedor(es) que lo usan:"
            while read -r cid cnombre; do
                [[ -n "$cnombre" ]] || continue
                echo "  - contenedor $cnombre ($cid)"
                case " ${pausar_docker[*]:-} " in *" $cnombre "*) ;; *) pausar_docker+=("$cnombre") ;; esac
            done <<< "$contenedores"
        else
            warn "No pude aislar el contenedor Docker que publica el 80."
            warn "La alternativa es pausar el servicio docker completo unos segundos:"
            warn "TODOS los contenedores se pausan y se restaura el servicio al terminar."
            case " ${pausar[*]:-} " in *" docker "*) ;; *) pausar+=("docker") ;; esac
        fi
    fi

    if [[ ${#no_pausables[@]} -gt 0 ]]; then
        err "No pauso esto porque no sé si es seguro (nunca mato procesos):"
        local np; for np in "${no_pausables[@]}"; do echo "  - $np"; done
        err "No cambié nada. Libera el puerto 80 a mano o usa la opción 2 (autofirmado)."
        warn "Si me mandas foto de esta pantalla, te digo qué es ese proceso."
        return
    fi

    if [[ ${#pausar[@]} -gt 0 || ${#pausar_docker[@]} -gt 0 || "$nginx_ocupa" == "1" ]]; then
        local lista="${pausar[*]:-}" cdocker
        for cdocker in "${pausar_docker[@]:-}"; do
            [[ -n "$cdocker" ]] && lista="${lista:+$lista + }contenedor Docker $cdocker"
        done
        [[ "$nginx_ocupa" == "1" ]] && lista="${lista:+$lista + }nginx (el del panel)"
        warn "Para emitir el certificado hay que pausar: $lista"
        warn "Solo durante la emisión (segundos); se restaura SIEMPRE al terminar, salga bien o mal."
        read -rp "¿Pausar $lista y pedir el certificado? [s/N]: " r
        [[ "$r" =~ ^[sS]$ ]] || { info "Cancelado; no cambié nada. La opción 2 (autofirmado) no necesita el puerto 80."; return; }
    fi

    XPANEL_SSL_PAUSADOS=()
    XPANEL_SSL_DOCKER_PAUSADOS=()
    XPANEL_SSL_NGINX_PAUSADO=0
    trap 'xpanel_ssl_restaurar; trap - INT TERM EXIT; return 130' INT TERM
    trap 'xpanel_ssl_restaurar' EXIT
    local svc2
    for svc2 in "${pausar[@]:-}"; do
        [[ -n "$svc2" ]] || continue
        info "Pausando $svc2..."
        if systemctl stop "$svc2" 2>/dev/null; then
            XPANEL_SSL_PAUSADOS+=("$svc2")
        else
            err "No pude pausar $svc2; restauro lo pausado y cancelo."
            xpanel_ssl_restaurar; trap - INT TERM EXIT; return
        fi
    done
    local cont2
    for cont2 in "${pausar_docker[@]:-}"; do
        [[ -n "$cont2" ]] || continue
        info "Pausando el contenedor Docker $cont2..."
        if docker stop "$cont2" >/dev/null 2>&1; then
            XPANEL_SSL_DOCKER_PAUSADOS+=("$cont2")
        else
            err "No pude pausar el contenedor $cont2; restauro lo pausado y cancelo."
            xpanel_ssl_restaurar; trap - INT TERM EXIT; return
        fi
    done
    if [[ "$nginx_ocupa" == "1" ]]; then
        info "Pausando nginx (el del panel)..."
        systemctl stop nginx 2>/dev/null && XPANEL_SSL_NGINX_PAUSADO=1
    fi
    local espera
    for espera in 1 2 3 4 5; do
        [[ -z "$(xpanel_puerto_ocupantes 80)" ]] && break
        sleep 1
    done
    if [[ -n "$(xpanel_puerto_ocupantes 80)" ]]; then
        err "El puerto 80 sigue ocupado tras pausar: $(xpanel_puerto_ocupantes 80 | tr '\n' ' ')"
        err "No mato procesos; restauro todo y cancelo. Foto de esta pantalla y lo revisamos."
        xpanel_ssl_restaurar; trap - INT TERM EXIT
        xpanel_ssl_arrancar_nginx
        return
    fi

    ssh_fw_open 80 tcp
    info "Pidiendo el certificado a Let's Encrypt para $dominio..."
    certbot certonly --standalone -d "$dominio" --agree-tos --register-unsafely-without-email -n --keep-until-expiring
    local rc=$?

    if [[ $rc -ne 0 || ! -f "/etc/letsencrypt/live/$dominio/fullchain.pem" ]]; then
        err "No se pudo obtener el certificado. Revisa que $dominio apunte a esta VPS"
        err "y que el puerto 80 se alcance desde internet (firewall del proveedor)."
        xpanel_ssl_restaurar; trap - INT TERM EXIT
        xpanel_ssl_arrancar_nginx
        return
    fi
    ok "Certificado obtenido para $dominio."

    # Aplicar SSL sin arrancar nginx todavía: primero se restaura el
    # ocupante del 80 para que no pierda su puerto contra nginx.
    local nginx80=0
    xpanel_nginx_escucha_80 "$conf" cualquiera && nginx80=1
    if ! xpanel_ssl_aplicar "/etc/letsencrypt/live/$dominio/fullchain.pem" \
            "/etc/letsencrypt/live/$dominio/privkey.pem" "$dominio" sin-arrancar; then
        err "El certificado quedó guardado, pero no pude aplicar el SSL en nginx."
        xpanel_ssl_restaurar; trap - INT TERM EXIT
        xpanel_ssl_arrancar_nginx
        return
    fi
    local hooks_args=("${XPANEL_SSL_PAUSADOS[@]:-}") hc
    for hc in "${XPANEL_SSL_DOCKER_PAUSADOS[@]:-}"; do
        [[ -n "$hc" ]] && hooks_args+=("docker:$hc")
    done
    xpanel_ssl_hooks_renovacion "$nginx80" "${hooks_args[@]:-}"
    xpanel_ssl_restaurar; trap - INT TERM EXIT
    if xpanel_ssl_arrancar_nginx; then
        ok "SSL activo en el panel: $(xpanel_url)"
    else
        warn "El SSL quedó aplicado en la config; falta que nginx arranque (ver arriba)."
    fi
}

xpanel_ssl_autofirmado() {
    local dir="/etc/xraypro/xpanel-ssl" host
    host="$(xpanel_port_file DomainPanel)"; [[ -z "$host" ]] && host="$(server_address)"
    mkdir -p "$dir"
    if ! openssl req -x509 -nodes -days 1095 -newkey rsa:2048 \
        -keyout "$dir/privkey.pem" -out "$dir/fullchain.pem" \
        -subj "/CN=$host" >/dev/null 2>&1; then
        err "No se pudo generar el certificado autofirmado."; return
    fi
    warn "Autofirmado: el navegador mostrará aviso de seguridad al entrar."
    xpanel_ssl_aplicar "$dir/fullchain.pem" "$dir/privkey.pem" "$host"
}

xpanel_ssl_quitar() {
    xpanel_nginx_edit nossl || return
    rm -f /etc/letsencrypt/renewal-hooks/pre/xraypro-xpanel.sh \
          /etc/letsencrypt/renewal-hooks/post/xraypro-xpanel.sh \
          /etc/letsencrypt/renewal-hooks/deploy/xraypro-xpanel.sh
    xpanel_set_port_file SSLPanel "False"
    ok "SSL quitado; el panel vuelve a HTTP: $(xpanel_url)"
}

xpanel_ssl_menu() {
    while true; do
        render_submenu cyan "SSL DEL PANEL XPANEL" \
            "1) Activar HTTPS con Let's Encrypt (dominio; panel en 8443)" \
            "2) Activar HTTPS autofirmado (sin dominio ni puerto 80)" \
            "3) Quitar SSL (volver a HTTP)" \
            "4) Ver estado y acceso"
        read -rp "Elige: " op
        case "$op" in
            1) xpanel_ssl_letsencrypt ;;
            2) xpanel_ssl_autofirmado ;;
            3) xpanel_ssl_quitar ;;
            4) xpanel_estado ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

xpanel_checkuser_on() {
    if systemctl is-active --quiet checkuser89 2>/dev/null; then
        ok "CheckUser 89 ya está encendido: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')"
        return
    fi
    if ss -ltn 2>/dev/null | grep -q ':89 '; then
        local pid svc
        pid="$(ss -ltnp 2>/dev/null | grep ':89 ' | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2)"
        svc="$(grep -aoE '[A-Za-z0-9_.@-]+\.service' /proc/"$pid"/cgroup 2>/dev/null | head -1)"
        warn "El puerto 89 lo ocupa $(ps -p "$pid" -o comm= 2>/dev/null)${svc:+ (servicio $svc)}: por eso CheckUser XPanel está apagado."
        read -rp "¿Apago ese servicio y enciendo el CheckUser de XPanel? (s/N): " r
        [[ "$r" =~ ^[sS]$ ]] || { info "Cancelado; el 89 sigue con el otro chequeo."; return; }
        [[ -n "$svc" ]] && systemctl stop "${svc%.service}" 2>/dev/null
        sleep 1
    fi
    systemctl enable checkuser89 >/dev/null 2>&1 || true
    systemctl restart checkuser89 2>/dev/null || true
    ssh_fw_open 89 tcp
    sleep 1
    if systemctl is-active --quiet checkuser89; then
        ok "CheckUser 89 encendido: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')"
    else
        err "No arrancó. Registro:"
        journalctl -u checkuser89 -n 8 --no-pager 2>/dev/null | tail -8
    fi
}

xpanel_checkuser_menu() {
    while true; do
        render_submenu cyan "CHECKUSER V2RAY 89 (XPANEL)" \
            "Estado: $(marca_estado "$(systemctl is-active checkuser89 2>/dev/null)")" \
            "1) Encender CheckUser 89" \
            "2) Apagar CheckUser 89" \
            "3) Reiniciar CheckUser 89" \
            "4) Reparar / reinstalar CheckUser 89" \
            "5) Probar respuesta"
        read -rp "Elige: " op
        case "$op" in
            1) xpanel_checkuser_on ;;
            2) systemctl stop checkuser89 2>/dev/null; ok "CheckUser 89 apagado." ;;
            3) systemctl restart checkuser89 2>/dev/null; ok "CheckUser 89 reiniciado." ;;
            4) xpanel_checkuser_install; xpanel_checkuser_on ;;
            5) echo "Respuesta: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')" ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

xpanel_logs_menu() {
    while true; do
        render_submenu cyan "LOGS DEL PANEL XPANEL" \
            "1) nginx (errores)" \
            "2) PHP-FPM" \
            "3) MariaDB" \
            "4) Panel Laravel" \
            "5) CheckUser 89"
        read -rp "Elige: " op
        case "$op" in
            1) tail -30 /var/log/nginx/error.log 2>/dev/null || warn "Sin log de nginx." ;;
            2) journalctl -u "$(xpanel_php_unit)" -n 30 --no-pager 2>/dev/null | tail -30 ;;
            3) journalctl -u "$(xpanel_db_unit)" -n 30 --no-pager 2>/dev/null | tail -30 ;;
            4) tail -30 /var/www/html/app/storage/logs/laravel.log 2>/dev/null || warn "Sin log de Laravel." ;;
            5) journalctl -u checkuser89 -n 30 --no-pager 2>/dev/null | tail -30 ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

xpanel_desinstalar() {
    warn "Esto quita el panel XPanel y su CheckUser 89."
    warn "nginx, PHP y MariaDB quedan instalados; tus usuarios del script no se tocan."
    read -rp "Escribe BORRAR para confirmar: " r
    [[ "$r" == "BORRAR" ]] || { info "Cancelado."; return; }
    local bk="/root/xpanel-respaldo-antes-borrar-$(date +%Y%m%d-%H%M%S).tar.gz"
    tar -czf "$bk" /var/www/html/app/.env /var/www/xpanelport 2>/dev/null && ok "Respaldo de acceso: $bk"
    systemctl stop checkuser89 2>/dev/null || true
    systemctl disable checkuser89 >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/checkuser89.service
    rm -rf /opt/xraypro-checkuser89 /var/www/html/app /var/www/html/cp /var/www/xpanelport
    systemctl daemon-reload
    ok "Panel XPanel desinstalado."
}

# Listen reales del bloque del panel en TODA la config de nginx:
# lineas "archivo|puerto|ssl" (ssl = ssl|sin-ssl)
xpanel_panel_listens() {
    python3 - <<'PYEOF'
import glob, os, re
archivos = []
for patron in ('/etc/nginx/sites-enabled/*', '/etc/nginx/sites-available/*',
               '/etc/nginx/conf.d/*.conf', '/etc/nginx/nginx.conf'):
    for f in sorted(glob.glob(patron)):
        if os.path.isfile(f):
            archivos.append(f)
vistos = set()
for conf in archivos:
    try:
        txt = open(conf).read()
    except OSError:
        continue
    for m in re.finditer(r'server\s*\{', txt):
        i = m.end(); depth = 1; j = i
        while j < len(txt) and depth:
            depth += {'{': 1, '}': -1}.get(txt[j], 0); j += 1
        bloque = txt[m.start():j]
        if '/var/www/html/cp' not in bloque:
            continue
        for lm in re.finditer(r'listen\s+(?:\[::\]:|[\d.]+:)?(\d+)(\s+ssl)?\s*;', bloque):
            linea = '%s|%s|%s' % (conf, lm.group(1), 'ssl' if lm.group(2) else 'sin-ssl')
            if linea not in vistos:
                vistos.add(linea)
                print(linea)
PYEOF
}

xpanel_diag_curl() {  # puerto -> codigo HTTP local o "sin respuesta"
    local puerto="$1" codigo
    codigo="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "http://127.0.0.1:$puerto/login" 2>/dev/null)"
    if [[ -z "$codigo" || "$codigo" == "000" ]]; then
        codigo="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 3 "https://127.0.0.1:$puerto/login" 2>/dev/null)"
        if [[ -n "$codigo" && "$codigo" != "000" ]]; then
            echo "$codigo (HTTPS)"; return
        fi
        echo "sin respuesta (nada escucha o rechaza)"
    else
        echo "$codigo (HTTP)"
    fi
}

# Raiz web real del panel: la primera candidata que exista con index.php.
xpanel_root_detectado() {
    local r
    for r in /var/www/html/cp /var/www/html/app/public /var/www/html/public; do
        [[ -f "$r/index.php" ]] && { echo "$r"; return; }
    done
}

# Socket de PHP-FPM: el que exista en /run/php, o el de la unidad detectada.
xpanel_php_sock() {
    local s u
    for s in /run/php/php*-fpm.sock /var/run/php/php*-fpm.sock; do
        [[ -S "$s" ]] && { echo "$s"; return; }
    done
    u="$(xpanel_php_unit)"   # php8.1-fpm -> /run/php/php8.1-fpm.sock
    [[ -n "$u" ]] && { echo "/run/php/${u}.sock"; return; }
    echo "/run/php/php8.1-fpm.sock"
}

# Escribe el bloque server del panel: destino puerto root socket_php
xpanel_escribir_bloque_panel() {
    local destino="$1" puerto="$2" root="$3" sock="$4" ioncube="" include_php
    if [[ -f /etc/nginx/snippets/fastcgi-php.conf ]]; then
        include_php='        include snippets/fastcgi-php.conf;'
    else
        include_php='        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;'
    fi
    if [[ -f /usr/local/ioncube/ioncube_loader_lin_8.1.so ]]; then
        ioncube='        fastcgi_param PHP_ADMIN_VALUE "zend_extension=/usr/local/ioncube/ioncube_loader_lin_8.1.so";'
    fi
    cat > "$destino" <<EOF
# Bloque del panel XPanel (creado/restaurado por XRAYPRO)
server {
    listen $puerto;
    listen [::]:$puerto;
    server_name _;
    root $root;
    index index.php index.html;
    client_max_body_size 100m;

    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }
    location ~ \\.php\$ {
$include_php
        fastcgi_pass unix:$sock;
        fastcgi_param PHP_VALUE "memory_limit=4096M";
$ioncube
    }
    location ~ /\\.ht {
        deny all;
    }
}
EOF
}


# HTTP 500 de Laravel por permisos: storage/bootstrap no escribibles por el
# usuario real del pool PHP-FPM (file_put_contents .../views Permission denied).
# No asume www-data: detecta el pool, revisa la cadena de carpetas padre,
# verifica escritura real como ese usuario y solo dice OK si /login deja el 500.
xpanel_php_pool_usuario() {  # -> "usuario grupo" del pool PHP-FPM activo
    local linea usuario grupo conf unidad
    # 1) Proceso worker real: "php-fpm: pool www" corre como el usuario del pool.
    linea="$(ps -eo user=,args= 2>/dev/null | grep -m1 '[p]hp-fpm: pool' || true)"
    if [[ -n "$linea" ]]; then
        usuario="$(echo "$linea" | awk '{print $1}')"
        if [[ -n "$usuario" ]] && id "$usuario" >/dev/null 2>&1; then
            grupo="$(id -gn "$usuario" 2>/dev/null)"
            echo "$usuario ${grupo:-$usuario}"; return
        fi
    fi
    # 2) Config del pool: user/group en /etc/php/*/fpm/pool.d/*.conf
    for conf in /etc/php/*/fpm/pool.d/*.conf; do
        [[ -f "$conf" ]] || continue
        usuario="$(grep -E '^[[:space:]]*user[[:space:]]*=' "$conf" | tail -1 | cut -d= -f2 | tr -d ' \t\r')"
        grupo="$(grep -E '^[[:space:]]*group[[:space:]]*=' "$conf" | tail -1 | cut -d= -f2 | tr -d ' \t\r')"
        if [[ -n "$usuario" ]] && id "$usuario" >/dev/null 2>&1; then
            [[ -n "$grupo" ]] && getent group "$grupo" >/dev/null 2>&1 || grupo="$(id -gn "$usuario" 2>/dev/null)"
            echo "$usuario ${grupo:-$usuario}"; return
        fi
    done
    # 3) User= de la unidad systemd, si lo trae.
    unidad="$(xpanel_php_unit)"
    if [[ -n "$unidad" ]]; then
        usuario="$(systemctl show "$unidad" -p User --value 2>/dev/null)"
        if [[ -n "$usuario" ]] && id "$usuario" >/dev/null 2>&1; then
            grupo="$(id -gn "$usuario" 2>/dev/null)"
            echo "$usuario ${grupo:-$usuario}"; return
        fi
    fi
    # 4) Último recurso, solo si existe.
    if id www-data >/dev/null 2>&1; then echo "www-data www-data"; return; fi
    echo ""
}

xpanel_mostrar_cadena_permisos() {  # ruta
    local ruta="$1" parte acumulado=""
    if command -v namei >/dev/null 2>&1; then
        namei -l "$ruta" 2>/dev/null | sed 's/^/  /'
    else
        ls -ld / 2>/dev/null | sed 's/^/  /'
        local IFS='/'
        for parte in $ruta; do
            [[ -z "$parte" ]] && continue
            acumulado="$acumulado/$parte"
            ls -ld "$acumulado" 2>/dev/null | sed 's/^/  /'
        done
    fi
    [[ -L "$ruta" ]] && echo "  (enlace simbólico -> $(readlink -f "$ruta" 2>/dev/null))"
}

xpanel_probar_escritura() {  # usuario carpeta -> 0 si puede escribir de verdad
    local usuario="$1" carpeta="$2" prueba="$2/.xraypro-prueba-escritura"
    rm -f "$prueba" 2>/dev/null
    if command -v sudo >/dev/null 2>&1; then
        sudo -u "$usuario" sh -c 'touch "$1" && rm -f "$1"' _ "$prueba" 2>/dev/null && return 0
    fi
    if command -v runuser >/dev/null 2>&1; then
        runuser -u "$usuario" -- sh -c 'touch "$1" && rm -f "$1"' _ "$prueba" 2>/dev/null && return 0
    fi
    su -s /bin/sh "$usuario" -c "touch '$prueba' && rm -f '$prueba'" 2>/dev/null
}

xpanel_reparar_permisos_laravel() {
    local app=/var/www/html/app puerto="${1:-}" unidad pool usuario grupo
    local storage_real bootstrap_real vistas codigo="" parte acumulado
    if [[ ! -d "$app" ]]; then
        err "No encontré la app Laravel en $app; reinstala el panel con la opción 1."
        return 1
    fi
    pool="$(xpanel_php_pool_usuario)"
    usuario="${pool%% *}"; grupo="${pool#* }"
    if [[ -z "$usuario" ]] || ! id "$usuario" >/dev/null 2>&1; then
        err "No pude detectar el usuario del pool PHP-FPM; no toco permisos a ciegas."
        ps -eo user,args 2>/dev/null | grep '[p]hp-fpm' | sed 's/^/  /'
        return 1
    fi
    [[ -n "$grupo" ]] && getent group "$grupo" >/dev/null 2>&1 || grupo="$(id -gn "$usuario")"
    info "Usuario real de PHP-FPM: $usuario (grupo $grupo). Reparando permisos de Laravel..."
    mkdir -p "$app/storage/framework/views" "$app/storage/framework/cache" \
        "$app/storage/framework/sessions" "$app/storage/logs" "$app/bootstrap/cache"
    # Si storage/bootstrap son enlaces, trabajar sobre el destino real.
    storage_real="$(readlink -f "$app/storage" 2>/dev/null || echo "$app/storage")"
    bootstrap_real="$(readlink -f "$app/bootstrap/cache" 2>/dev/null || echo "$app/bootstrap/cache")"
    vistas="$storage_real/framework/views"
    mkdir -p "$vistas" "$storage_real/framework/cache" "$storage_real/framework/sessions" \
        "$storage_real/logs" "$bootstrap_real"
    echo "Cadena de permisos hasta las vistas (antes):"
    xpanel_mostrar_cadena_permisos "$vistas"
    # Carpetas padre: el usuario del pool necesita poder ATRAVESARLAS (x).
    # Sin x en cualquier padre, el chown de storage no sirve de nada.
    acumulado=""
    local IFS='/'
    for parte in $app; do
        [[ -z "$parte" ]] && continue
        acumulado="$acumulado/$parte"
        [[ -d "$acumulado" ]] && chmod a+x "$acumulado" 2>/dev/null
    done
    unset IFS
    chmod a+x "$app" 2>/dev/null
    # Vistas compiladas viejas (con dueño equivocado) fuera; se regeneran solas.
    rm -f "$vistas"/*.php 2>/dev/null
    chown -R "$usuario:$grupo" "$storage_real" "$bootstrap_real"
    find "$storage_real" "$bootstrap_real" -type d -exec chmod 775 {} + 2>/dev/null
    find "$storage_real" "$bootstrap_real" -type f -exec chmod 664 {} + 2>/dev/null
    # El .env debe poder leerlo el pool (si quedó root 600, Laravel también falla).
    if [[ -f "$app/.env" ]]; then
        chgrp "$grupo" "$app/.env" 2>/dev/null; chmod 640 "$app/.env" 2>/dev/null
    fi
    # ¿Montaje de solo lectura? Entonces ningún chmod lo arregla.
    if command -v findmnt >/dev/null 2>&1; then
        local opciones_montaje
        opciones_montaje="$(findmnt -no OPTIONS --target "$vistas" 2>/dev/null | head -1)"
        case ",$opciones_montaje," in
            *,ro,*) err "La ruta está en un montaje de SOLO LECTURA ($opciones_montaje); hay que remontar rw." ;;
        esac
    fi
    # AppArmor: solo revisar y avisar, nunca desactivarlo a ciegas.
    if command -v aa-status >/dev/null 2>&1 && aa-status --enabled 2>/dev/null; then
        local denegado
        denegado="$(journalctl -k --no-pager -n 200 2>/dev/null | grep -i 'apparmor.*DENIED' | tail -1)"
        [[ -n "$denegado" ]] && warn "AppArmor activo con denegaciones recientes: $denegado"
    fi
    # Verificación real: escribir como el usuario del pool, no solo mirar permisos.
    if xpanel_probar_escritura "$usuario" "$vistas"; then
        ok "Escritura verificada como $usuario en $vistas"
    else
        err "Sigue sin poder escribir como $usuario en $vistas"
        echo "Cadena de permisos (después):"
        xpanel_mostrar_cadena_permisos "$vistas"
        command -v getfacl >/dev/null 2>&1 && getfacl -p "$vistas" 2>/dev/null | sed 's/^/  /'
    fi
    unidad="$(xpanel_php_unit)"
    if [[ -n "$unidad" ]]; then
        systemctl restart "$unidad" 2>/dev/null \
            && ok "PHP-FPM ($unidad) reiniciado." \
            || warn "No pude reiniciar PHP-FPM ($unidad)."
    fi
    sleep 1
    if [[ "$puerto" =~ ^[0-9]+$ ]]; then
        codigo="$(xpanel_diag_curl "$puerto")"
        echo "Prueba local: 127.0.0.1:$puerto/login -> $codigo"
    fi
    if [[ "$codigo" == 500* ]]; then
        err "El panel SIGUE en 500 tras reparar permisos. Evidencia para foto:"
        echo "  Usuario PHP-FPM: $usuario:$grupo"
        xpanel_mostrar_cadena_permisos "$vistas"
        ls -ld "$storage_real" "$bootstrap_real" 2>/dev/null | sed 's/^/  /'
        echo "  Última línea del log nginx:"
        tail -n 50 /var/log/nginx/error.log 2>/dev/null | grep -E 'Permission denied|PHP Fatal|FastCGI' | tail -1 | sed 's/^/  /'
        echo "  Última línea del log Laravel:"
        tail -n 5 "$storage_real"/logs/*.log 2>/dev/null | tail -5 | sed 's/^/  /'
        return 1
    fi
    ok "Permisos reparados. Panel: $(xpanel_url)"
}

# Cuando falta el bloque del panel en nginx: lo crea/restaura y lo prueba.
xpanel_reparar_acceso() {
    local root puerto guardado sock destino enlace bak_destino="" bak_enlace=""
    root="$(xpanel_root_detectado)"
    if [[ -z "$root" ]]; then
        err "No encontré la raíz del panel (busqué /var/www/html/cp y /var/www/html/app/public con index.php)."
        warn "El panel no está instalado completo: reinstálalo con la opción 1) Instalar / reinstalar XPanel."
        return 1
    fi
    if [[ -n "$(xpanel_panel_listens)" ]]; then
        local p_actual codigo
        p_actual="$(xpanel_url_port)"
        codigo="$(xpanel_diag_curl "$p_actual")"
        if [[ "$codigo" == 500* ]]; then
            warn "El bloque existe pero el panel da HTTP 500 (permisos de Laravel)."
            read -rp "¿Reparar permisos de storage/bootstrap y probar de nuevo? [s/N]: " r
            [[ "$r" =~ ^[sS]$ ]] && xpanel_reparar_permisos_laravel "$p_actual" || info "Sin cambios."
        else
            info "El bloque del panel ya existe en nginx (prueba local: $codigo); usa 9) Diagnosticar acceso al panel."
        fi
        return 0
    fi
    guardado="$(xpanel_port_file Xpanelport)"
    [[ "$guardado" =~ ^[0-9]+$ ]] || guardado="$(xpanel_env_val PORT_PANEL)"
    [[ "$guardado" =~ ^[0-9]+$ ]] || guardado=8081
    puerto="$guardado"
    # Puerto guardado si está libre; si lo ocupa otro proceso, el siguiente libre.
    while [[ -n "$(xpanel_puerto_ocupante "$puerto")" ]]; do puerto=$((puerto+1)); done
    sock="$(xpanel_php_sock)"
    destino=/etc/nginx/sites-available/xpanel
    enlace=/etc/nginx/sites-enabled/xpanel
    warn "Falta el bloque del panel en nginx. Voy a crearlo así:"
    echo "  Archivo: $destino (enlace en sites-enabled)"
    echo "  Puerto: $puerto$([[ "$puerto" != "$guardado" ]] && echo " (el guardado $guardado estaba ocupado)")"
    echo "  Raíz: $root"
    echo "  PHP-FPM: unix:$sock"
    read -rp "¿Crear el bloque y reiniciar nginx? [s/N]: " r
    [[ "$r" =~ ^[sS]$ ]] || { info "Sin cambios."; return 0; }

    mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
    local sello; sello="$(date +%Y%m%d-%H%M%S)"
    if [[ -e "$destino" || -L "$destino" ]]; then
        bak_destino="$destino.xraypro-bak-$sello"; cp -a "$destino" "$bak_destino"
    fi
    if [[ -e "$enlace" || -L "$enlace" ]]; then
        bak_enlace="$enlace.xraypro-bak-$sello"; cp -a "$enlace" "$bak_enlace"
    fi
    xpanel_escribir_bloque_panel "$destino" "$puerto" "$root" "$sock"
    ln -sfn "$destino" "$enlace"
    if ! nginx -t; then
        err "nginx -t falló; revierto el bloque nuevo."
        rm -f "$enlace"
        if [[ -n "$bak_destino" ]]; then cp -a "$bak_destino" "$destino"; else rm -f "$destino"; fi
        [[ -n "$bak_enlace" ]] && cp -a "$bak_enlace" "$enlace"
        nginx -t >/dev/null 2>&1 && systemctl restart nginx 2>/dev/null
        return 1
    fi
    if [[ "$puerto" != "$guardado" ]]; then
        [[ -f /var/www/xpanelport ]] && cp /var/www/xpanelport "/var/www/xpanelport.xraypro-bak-$sello"
        [[ -f /var/www/html/app/.env ]] && cp /var/www/html/app/.env "/var/www/html/app/.env.xraypro-bak-$sello"
        xpanel_set_port_file Xpanelport "$puerto"
        [[ -f /var/www/html/app/.env ]] && sed -i "s|^PORT_PANEL=.*|PORT_PANEL=$puerto|" /var/www/html/app/.env
    fi
    ssh_fw_open "$puerto" tcp
    if systemctl restart nginx; then
        sleep 1
        ok "Bloque del panel creado y nginx reiniciado."
        local codigo; codigo="$(xpanel_diag_curl "$puerto")"
        echo "Prueba local: 127.0.0.1:$puerto/login -> $codigo"
        if [[ "$codigo" == 500* ]]; then
            warn "El panel responde 500: reparo permisos de Laravel."
            xpanel_reparar_permisos_laravel "$puerto"
        else
            ok "Panel: $(xpanel_url)"
        fi
    else
        err "nginx no arrancó; revisa Ver logs > nginx. Respaldo: ${bak_destino:-sin archivo previo}"
        return 1
    fi
}

xpanel_diagnosticar_acceso() {
    local p_env p_file p_url listens conf_real puerto_real ssl_real
    p_env="$(xpanel_env_val PORT_PANEL)"
    p_file="$(xpanel_port_file Xpanelport)"
    p_url="$(xpanel_url_port)"
    listens="$(xpanel_panel_listens)"
    conf_real=""; puerto_real=""; ssl_real=""
    if [[ -n "$listens" ]]; then
        IFS='|' read -r conf_real puerto_real ssl_real <<< "$(echo "$listens" | head -1)"
    fi

    info "=== Diagnóstico de acceso al panel XPanel ==="
    echo "Puerto guardado en xpanelport: ${p_file:-—}"
    echo "Puerto guardado en .env (PORT_PANEL): ${p_env:-—}"
    echo "Puerto que muestra la URL: ${p_url:-—}"
    echo "URL mostrada: $(xpanel_url)"
    echo
    info "Listen reales del bloque del panel en la config de nginx:"
    if [[ -n "$listens" ]]; then
        local c p s
        while IFS='|' read -r c p s; do
            [[ -n "$p" ]] && echo "  - $c -> listen $p ($s)"
        done <<< "$listens"
    else
        warn "  No encontré ningún bloque del panel (root /var/www/html/cp) en /etc/nginx."
        warn "  Puede estar en un archivo no habilitado o la config fue reemplazada."
    fi
    echo
    info "Puertos donde nginx escucha ahora mismo (ss):"
    local ss_nginx
    ss_nginx="$(ss -ltnp 2>/dev/null | grep '"nginx"' || true)"
    if [[ -n "$ss_nginx" ]]; then echo "$ss_nginx" | sed 's/^/  /'
    else warn "  nginx no aparece escuchando en ningún puerto (¿servicio caído?)."; fi
    echo "Estado nginx: $(systemctl is-active nginx 2>/dev/null)"
    echo
    info "Prueba local dentro de la VPS (curl a 127.0.0.1):"
    local probados=" " pt
    for pt in "$p_url" "$p_file" "$p_env" "$puerto_real"; do
        [[ "$pt" =~ ^[0-9]+$ ]] || continue
        case "$probados" in *" $pt "*) continue ;; esac
        probados="$probados$pt "
        echo "  - 127.0.0.1:$pt/login -> $(xpanel_diag_curl "$pt")"
    done
    echo
    info "Firewall local:"
    if command -v ufw >/dev/null 2>&1; then
        echo "  ufw: $(ufw status 2>/dev/null | head -1)"
        [[ -n "$p_url" ]] && ufw status 2>/dev/null | grep -E "^$p_url(/tcp)?[[:space:]]" | sed 's/^/  /'
    else
        echo "  ufw: no instalado"
    fi
    if command -v iptables >/dev/null 2>&1; then
        echo "  iptables INPUT: $(iptables -S INPUT 2>/dev/null | head -1)"
    fi
    echo

    # --- Conclusión y corrección ofrecida ---
    local guardado="${p_file:-$p_env}"
    if [[ -z "$listens" ]]; then
        err "Causa probable: nginx corre, pero su config activa no trae el bloque del panel;"
        err "por eso el puerto ${guardado:-8081} rechaza la conexión."
        echo "  1) Reparar acceso: crear/restaurar el bloque del panel en nginx"
        echo "  0) No tocar nada"
        read -rp "Elige: " r
        [[ "$r" == "1" ]] && xpanel_reparar_acceso
        return
    fi
    if [[ -n "$guardado" && "$guardado" != "$puerto_real" ]]; then
        warn "El puerto guardado ($guardado) NO coincide con el listen real del panel ($puerto_real en $conf_real)."
        warn "Por eso la URL mostrada rechaza la conexión: nada escucha en el $guardado."
        echo "  1) Usar el puerto real $puerto_real (actualizo xpanelport y .env, con respaldo)"
        echo "  2) Poner nginx a escuchar en el puerto guardado $guardado (edito la config, con respaldo)"
        echo "  0) No tocar nada"
        read -rp "Elige: " r
        case "$r" in
            1)
                [[ -f /var/www/xpanelport ]] && cp /var/www/xpanelport "/var/www/xpanelport.xraypro-bak-$(date +%Y%m%d-%H%M%S)"
                [[ -f /var/www/html/app/.env ]] && cp /var/www/html/app/.env "/var/www/html/app/.env.xraypro-bak-$(date +%Y%m%d-%H%M%S)"
                xpanel_set_port_file Xpanelport "$puerto_real"
                [[ -f /var/www/html/app/.env ]] && sed -i "s|^PORT_PANEL=.*|PORT_PANEL=$puerto_real|" /var/www/html/app/.env
                ssh_fw_open "$puerto_real" tcp
                ok "Puerto guardado corregido a $puerto_real. Panel: $(xpanel_url)"
                echo "Prueba local: 127.0.0.1:$puerto_real/login -> $(xpanel_diag_curl "$puerto_real")"
                ;;
            2)
                if ss -ltn 2>/dev/null | grep -q ":$guardado "; then
                    err "El puerto $guardado ya lo ocupa otro proceso; no edito nginx."
                    return
                fi
                local bak_conf="$conf_real.xraypro-bak-$(date +%Y%m%d-%H%M%S)"; cp "$conf_real" "$bak_conf"
                # xpanel_nginx_edit trabaja sobre la config por defecto; si el
                # bloque real vive en otro archivo, editar ese directamente.
                if [[ "$conf_real" == "$(xpanel_nginx_conf)" ]]; then
                    xpanel_nginx_edit puerto "$guardado" || return
                else
                    python3 - "$conf_real" "$guardado" <<'PYEOF'
import re, sys
conf, puerto = sys.argv[1], sys.argv[2]
txt = open(conf).read(); salida = None
for m in re.finditer(r'server\s*\{', txt):
    i = m.end(); depth = 1; j = i
    while j < len(txt) and depth:
        depth += {'{': 1, '}': -1}.get(txt[j], 0); j += 1
    bloque = txt[m.start():j]
    if '/var/www/html/cp' not in bloque:
        continue
    nuevo = re.sub(r'(listen\s+(?:\[::\]:|[\d.]+:)?)\d+', r'\g<1>' + puerto, bloque, count=1)
    salida = txt[:m.start()] + nuevo + txt[j:]
    break
if salida is None:
    sys.exit(1)
open(conf, 'w').write(salida)
PYEOF
                    if [[ $? -ne 0 ]] || ! nginx -t >/dev/null 2>&1; then
                        cp "$bak_conf" "$conf_real" 2>/dev/null || true
                        err "La config quedó mal; revisa el respaldo junto a $conf_real."
                        return
                    fi
                    systemctl restart nginx 2>/dev/null || true
                fi
                ssh_fw_open "$guardado" tcp
                sleep 1
                ok "nginx ahora escucha en el $guardado. Panel: $(xpanel_url)"
                echo "Prueba local: 127.0.0.1:$guardado/login -> $(xpanel_diag_curl "$guardado")"
                ;;
            *) info "Sin cambios." ;;
        esac
        return
    fi

    # Puerto guardado y listen coinciden: ¿responde en local?
    local destino="${puerto_real:-$guardado}"
    if [[ "$destino" =~ ^[0-9]+$ ]] && ss -ltn 2>/dev/null | grep -q ":$destino "; then
        local codigo_diag; codigo_diag="$(xpanel_diag_curl "$destino")"
        ok "El puerto $destino coincide y algo escucha ahí; prueba local: $codigo_diag"
        if [[ "$codigo_diag" == 500* ]]; then
            warn "HTTP 500: casi seguro permisos de Laravel (storage no escribible por el usuario de PHP-FPM)."
            read -rp "¿Reparar permisos de storage/bootstrap y probar de nuevo? [s/N]: " r
            [[ "$r" =~ ^[sS]$ ]] && xpanel_reparar_permisos_laravel "$destino" || info "Sin cambios."
            return
        fi
        warn "Si en el navegador sigue sin cargar, el bloqueo es el firewall:"
        warn "el del servidor (ufw/iptables) o el del proveedor (OVH). Ofrezco abrirlo aquí:"
        read -rp "¿Abrir el puerto $destino en ufw/iptables de esta VPS? [s/N]: " r
        if [[ "$r" =~ ^[sS]$ ]]; then
            ssh_fw_open "$destino" tcp
            if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
                ufw allow "$destino/tcp" >/dev/null 2>&1 && ok "ufw: puerto $destino abierto."
            fi
            if command -v iptables >/dev/null 2>&1; then
                iptables -C INPUT -p tcp --dport "$destino" -j ACCEPT 2>/dev/null \
                    || iptables -I INPUT -p tcp --dport "$destino" -j ACCEPT 2>/dev/null
                ok "iptables: regla ACCEPT para el puerto $destino."
            fi
            warn "Si aún no abre desde fuera, revisa el firewall de OVH para el puerto $destino."
        fi
    else
        err "El listen del panel es $destino pero nada escucha ahí: nginx no cargó ese bloque."
        warn "Revisa: sites-enabled debe incluir $conf_real y nginx -t debe pasar."
        nginx -t 2>&1 | sed 's/^/  /'
        read -rp "¿Reiniciar nginx ahora? [s/N]: " r
        if [[ "$r" =~ ^[sS]$ ]]; then
            systemctl restart nginx 2>/dev/null \
                && ok "nginx reiniciado. Prueba local: $(xpanel_diag_curl "$destino")" \
                || err "nginx no arrancó; revisa Ver logs > nginx."
        fi
    fi
}


# ---------- panel principal TURBO PANEL (propio, PHP+SQLite) ----------
# Panel nuestro: sin ionCube, sin licencia ni llamadas externas. Los archivos
# viven en el repo (turbopanel/) y el script los baja de ahi; si la descarga
# falla usa la copia local guardada en $BASE_DIR/turbopanel-src.
TP_DIR="/var/www/turbopanel"
TP_CONF="/etc/nginx/sites-available/turbopanel"
TP_LINK="/etc/nginx/sites-enabled/turbopanel"
TP_STATE="$BASE_DIR/turbopanel.env"
TP_SRC="$BASE_DIR/turbopanel-src"
TP_FILES="index.php lib.php checkuser.php apply-ssh.php apply-xray.php apply-singbox.php install.sh"

turbo_instalado() { [[ -f "$TP_DIR/index.php" && -f "$TP_DIR/lib.php" ]]; }

turbo_state_get() {  # clave -> valor
    [[ -f "$TP_STATE" ]] && grep -m1 "^$1=" "$TP_STATE" | cut -d= -f2-
}
turbo_state_set() {  # clave valor
    mkdir -p "$BASE_DIR"; touch "$TP_STATE"
    if grep -q "^$1=" "$TP_STATE"; then sed -i "s|^$1=.*|$1=$2|" "$TP_STATE"
    else echo "$1=$2" >> "$TP_STATE"; fi
}

turbo_port() {
    local p; p="$(turbo_state_get port)"
    if [[ -z "$p" && -f "$TP_CONF" ]]; then
        p="$(grep -m1 -oE 'listen[[:space:]]+(\[::\]:)?[0-9]+' "$TP_CONF" | grep -oE '[0-9]+$')"
    fi
    echo "${p:-8989}"
}

# Puerto HTTPS del panel: por defecto 8443, nunca hace falta el 443.
turbo_ssl_port() {
    local p; p="$(turbo_state_get ssl_port)"
    echo "${p:-8443}"
}

turbo_url() {
    local dominio; dominio="$(turbo_state_get domain)"
    if [[ "$(turbo_state_get ssl)" == "True" && -n "$dominio" ]]; then
        echo "https://$dominio:$(turbo_ssl_port)/"
    else
        echo "http://$(server_address):$(turbo_port)/"
    fi
}

turbo_url_http() { echo "http://$(server_address):$(turbo_port)/"; }

turbo_codigo_local() {  # [puerto] -> codigo HTTP de /login
    local codigo
    if [[ -n "${1:-}" ]]; then
        codigo="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "http://127.0.0.1:$1/login" 2>/dev/null)"
        if [[ -z "$codigo" || "$codigo" == "000" ]]; then
            codigo="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 3 "https://127.0.0.1:$1/login" 2>/dev/null)"
        fi
    else
        codigo="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "http://127.0.0.1:$(turbo_port)/login" 2>/dev/null)"
        if [[ ( -z "$codigo" || "$codigo" == "000" ) && "$(turbo_state_get ssl)" == "True" ]]; then
            codigo="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 3 "https://127.0.0.1:$(turbo_ssl_port)/login" 2>/dev/null)"
        fi
    fi
    echo "${codigo:-000}"
}

# Pide el puerto HTTPS (defecto 8443) y lo guarda. El panel NO usa 80/443:
# HTTP va en su puerto (defecto 8989) y HTTPS en este (defecto 8443).
turbo_pedir_puerto_ssl() {
    local actual nuevo ocupante
    actual="$(turbo_ssl_port)"
    read -rp "Puerto HTTPS del panel [$actual]: " nuevo
    nuevo="${nuevo:-$actual}"
    [[ "$nuevo" =~ ^[0-9]+$ ]] && (( nuevo >= 1 && nuevo <= 65535 )) \
        || { err "Puerto HTTPS no válido."; return 1; }
    if [[ "$nuevo" == "443" ]]; then
        warn "El 443 suele ocuparlo Xray; el panel no lo necesita (defecto 8443)."
    fi
    ocupante="$(xpanel_puerto_ocupante "$nuevo")"
    if [[ -n "$ocupante" && "$ocupante" != nginx* ]]; then
        err "El puerto $nuevo ya está ocupado por: $ocupante"; return 1
    fi
    turbo_state_set ssl_port "$nuevo"
    ok "HTTPS de TURBO PANEL irá en el puerto $nuevo (sin ocupar el 443)."
}

# Baja los archivos del panel al cache local. Orden: carpeta turbopanel/
# junto al script (repo clonado), repo raw, y si todo falla el cache previo.
turbo_fetch() {
    mkdir -p "$TP_SRC"
    local junto f tmp ok_todo=1
    junto="$(cd "$(dirname "$0")" 2>/dev/null && pwd)/turbopanel"
    for f in $TP_FILES; do
        if [[ -f "$junto/$f" ]]; then
            cp "$junto/$f" "$TP_SRC/$f" && continue
        fi
        tmp="$TP_SRC/.$f.tmp"
        if curl -Ls --max-time 60 -o "$tmp" "$REPO_RAW/turbopanel/$f?v=$(date +%s)" \
           && [[ -s "$tmp" ]] && grep -qiE "TURBO|tp_db|tp_checkuser|turbopanel" "$tmp"; then
            mv "$tmp" "$TP_SRC/$f"
        else
            rm -f "$tmp"
            if [[ -s "$TP_SRC/$f" ]]; then
                warn "No pude bajar $f; uso la copia local guardada."
            else
                err "No pude bajar $f ni hay copia local. Revisa internet y reintenta."
                ok_todo=0
            fi
        fi
    done
    [[ "$ok_todo" == "1" ]]
}

# Bloque nginx propio del panel: puerto_http [cert key puerto_https]
# HTTP siempre en su puerto (defecto 8989); si hay SSL, HTTPS va en su
# propio puerto (defecto 8443). El panel no necesita el 80 ni el 443.
turbo_escribir_bloque() {
    local puerto="$1" cert="${2:-}" key="${3:-}" ssl_puerto="${4:-$(turbo_ssl_port)}"
    local sock include_php cuerpo
    sock="$(xpanel_php_sock)"
    if [[ -f /etc/nginx/snippets/fastcgi-php.conf ]]; then
        include_php='        include snippets/fastcgi-php.conf;'
    else
        include_php='        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;'
    fi
    cuerpo="    server_name _;
    root $TP_DIR;
    index index.php;
    client_max_body_size 20m;
    location / { try_files \$uri \$uri/ /index.php?\$query_string; }
    location ~ \\.php\$ {
$include_php
        fastcgi_pass unix:$sock;
    }
    location ~ /(data|apply-ssh\\.php|apply-xray\\.php|apply-singbox\\.php) { deny all; }"
    {
        echo "# Bloque de TURBO PANEL (creado por XRAYPRO; no tocar el default)"
        echo "server {"
        echo "    listen $puerto;"
        echo "    listen [::]:$puerto;"
        echo "$cuerpo"
        echo "}"
        if [[ -n "$cert" && -n "$key" && "$ssl_puerto" != "$puerto" ]]; then
            echo "server {"
            echo "    listen $ssl_puerto ssl;"
            echo "    listen [::]:$ssl_puerto ssl;"
            echo "    ssl_certificate $cert;"
            echo "    ssl_certificate_key $key;"
            echo "$cuerpo"
            echo "}"
        elif [[ -n "$cert" && -n "$key" ]]; then
            # Mismo puerto para HTTP y HTTPS no se puede: queda solo HTTPS.
            :
        fi
    } > "$TP_CONF"
    if [[ -n "$cert" && -n "$key" && "$ssl_puerto" == "$puerto" ]]; then
        # Reescribir como solo-HTTPS en ese puerto.
        {
            echo "# Bloque de TURBO PANEL (creado por XRAYPRO; no tocar el default)"
            echo "server {"
            echo "    listen $puerto ssl;"
            echo "    listen [::]:$puerto ssl;"
            echo "    ssl_certificate $cert;"
            echo "    ssl_certificate_key $key;"
            echo "$cuerpo"
            echo "}"
        } > "$TP_CONF"
    fi
}

# Reescribe el bloque conservando el SSL guardado, valida y recarga nginx.
# Si nginx -t falla, restaura el bloque y enlace anteriores.
turbo_aplicar_bloque() {  # puerto
    local puerto="$1" cert="" key="" bak="" link_bak=0
    if [[ "$(turbo_state_get ssl)" == "True" ]]; then
        cert="$(turbo_state_get cert)"; key="$(turbo_state_get key)"
        [[ -f "$cert" && -f "$key" ]] || { cert=""; key=""; }
    fi
    mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
    if [[ -f "$TP_CONF" ]]; then bak="$TP_CONF.xraypro-bak"; cp "$TP_CONF" "$bak"; fi
    [[ -L "$TP_LINK" || -f "$TP_LINK" ]] && link_bak=1
    turbo_escribir_bloque "$puerto" "$cert" "$key" "$(turbo_ssl_port)"
    ln -sf "$TP_CONF" "$TP_LINK"
    if ! nginx -t >/dev/null 2>&1; then
        err "La config de nginx quedó mal; restauro la anterior:"
        nginx -t 2>&1 | sed 's/^/  /'
        if [[ -n "$bak" ]]; then cp "$bak" "$TP_CONF"; else rm -f "$TP_CONF"; fi
        [[ "$link_bak" == "0" ]] && rm -f "$TP_LINK"
        return 1
    fi
    systemctl reload nginx 2>/dev/null || systemctl restart nginx 2>/dev/null
}

turbo_checkuser_install() {
    local phpbin; phpbin="$(command -v php || echo /usr/bin/php)"
    cat > /etc/systemd/system/turbopanel-checkuser.service <<EOF
[Unit]
Description=TURBO PANEL CheckUser V2Ray puerto 89
After=network.target

[Service]
Type=simple
ExecStart=$phpbin -S 0.0.0.0:89 -t $TP_DIR $TP_DIR/checkuser.php
User=www-data
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable turbopanel-checkuser >/dev/null 2>&1 || true
    if systemctl is-active --quiet turbopanel-checkuser 2>/dev/null; then
        systemctl restart turbopanel-checkuser 2>/dev/null || true
        ok "CheckUser TURBO PANEL activo en el 89: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')"
    elif ss -ltn 2>/dev/null | grep -q ':89 '; then
        warn "El puerto 89 ya lo ocupa otro chequeo (script/XPanel/TX-UI)."
        warn "TURBO PANEL funciona igual; para usar el suyo: Panel web > 1) TURBO PANEL > 6) CheckUser 89."
    else
        systemctl restart turbopanel-checkuser 2>/dev/null || true
        ssh_fw_open 89 tcp
        sleep 1
        ok "CheckUser TURBO PANEL activo en el 89: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')"
    fi
}

# Asegura pdo_sqlite en la versión PHP que realmente sirve FPM (socket),
# no solo el metapaquete genérico: en el OVH php-sqlite3 no cubría php8.1-fpm
# y /login daba 500 "could not find driver".
turbo_php_sqlite_asegurar() {
    local sock php_u ver phpbin
    sock="$(xpanel_php_sock)"                       # /run/php/php8.1-fpm.sock
    ver="$(printf '%s' "$sock" | grep -oE 'php[0-9]+\.[0-9]+' | head -1 | sed 's/php//')"
    php_u="$(xpanel_php_unit)"
    [[ -z "$ver" && -n "$php_u" ]] && ver="$(printf '%s' "$php_u" | grep -oE '[0-9]+\.[0-9]+' | head -1)"
    [[ -z "$ver" ]] && ver="$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null)"
    [[ -n "$php_u" ]] || php_u="php${ver}-fpm"
    phpbin="$(command -v "php${ver}" || command -v php || echo /usr/bin/php)"

    _tp_sqlite_ok() {
        "$phpbin" -r 'exit((extension_loaded("pdo_sqlite") && in_array("sqlite", PDO::getAvailableDrivers(), true)) ? 0 : 1);' 2>/dev/null \
            && { [[ ! -d "/etc/php/${ver}/fpm/conf.d" ]] || ls "/etc/php/${ver}/fpm/conf.d/"*pdo_sqlite* >/dev/null 2>&1; }
    }
    if _tp_sqlite_ok; then
        ok "PHP ${ver} con pdo_sqlite verificado (FPM ${php_u})."
        return 0
    fi
    warn "Falta pdo_sqlite en PHP ${ver} (FPM ${php_u}); lo instalo ahora..."
    apt-get update -y >/dev/null 2>&1 || true
    ssh_apt "php${ver}-sqlite3"
    ssh_apt php-sqlite3
    if ! _tp_sqlite_ok; then
        # El paquete puede figurar instalado pero la extensión no cargar:
        # habilitarla en FPM/CLI y, si sigue, reinstalar el paquete de la versión.
        if command -v phpenmod >/dev/null 2>&1; then
            phpenmod -v "$ver" -s fpm pdo_sqlite sqlite3 >/dev/null 2>&1 || true
            phpenmod -v "$ver" -s cli pdo_sqlite sqlite3 >/dev/null 2>&1 || true
        fi
    fi
    if ! _tp_sqlite_ok; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y --reinstall "php${ver}-sqlite3" >/dev/null 2>&1 || true
        if command -v phpenmod >/dev/null 2>&1; then
            phpenmod -v "$ver" -s fpm pdo_sqlite sqlite3 >/dev/null 2>&1 || true
            phpenmod -v "$ver" -s cli pdo_sqlite sqlite3 >/dev/null 2>&1 || true
        fi
    fi
    systemctl restart "$php_u" >/dev/null 2>&1 || systemctl restart php-fpm >/dev/null 2>&1 || true
    sleep 1
    if _tp_sqlite_ok; then
        ok "pdo_sqlite instalado y verificado en PHP ${ver}; FPM reiniciado."
        return 0
    fi
    err "pdo_sqlite sigue sin cargar en PHP ${ver}. Revisa: apt install php${ver}-sqlite3 && phpenmod -v ${ver} pdo_sqlite"
    "$phpbin" -m 2>/dev/null | grep -i -E 'pdo|sqlite' | sed 's/^/  /'
    return 1
}

turbo_install() {
    local actual puerto libre ocupante r f usuario grupo php_u
    actual="$(turbo_port)"
    if turbo_instalado; then
        info "TURBO PANEL ya está instalado: esto lo actualiza sin tocar su BD ni usuarios."
    fi
    read -rp "Puerto HTTP del panel [$actual] (sin usar el 80): " puerto
    puerto="${puerto:-$actual}"
    [[ "$puerto" =~ ^[0-9]+$ ]] && (( puerto >= 1 && puerto <= 65535 )) \
        || { err "Puerto no válido."; return; }
    # Si el puerto lo ocupa otro bloque/servicio (ej. XPanel en el 8081),
    # ofrecer el siguiente libre en vez de chocar.
    ocupante="$(xpanel_puerto_ocupante "$puerto")"
    if [[ -n "$ocupante" && ! ( "$puerto" == "$actual" && -f "$TP_CONF" ) ]]; then
        libre=$((puerto+1))
        while [[ -n "$(xpanel_puerto_ocupante "$libre")" ]]; do libre=$((libre+1)); done
        warn "El puerto $puerto ya lo ocupa: $ocupante"
        read -rp "¿Instalar TURBO PANEL en el puerto libre $libre? [s/N]: " r
        [[ "$r" =~ ^[sS]$ ]] || { info "Cancelado; no cambié nada."; return; }
        puerto="$libre"
    fi
    info "Instalando dependencias (nginx, PHP-FPM, SQLite, cron)..."
    if ! command -v nginx >/dev/null 2>&1 || ! command -v php >/dev/null 2>&1; then
        apt-get update -y >/dev/null 2>&1 || true
    fi
    local paq
    for paq in nginx php-fpm php-sqlite3 curl sqlite3 cron; do ssh_apt "$paq"; done
    command -v nginx >/dev/null 2>&1 && command -v php >/dev/null 2>&1 \
        || { err "nginx o PHP no quedaron instalados; revisa apt."; return; }
    php_u="$(xpanel_php_unit)"
    systemctl enable --now nginx cron ${php_u:+"$php_u"} >/dev/null 2>&1 || true
    # Sin pdo_sqlite en el FPM real el panel da 500: instalar/verificar antes.
    turbo_php_sqlite_asegurar || return

    info "Descargando TURBO PANEL desde el repo (turbopanel/)..."
    turbo_fetch || return

    # Respaldo de la BD antes de actualizar; nunca se sobrescribe data/
    if [[ -f "$TP_DIR/data/turbopanel.sqlite" ]]; then
        local bk="/root/turbopanel-bd-respaldo-$(date +%Y%m%d-%H%M%S).sqlite"
        cp "$TP_DIR/data/turbopanel.sqlite" "$bk" && ok "Respaldo de la BD: $bk"
    fi
    mkdir -p "$TP_DIR/data"
    for f in index.php lib.php checkuser.php apply-ssh.php apply-xray.php apply-singbox.php; do
        cp "$TP_SRC/$f" "$TP_DIR/$f" || { err "No pude copiar $f a $TP_DIR."; return; }
    done
    # Permisos correctos desde la instalación (la causa del 500 en XPanel):
    # dueño = usuario real del pool PHP-FPM y BD creada como ese usuario.
    read -r usuario grupo <<< "$(xpanel_php_pool_usuario)"
    usuario="${usuario:-www-data}"; grupo="${grupo:-www-data}"
    chown -R "$usuario:$grupo" "$TP_DIR" 2>/dev/null || chown -R www-data:www-data "$TP_DIR"
    chmod 775 "$TP_DIR/data"; chmod 644 "$TP_DIR"/*.php
    if command -v sudo >/dev/null 2>&1; then
        sudo -u "$usuario" php -r 'require "/var/www/turbopanel/lib.php"; tp_db();' 2>/dev/null \
            || runuser -u "$usuario" -- php -r 'require "/var/www/turbopanel/lib.php"; tp_db();' 2>/dev/null \
            || warn "No pude inicializar la BD como $usuario; se creará en la primera entrada."
    fi
    chown -R "$usuario:$grupo" "$TP_DIR/data" 2>/dev/null || true

    turbo_state_set port "$puerto"
    if ! turbo_aplicar_bloque "$puerto"; then
        err "El panel quedó copiado pero nginx no aceptó el bloque (ver arriba)."
        warn "Si el choque es el bloque por defecto en el 80: Servicios > 5) Reparar nginx."
        return
    fi
    # Cron SSH: el panel web no tiene sudo; root aplica usuarios cada 5 min.
    local phpbin; phpbin="$(command -v php || echo /usr/bin/php)"
    { echo "*/5 * * * * root $phpbin $TP_DIR/apply-ssh.php >/dev/null 2>&1"
      echo "* * * * * root $phpbin $TP_DIR/apply-xray.php >/dev/null 2>&1"
      echo "* * * * * root $phpbin $TP_DIR/apply-singbox.php >/dev/null 2>&1"; } > /etc/cron.d/turbopanel
    chmod 644 /etc/cron.d/turbopanel
    turbo_checkuser_install
    ssh_fw_open "$puerto" tcp
    [[ "$(turbo_state_get ssl)" == "True" ]] && ssh_fw_open "$(turbo_ssl_port)" tcp
    sleep 1
    local codigo; codigo="$(turbo_codigo_local "$puerto")"
    if [[ "$codigo" == "200" ]]; then
        ok "TURBO PANEL listo. Prueba local /login: HTTP $codigo"
        ok "Entra por: $(turbo_url)"
        info "Primera entrada: crea tu administrador en la web."
    else
        err "TURBO PANEL instalado pero la prueba local /login dio HTTP $codigo (no lo doy por bueno)."
        warn "Últimas líneas de nginx:"
        tail -8 /var/log/nginx/error.log 2>/dev/null | sed 's/^/  /'
        warn "Revisa Servicios del panel y Ver logs; si el 80 choca, Servicios > 5) Reparar nginx."
    fi
}

turbo_estado() {
    local php_u admin="sin crear (primera entrada)"
    php_u="$(xpanel_php_unit)"
    if [[ -f "$TP_DIR/data/turbopanel.sqlite" ]] && command -v sqlite3 >/dev/null 2>&1; then
        local n; n="$(sqlite3 "$TP_DIR/data/turbopanel.sqlite" 'SELECT COUNT(*) FROM admins;' 2>/dev/null)"
        [[ "$n" =~ ^[0-9]+$ && "$n" -gt 0 ]] && admin="creado"
    fi
    render_card cyan "TURBO PANEL (principal)" \
        "Panel: $(turbo_instalado && echo instalado || echo 'no instalado')" \
        "URL: $(turbo_url)" \
        "HTTP: $(turbo_url_http)   HTTPS: puerto $(turbo_ssl_port) (sin 80/443)" \
        "Administrador: $admin" \
        "nginx: $(marca_estado "$(systemctl is-active nginx 2>/dev/null)")   PHP-FPM: $(marca_estado "$(systemctl is-active "${php_u:-php-fpm}" 2>/dev/null)")" \
        "CheckUser 89: $(marca_estado "$(systemctl is-active turbopanel-checkuser 2>/dev/null)")   Cron SSH: $([[ -f /etc/cron.d/turbopanel ]] && echo sí || echo no)" \
        "CheckUser responde: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')" \
        "Prueba local /login: HTTP $(turbo_codigo_local)" \
        "SSL: $([[ "$(turbo_state_get ssl)" == "True" ]] && echo "sí ($(turbo_state_get domain):$(turbo_ssl_port))" || echo 'no (HTTP)')" \
        "Nota: XPanel y TX-UI quedan como alternos."
}

turbo_servicios() {  # start|stop|restart
    local accion="$1" php_u
    php_u="$(xpanel_php_unit)"
    case "$accion" in
        start)
            ln -sf "$TP_CONF" "$TP_LINK"
            systemctl start nginx ${php_u:+"$php_u"} 2>/dev/null || true
            systemctl restart turbopanel-checkuser 2>/dev/null || true
            ;;
        stop)
            # Apagar solo este panel: quitar su bloque y su CheckUser.
            # nginx sigue para los demás paneles/servicios.
            rm -f "$TP_LINK"
            systemctl stop turbopanel-checkuser 2>/dev/null || true
            ;;
        restart)
            ln -sf "$TP_CONF" "$TP_LINK"
            systemctl restart ${php_u:+"$php_u"} 2>/dev/null || true
            systemctl restart turbopanel-checkuser 2>/dev/null || true
            ;;
    esac
    if nginx -t >/dev/null 2>&1; then
        systemctl reload nginx 2>/dev/null || systemctl restart nginx 2>/dev/null
        ok "TURBO PANEL: $accion OK. Prueba local /login: HTTP $(turbo_codigo_local)"
    else
        err "nginx -t falló; revisa Ver logs > nginx."
        nginx -t 2>&1 | sed 's/^/  /'
    fi
}

turbo_reparar_nginx() {
    local puerto ocupante proc pid conf libre r
    puerto="$(turbo_port)"
    conf="$(xpanel_nginx_conf)"
    info "Revisando quién ocupa los puertos 80, 443 y $puerto..."
    local pt
    for pt in 80 443 "$puerto"; do
        ocupante="$(xpanel_puerto_ocupante "$pt")"
        if [[ -n "$ocupante" ]]; then warn "Puerto $pt ocupado por: $ocupante"
        else info "Puerto $pt libre."; fi
    done
    ocupante="$(xpanel_puerto_ocupante 80)"
    proc="${ocupante%% *}"
    if [[ -n "$ocupante" && "$proc" != "nginx" && "$puerto" != "80" && -n "$conf" ]] \
       && xpanel_nginx_escucha_80 "$conf" default; then
        libre=8082
        while [[ -n "$(xpanel_puerto_ocupante "$libre")" ]]; do libre=$((libre+1)); done
        warn "El bloque por defecto de nginx quiere el 80 y choca con $ocupante."
        warn "TURBO PANEL va en su puerto $puerto; mover el default no lo afecta."
        read -rp "¿Mover el bloque por defecto del 80 al $libre? [s/N]: " r
        if [[ "$r" =~ ^[sS]$ ]]; then
            xpanel_mover_bloque_default "$conf" "$libre" || return
        fi
    fi
    if nginx -t; then
        systemctl restart nginx \
            && ok "nginx activo. TURBO PANEL: $(turbo_url) (prueba local HTTP $(turbo_codigo_local))" \
            || err "nginx no arrancó; revisa Ver logs > nginx."
    else
        err "nginx -t falló; no arranco nada. Revisa la config."
    fi
}

turbo_servicios_menu() {
    while true; do
        render_submenu cyan "SERVICIOS DE TURBO PANEL" \
            "1) Encender panel (bloque nginx + CheckUser)" \
            "2) Apagar panel (quita su bloque; nginx sigue)" \
            "3) Reiniciar panel" \
            "4) Ver estado y acceso" \
            "5) Reparar nginx (puerto 80 ocupado)"
        read -rp "Elige: " op
        case "$op" in
            1) turbo_servicios start ;;
            2) turbo_servicios stop ;;
            3) turbo_servicios restart ;;
            4) turbo_estado ;;
            5) turbo_reparar_nginx ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

turbo_cambiar_puerto() {
    turbo_instalado || { err "Primero instala TURBO PANEL (opción 1)."; return; }
    local actual nuevo
    actual="$(turbo_port)"
    read -rp "Puerto HTTP nuevo del panel [actual $actual] (HTTPS sigue en $(turbo_ssl_port)): " nuevo
    [[ "$nuevo" =~ ^[0-9]+$ ]] && (( nuevo >= 1 && nuevo <= 65535 )) || { err "Puerto no válido."; return; }
    if [[ "$nuevo" != "$actual" && -n "$(xpanel_puerto_ocupante "$nuevo")" ]]; then
        err "El puerto $nuevo ya está ocupado por: $(xpanel_puerto_ocupante "$nuevo")"; return
    fi
    turbo_aplicar_bloque "$nuevo" || return
    turbo_state_set port "$nuevo"
    ssh_fw_open "$nuevo" tcp
    sleep 1
    ok "Puerto de TURBO PANEL cambiado a $nuevo. Prueba local /login: HTTP $(turbo_codigo_local "$nuevo")"
    turbo_estado
}

turbo_ssl_aplicar() {  # cert key dominio
    turbo_state_set cert "$1"; turbo_state_set key "$2"
    turbo_state_set domain "$3"; turbo_state_set ssl "True"
    turbo_aplicar_bloque "$(turbo_port)" || return 1
    ssh_fw_open "$(turbo_port)" tcp
    ssh_fw_open "$(turbo_ssl_port)" tcp
    sleep 1
    ok "SSL activo en TURBO PANEL: $(turbo_url) (prueba local HTTP $(turbo_codigo_local))"
}

turbo_ssl_hooks() {  # nginx_en_80(0/1) servicio...
    local nginx80="$1"; shift
    mkdir -p /etc/letsencrypt/renewal-hooks/deploy \
             /etc/letsencrypt/renewal-hooks/pre \
             /etc/letsencrypt/renewal-hooks/post
    cat > /etc/letsencrypt/renewal-hooks/deploy/xraypro-turbopanel.sh <<'HOOK'
#!/bin/bash
systemctl reload nginx 2>/dev/null || systemctl restart nginx 2>/dev/null || true
HOOK
    chmod +x /etc/letsencrypt/renewal-hooks/deploy/xraypro-turbopanel.sh
    local svcs=() svc
    for svc in "$@"; do [[ -n "$svc" ]] && svcs+=("$svc"); done
    if [[ ${#svcs[@]} -eq 0 && "$nginx80" != "1" ]]; then
        rm -f /etc/letsencrypt/renewal-hooks/pre/xraypro-turbopanel.sh \
              /etc/letsencrypt/renewal-hooks/post/xraypro-turbopanel.sh
        return
    fi
    {
        echo '#!/bin/bash'
        for svc in "${svcs[@]:-}"; do
            [[ -n "$svc" ]] || continue
            case "$svc" in
                docker:*) echo "docker stop ${svc#docker:} >/dev/null 2>&1 || true" ;;
                *) echo "systemctl stop $svc 2>/dev/null || true" ;;
            esac
        done
        [[ "$nginx80" == "1" ]] && echo 'systemctl stop nginx 2>/dev/null || true'
        echo 'exit 0'
    } > /etc/letsencrypt/renewal-hooks/pre/xraypro-turbopanel.sh
    {
        echo '#!/bin/bash'
        for svc in "${svcs[@]:-}"; do
            [[ -n "$svc" ]] || continue
            case "$svc" in
                docker:*) echo "docker start ${svc#docker:} >/dev/null 2>&1 || true" ;;
                *) echo "systemctl start $svc 2>/dev/null || true" ;;
            esac
        done
        [[ "$nginx80" == "1" ]] && echo 'systemctl start nginx 2>/dev/null || true'
        echo 'exit 0'
    } > /etc/letsencrypt/renewal-hooks/post/xraypro-turbopanel.sh
    chmod +x /etc/letsencrypt/renewal-hooks/pre/xraypro-turbopanel.sh \
             /etc/letsencrypt/renewal-hooks/post/xraypro-turbopanel.sh
    info "Renovación automática: se pausará lo mismo unos segundos cada ~60 días."
}

# Mismo flujo que el SSL de XPanel: detecta el ocupante del 80 (servicio o
# contenedor Docker), lo pausa solo con confirmación y lo restaura siempre.
turbo_ssl_letsencrypt() {
    turbo_instalado || { err "Primero instala TURBO PANEL (opción 1)."; return; }
    local dominio_def dominio conf r
    dominio_def="$(turbo_state_get domain)"
    [[ -z "$dominio_def" ]] && dominio_def="$(py_get domain 2>/dev/null)"
    read -rp "Dominio que apunta a esta VPS [$dominio_def]: " dominio
    dominio="${dominio:-$dominio_def}"
    [[ "$dominio" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && "$dominio" == *.* ]] \
        || { err "Escribe un dominio válido, ej: panel.tudominio.com"; return; }
    info "El panel quedará en HTTPS puerto $(turbo_ssl_port) (defecto 8443), sin ocupar el 443."
    info "Ojo: Let's Encrypt valida por HTTP y necesita el puerto 80 libre solo un momento"
    info "(pauso el ocupante con tu confirmación y lo restauro), o se valida por DNS."
    info "El autofirmado (opción 2) no necesita el 80 en ningún momento."
    turbo_pedir_puerto_ssl || return
    ssh_apt certbot
    command -v certbot >/dev/null 2>&1 \
        || { err "certbot no quedó instalado; no toco ningún servicio."; return; }
    conf="$(xpanel_nginx_conf)"
    if [[ "$(turbo_port)" != "80" ]] && xpanel_nginx_escucha_80 "$conf" default; then
        local libre=8082
        while [[ -n "$(xpanel_puerto_ocupante "$libre")" ]]; do libre=$((libre+1)); done
        warn "El bloque por defecto de nginx escucha en el 80 y choca con quien lo ocupe."
        read -rp "¿Mover ese bloque al puerto $libre? (TURBO PANEL sigue en el $(turbo_port)) [s/N]: " r
        if [[ "$r" =~ ^[sS]$ ]]; then
            xpanel_mover_bloque_default "$conf" "$libre" || return
            systemctl is-active --quiet nginx && systemctl restart nginx 2>/dev/null || true
        fi
    fi
    local ocupantes proc pid svc_cg svc pausar=() no_pausables=() nginx_ocupa=0 docker_ocupa=0 pausar_docker=()
    ocupantes="$(xpanel_puerto_ocupantes 80)"
    if [[ -n "$ocupantes" ]]; then
        warn "El puerto 80 está ocupado; Let's Encrypt lo necesita libre unos segundos:"
        while read -r proc pid; do
            [[ -n "$proc" ]] || continue
            svc_cg="$(xpanel_servicio_de_cgroup "$(cat /proc/"$pid"/cgroup 2>/dev/null)")"
            echo "  - proceso $proc (pid $pid)${svc_cg:+, servicio $svc_cg}"
            if [[ "$proc" == "nginx" && "$svc_cg" == "nginx" ]] \
               && systemctl is-active --quiet nginx; then
                nginx_ocupa=1; continue
            fi
            if [[ "$proc" == "docker-proxy" || "$svc_cg" == "docker" ]]; then
                docker_ocupa=1; continue
            fi
            svc="$(xpanel_servicio_pausable "$proc" "$svc_cg")"
            if [[ -n "$svc" ]] && ! systemctl cat "$svc" >/dev/null 2>&1; then
                case "$svc" in
                    tx-ui) systemctl cat x-ui >/dev/null 2>&1 && svc="x-ui" || svc="" ;;
                    x-ui)  systemctl cat tx-ui >/dev/null 2>&1 && svc="tx-ui" || svc="" ;;
                    *) svc="" ;;
                esac
            fi
            if [[ -n "$svc" ]]; then
                case " ${pausar[*]:-} " in *" $svc "*) ;; *) pausar+=("$svc") ;; esac
            else
                no_pausables+=("$proc (pid $pid)${svc_cg:+, servicio $svc_cg}")
            fi
        done <<< "$ocupantes"
    else
        info "El puerto 80 está libre."
    fi
    if [[ "$docker_ocupa" == "1" ]]; then
        local contenedores cid cnombre
        contenedores="$(xpanel_docker_contenedores_80)"
        if [[ -n "$contenedores" ]]; then
            warn "El puerto 80 lo publica Docker. Contenedor(es) que lo usan:"
            while read -r cid cnombre; do
                [[ -n "$cnombre" ]] || continue
                echo "  - contenedor $cnombre ($cid)"
                case " ${pausar_docker[*]:-} " in *" $cnombre "*) ;; *) pausar_docker+=("$cnombre") ;; esac
            done <<< "$contenedores"
        else
            warn "No pude aislar el contenedor Docker que publica el 80."
            warn "La alternativa es pausar el servicio docker completo unos segundos."
            case " ${pausar[*]:-} " in *" docker "*) ;; *) pausar+=("docker") ;; esac
        fi
    fi
    if [[ ${#no_pausables[@]} -gt 0 ]]; then
        err "No pauso esto porque no sé si es seguro (nunca mato procesos):"
        local np; for np in "${no_pausables[@]}"; do echo "  - $np"; done
        err "No cambié nada. Libera el puerto 80 a mano o usa la opción 2 (autofirmado)."
        return
    fi
    if [[ ${#pausar[@]} -gt 0 || ${#pausar_docker[@]} -gt 0 || "$nginx_ocupa" == "1" ]]; then
        local lista="${pausar[*]:-}" cdocker
        for cdocker in "${pausar_docker[@]:-}"; do
            [[ -n "$cdocker" ]] && lista="${lista:+$lista + }contenedor Docker $cdocker"
        done
        [[ "$nginx_ocupa" == "1" ]] && lista="${lista:+$lista + }nginx"
        warn "Para emitir el certificado hay que pausar: $lista"
        warn "Solo durante la emisión (segundos); se restaura SIEMPRE al terminar."
        read -rp "¿Pausar $lista y pedir el certificado? [s/N]: " r
        [[ "$r" =~ ^[sS]$ ]] || { info "Cancelado; no cambié nada. La opción 2 (autofirmado) no necesita el 80."; return; }
    fi
    XPANEL_SSL_PAUSADOS=(); XPANEL_SSL_DOCKER_PAUSADOS=(); XPANEL_SSL_NGINX_PAUSADO=0
    trap 'xpanel_ssl_restaurar; trap - INT TERM EXIT; return 130' INT TERM
    trap 'xpanel_ssl_restaurar' EXIT
    local svc2 cont2 espera
    for svc2 in "${pausar[@]:-}"; do
        [[ -n "$svc2" ]] || continue
        info "Pausando $svc2..."
        if systemctl stop "$svc2" 2>/dev/null; then XPANEL_SSL_PAUSADOS+=("$svc2")
        else err "No pude pausar $svc2; restauro y cancelo."
             xpanel_ssl_restaurar; trap - INT TERM EXIT; return; fi
    done
    for cont2 in "${pausar_docker[@]:-}"; do
        [[ -n "$cont2" ]] || continue
        info "Pausando el contenedor Docker $cont2..."
        if docker stop "$cont2" >/dev/null 2>&1; then XPANEL_SSL_DOCKER_PAUSADOS+=("$cont2")
        else err "No pude pausar el contenedor $cont2; restauro y cancelo."
             xpanel_ssl_restaurar; trap - INT TERM EXIT; return; fi
    done
    if [[ "$nginx_ocupa" == "1" ]]; then
        info "Pausando nginx..."
        systemctl stop nginx 2>/dev/null && XPANEL_SSL_NGINX_PAUSADO=1
    fi
    for espera in 1 2 3 4 5; do
        [[ -z "$(xpanel_puerto_ocupantes 80)" ]] && break
        sleep 1
    done
    if [[ -n "$(xpanel_puerto_ocupantes 80)" ]]; then
        err "El puerto 80 sigue ocupado tras pausar; no mato procesos. Restauro todo."
        xpanel_ssl_restaurar; trap - INT TERM EXIT
        systemctl start nginx 2>/dev/null || true
        return
    fi
    ssh_fw_open 80 tcp
    info "Pidiendo el certificado a Let's Encrypt para $dominio..."
    certbot certonly --standalone -d "$dominio" --agree-tos --register-unsafely-without-email -n --keep-until-expiring
    local rc=$?
    if [[ $rc -ne 0 || ! -f "/etc/letsencrypt/live/$dominio/fullchain.pem" ]]; then
        err "No se pudo obtener el certificado. Revisa que $dominio apunte a esta VPS"
        err "y que el puerto 80 se alcance desde internet (firewall del proveedor)."
        xpanel_ssl_restaurar; trap - INT TERM EXIT
        systemctl start nginx 2>/dev/null || true
        return
    fi
    ok "Certificado obtenido para $dominio."
    # Guardar el SSL sin arrancar nginx todavía: primero restaurar el
    # ocupante del 80 para que no pierda su puerto contra nginx.
    turbo_state_set cert "/etc/letsencrypt/live/$dominio/fullchain.pem"
    turbo_state_set key "/etc/letsencrypt/live/$dominio/privkey.pem"
    turbo_state_set domain "$dominio"; turbo_state_set ssl "True"
    local nginx80=0
    xpanel_nginx_escucha_80 "$conf" cualquiera && nginx80=1
    local hooks_args=("${XPANEL_SSL_PAUSADOS[@]:-}") hc
    for hc in "${XPANEL_SSL_DOCKER_PAUSADOS[@]:-}"; do
        [[ -n "$hc" ]] && hooks_args+=("docker:$hc")
    done
    turbo_ssl_hooks "$nginx80" "${hooks_args[@]:-}"
    xpanel_ssl_restaurar; trap - INT TERM EXIT
    if turbo_aplicar_bloque "$(turbo_port)"; then
        ssh_fw_open "$(turbo_ssl_port)" tcp
        sleep 1
        ok "SSL activo en TURBO PANEL: $(turbo_url) (prueba local HTTP $(turbo_codigo_local))"
    else
        warn "El certificado quedó guardado; falta que nginx acepte el bloque (ver arriba)."
    fi
}

turbo_ssl_autofirmado() {
    turbo_instalado || { err "Primero instala TURBO PANEL (opción 1)."; return; }
    local dir="$BASE_DIR/turbopanel-ssl" host
    host="$(turbo_state_get domain)"; [[ -z "$host" ]] && host="$(server_address)"
    mkdir -p "$dir"
    if ! openssl req -x509 -nodes -days 1095 -newkey rsa:2048 \
        -keyout "$dir/privkey.pem" -out "$dir/fullchain.pem" \
        -subj "/CN=$host" >/dev/null 2>&1; then
        err "No se pudo generar el certificado autofirmado."; return
    fi
    info "Autofirmado: no necesita el 80 ni el 443; HTTPS va en su puerto."
    turbo_pedir_puerto_ssl || return
    warn "Autofirmado: el navegador mostrará aviso de seguridad al entrar."
    turbo_ssl_aplicar "$dir/fullchain.pem" "$dir/privkey.pem" "$host"
}

turbo_ssl_quitar() {
    turbo_state_set ssl "False"
    turbo_aplicar_bloque "$(turbo_port)" || return
    rm -f /etc/letsencrypt/renewal-hooks/pre/xraypro-turbopanel.sh \
          /etc/letsencrypt/renewal-hooks/post/xraypro-turbopanel.sh \
          /etc/letsencrypt/renewal-hooks/deploy/xraypro-turbopanel.sh
    ok "SSL quitado; TURBO PANEL vuelve a HTTP: $(turbo_url)"
}

turbo_ssl_menu() {
    while true; do
        render_submenu cyan "SSL DE TURBO PANEL" \
            "1) Activar HTTPS con Let's Encrypt (dominio; panel en 8443)" \
            "2) Activar HTTPS autofirmado (sin dominio ni puerto 80)" \
            "3) Quitar SSL (volver a HTTP)" \
            "4) Ver estado y acceso"
        read -rp "Elige: " op
        case "$op" in
            1) turbo_ssl_letsencrypt ;;
            2) turbo_ssl_autofirmado ;;
            3) turbo_ssl_quitar ;;
            4) turbo_estado ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

turbo_checkuser_on() {
    if systemctl is-active --quiet turbopanel-checkuser 2>/dev/null; then
        ok "CheckUser 89 de TURBO PANEL ya está encendido: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')"
        return
    fi
    if ss -ltn 2>/dev/null | grep -q ':89 '; then
        local pid svc proc
        pid="$(ss -ltnp 2>/dev/null | grep ':89 ' | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2)"
        proc="$(ps -p "$pid" -o comm= 2>/dev/null)"
        svc="$(xpanel_servicio_de_cgroup "$(cat /proc/"$pid"/cgroup 2>/dev/null)")"
        warn "El puerto 89 lo ocupa $proc${svc:+ (servicio $svc)}: por eso el CheckUser de TURBO PANEL está apagado."
        case "$svc" in
            ssh|sshd|"") err "No apago eso (SSH o desconocido). El 89 sigue con el otro chequeo."; return ;;
        esac
        read -rp "¿Apago el servicio $svc y enciendo el CheckUser de TURBO PANEL? (s/N): " r
        [[ "$r" =~ ^[sS]$ ]] || { info "Cancelado; el 89 sigue con el otro chequeo."; return; }
        systemctl stop "$svc" 2>/dev/null
        sleep 1
    fi
    systemctl enable turbopanel-checkuser >/dev/null 2>&1 || true
    systemctl restart turbopanel-checkuser 2>/dev/null || true
    ssh_fw_open 89 tcp
    sleep 1
    if systemctl is-active --quiet turbopanel-checkuser; then
        ok "CheckUser 89 de TURBO PANEL encendido: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')"
    else
        err "No arrancó. Registro:"
        journalctl -u turbopanel-checkuser -n 8 --no-pager 2>/dev/null | tail -8
    fi
}

turbo_checkuser_menu() {
    while true; do
        render_submenu cyan "CHECKUSER V2RAY 89 (TURBO PANEL)" \
            "Estado: $(marca_estado "$(systemctl is-active turbopanel-checkuser 2>/dev/null)")" \
            "1) Encender CheckUser 89" \
            "2) Apagar CheckUser 89" \
            "3) Reiniciar CheckUser 89" \
            "4) Reparar / reinstalar CheckUser 89" \
            "5) Probar respuesta"
        read -rp "Elige: " op
        case "$op" in
            1) turbo_checkuser_on ;;
            2) systemctl stop turbopanel-checkuser 2>/dev/null; ok "CheckUser 89 apagado." ;;
            3) systemctl restart turbopanel-checkuser 2>/dev/null; ok "CheckUser 89 reiniciado." ;;
            4) turbo_checkuser_install; turbo_checkuser_on ;;
            5) echo "Respuesta: $(curl -s --max-time 3 'http://127.0.0.1:89/?uuid=prueba')" ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

turbo_logs_menu() {
    while true; do
        render_submenu cyan "LOGS DE TURBO PANEL" \
            "1) nginx (errores)" \
            "2) PHP-FPM" \
            "3) CheckUser 89" \
            "4) Cron SSH (apply-ssh)"
        read -rp "Elige: " op
        case "$op" in
            1) tail -30 /var/log/nginx/error.log 2>/dev/null || warn "Sin log de nginx." ;;
            2) journalctl -u "$(xpanel_php_unit)" -n 30 --no-pager 2>/dev/null | tail -30 ;;
            3) journalctl -u turbopanel-checkuser -n 30 --no-pager 2>/dev/null | tail -30 ;;
            4) grep -i turbopanel /var/log/syslog 2>/dev/null | tail -20 || journalctl -u cron -n 20 --no-pager 2>/dev/null | tail -20 ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

turbo_desinstalar() {
    warn "Esto quita TURBO PANEL, su bloque nginx, su CheckUser 89 y su cron SSH."
    warn "nginx y PHP quedan instalados; tus usuarios del script no se tocan."
    read -rp "Escribe BORRAR para confirmar: " r
    [[ "$r" == "BORRAR" ]] || { info "Cancelado."; return; }
    local bk="/root/turbopanel-respaldo-antes-borrar-$(date +%Y%m%d-%H%M%S).tar.gz"
    tar -czf "$bk" "$TP_DIR/data" "$TP_STATE" 2>/dev/null && ok "Respaldo de BD y acceso: $bk"
    systemctl stop turbopanel-checkuser 2>/dev/null || true
    systemctl disable turbopanel-checkuser >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/turbopanel-checkuser.service /etc/cron.d/turbopanel
    rm -f "$TP_LINK" "$TP_CONF" "$TP_STATE"
    rm -rf "$TP_DIR"
    systemctl daemon-reload
    nginx -t >/dev/null 2>&1 && { systemctl reload nginx 2>/dev/null || true; }
    ok "TURBO PANEL desinstalado."
}

turbo_menu() {
    while true; do
        render_submenu cyan "TURBO PANEL (principal)" \
            "1) Instalar / actualizar TURBO PANEL + CheckUser 89" \
            "2) Ver estado y acceso (URL)" \
            "3) Servicios del panel (encender/apagar/reiniciar)" \
            "4) Cambiar puerto del panel" \
            "5) SSL del panel (Let's Encrypt / autofirmado)" \
            "6) CheckUser V2Ray 89" \
            "7) Ver logs" \
            "8) Desinstalar panel"
        read -rp "Elige: " op
        case "$op" in
            1) turbo_install ;;
            2) turbo_estado ;;
            3) turbo_servicios_menu ;;
            4) turbo_cambiar_puerto ;;
            5) turbo_ssl_menu ;;
            6) turbo_checkuser_menu ;;
            7) turbo_logs_menu ;;
            8) turbo_desinstalar ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

xpanel_menu() {
    while true; do
        render_submenu cyan "PANEL XPANEL (alterno)" \
            "1) Instalar / reinstalar XPanel + CheckUser 89" \
            "2) Ver estado y acceso (URL y credenciales)" \
            "3) Servicios del panel (encender/apagar/reiniciar)" \
            "4) Cambiar puerto del panel" \
            "5) SSL del panel (Let's Encrypt / autofirmado)" \
            "6) CheckUser V2Ray 89" \
            "7) Ver logs" \
            "8) Desinstalar panel" \
            "9) Diagnosticar acceso al panel" \
            "10) Reparar acceso al panel (bloque nginx / permisos 500)"
        read -rp "Elige: " op
        case "$op" in
            1) xpanel_install ;;
            2) xpanel_estado ;;
            3) xpanel_servicios_menu ;;
            4) xpanel_cambiar_puerto ;;
            5) xpanel_ssl_menu ;;
            6) xpanel_checkuser_menu ;;
            7) xpanel_logs_menu ;;
            8) xpanel_desinstalar ;;
            9) xpanel_diagnosticar_acceso ;;
            10) xpanel_reparar_acceso ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

txui_menu() {
    while true; do
        local est; est="$(systemctl is-active x-ui 2>/dev/null)"
        render_submenu cyan "PANEL ANTERIOR TX-UI (alterno)" \
            "Estado: $(marca_estado "$est")" \
            "1) Instalar / actualizar panel TX-UI" \
            "2) Encender (modo panel: TX-UI manda en Xray)" \
            "3) Apagar (modo script: XRAYPRO manda en Xray)" \
            "4) Ver estado y credenciales" \
            "5) Cambiar contraseña del panel" \
            "6) Activar HTTPS (certificado Let's Encrypt)" \
            "7) Ruta secreta del panel (quita la alerta de seguridad)"
        read -rp "Elige: " op
        case "$op" in
            1) panel_install ;; 2) panel_encender ;; 3) panel_apagar ;;
            4) panel_estado ;; 5) panel_pass ;; 6) panel_https ;; 7) panel_ruta ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

panel_menu() {
    while true; do
        render_submenu cyan "PANEL WEB" \
            "1) Panel principal TURBO PANEL + CheckUser 89" \
            "2) Panel XPanel (alterno)" \
            "3) Panel anterior TX-UI (alterno)"
        read -rp "Elige: " op
        case "$op" in
            1) turbo_menu ;; 2) xpanel_menu ;; 3) txui_menu ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

menu() {
    while true; do
        clear
        render_main
        read -rp "Elige una opción: " choice
        case "$choice" in
            1) submenu_ssh_cuentas ;;
            2) submenu_xray ;;
            3) ssh_menu ;;
            4) submenu_herramientas ;;
            5) monitor_protocolos ;;
            6) telegram_menu; pause ;;
            7) self_update ;;
            8) uninstall_all ;;
            9) show_version; pause ;;
            10) panel_menu ;;
            0) break ;;
            *) err "Opción no válida." ;;
        esac
    done
}

# ---------- servicio ----------
svc_status() {
    local est_xray est_check puerto ip
    est_xray="$(systemctl is-active xray 2>/dev/null)"
    if panel_mode_on; then
        est_check="$(systemctl is-active x-ui 2>/dev/null)"
    else
        est_check="$(systemctl is-active xraypro-check 2>/dev/null)"
    fi
    puerto="$(py_get checkPort)"
    ip="$(curl -s -4 --max-time 3 https://api.ipify.org || echo '?')"
    render_card cyan "ESTADO DEL SERVICIO" \
        "Xray:          $(marca_estado "$est_xray")" \
        "Chequeo UUID:  $(marca_estado "$est_check")  (puerto $puerto)" \
        "Versión Xray:  $("$XRAY_BIN" version 2>/dev/null | head -1)" \
        "IP pública:    $ip" \
        "Prueba chequeo: $(curl -s --max-time 3 "http://127.0.0.1:$puerto/?uuid=prueba")"
    if [[ "$est_check" != "active" ]]; then
        local quien
        quien="$(ss -ltnp 2>/dev/null | grep ":$puerto " | head -1)"
        [[ -n "$quien" ]] && warn "El puerto de chequeo lo ocupa otro proceso: $quien"
        if panel_mode_on; then
            warn "Modo panel: el chequeo lo responde TX-UI; reinícialo con: systemctl restart x-ui"
        else
            warn "Si es el panel viejo (x-ui), apágalo: systemctl stop x-ui && systemctl disable x-ui"
            warn "Luego: systemctl restart xraypro-check"
        fi
    fi
}

change_check_port() {
    if panel_mode_on; then
        warn "Modo panel activo: el puerto de chequeo lo manda el panel TX-UI (ajuste turboUuidPort), no el script."
        return
    fi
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
    if [[ -f "$BASE_DIR/panel_mode" ]]; then
        systemctl stop xray xraypro-check 2>/dev/null || true
        systemctl disable xray xraypro-check >/dev/null 2>&1 || true
        systemctl restart x-ui 2>/dev/null || true
    else
        systemctl restart xray xraypro-check
    fi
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
    if ! bash -n "$tmp" 2>/dev/null || ! grep -q "render_main" "$tmp"; then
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

write_checkuser_server() {
    cat > "$BASE_DIR/checkuser_server.py" <<'PYEOF'
#!/usr/bin/env python3
# CheckUser SSH de XRAYPRO (lógica VPS-SV CHECK USER APKS):
#  basico -> POST /checkUser {user} : fecha y días (formato 1 o 2)
#  plus   -> POST /checkUser {user} : JSON completo (4GCheck)
#  GET /online -> usuarios SSH conectados
# Uso: checkuser_server.py <puerto> <datos> <modo> <formato>
import json, subprocess, sys
from datetime import date
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8888
DATA = sys.argv[2] if len(sys.argv) > 2 else "/etc/xraypro/users.json"
MODO = sys.argv[3] if len(sys.argv) > 3 else "plus"
FORMATO = sys.argv[4] if len(sys.argv) > 4 else "1"

def load():
    try:
        return json.load(open(DATA))
    except Exception:
        return {"ssh": {"users": []}}

def dias(fecha):
    if not fecha:
        return 3650
    if isinstance(fecha, (int, float)):
        return max(0, int((fecha - __import__("time").time()) // 86400))
    try:
        y, m, d = map(int, str(fecha).split("-"))
        return (date(y, m, d) - date.today()).days
    except Exception:
        return 0

def fecha_fmt(fecha):
    if not fecha:
        return ""
    try:
        y, m, d = fecha.split("-")
        return f"{y}/{m}/{d}" if FORMATO == "1" else f"{d}/{m}/{y}"
    except Exception:
        return fecha

def conexiones(nombre):
    try:
        out = subprocess.run(["pgrep", "-c", "-u", nombre], capture_output=True, text=True)
        return int(out.stdout.strip() or 0)
    except Exception:
        return 0

def buscar(nombre):
    for u in load().get("ssh", {}).get("users", []):
        if u.get("name") == nombre:
            return u
    return None

def respuesta(nombre):
    u = buscar(nombre)
    if not u:
        return None
    d = dias(u.get("expiry"))
    activo = bool(u.get("enable", True)) and d > 0
    if MODO == "basico":
        return {
            "username": nombre,
            "expiration_date": fecha_fmt(u.get("expiry")),
            "expiration_days": d,
            "status": "active" if activo else "expired",
        }
    con = conexiones(nombre)
    return {
        "username": nombre,
        "status": "active" if activo else "expired",
        "expiration_date": fecha_fmt(u.get("expiry")),
        "expiration_days": d,
        "limit_connections": u.get("maxConn", 1),
        "count_connections": con,
        "online": con > 0,
    }

class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send_json(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path)
        ruta = u.path.rstrip("/")
        if ruta in ("/online", "/server/online"):
            lista = []
            for usr in load().get("ssh", {}).get("users", []):
                c = conexiones(usr["name"])
                if c > 0:
                    lista.append({"username": usr["name"], "connections": c})
            self.send_json({"online": lista, "total": len(lista)})
            return
        if ruta in ("/checkUser", "/checkuser"):
            q = parse_qs(u.query)
            nombre = (q.get("user") or [""])[0]
            r = respuesta(nombre)
            self.send_json(r or {"error": "user not found", "username": nombre}, 200 if r else 404)
            return
        self.send_json({"error": "ruta no válida"}, 404)

    def do_POST(self):
        u = urlparse(self.path)
        try:
            n = int(self.headers.get("Content-Length") or 0)
            datos = json.loads(self.rfile.read(n) or b"{}")
        except Exception:
            datos = {}
        if u.path.rstrip("/") in ("/checkUser", "/checkuser"):
            nombre = datos.get("user") or datos.get("username") or ""
            r = respuesta(nombre)
            self.send_json(r or {"error": "user not found", "username": nombre}, 200 if r else 404)
            return
        self.send_json({"error": "ruta no válida"}, 404)

if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
PYEOF
    chmod 755 "$BASE_DIR/checkuser_server.py"
}

setup_wss() {
    ssh_apt stunnel4
    local lista; lista="$(ssh_ask_ports wss)"
    ssh_ports_set wss "$lista"; ssh_svc_set wss enabled True
    if ! systemctl is-active --quiet xraypro-ws 2>/dev/null; then
        setup_ws
    fi
    local wsp; wsp="$(ssh_svc_get ws port)"
    local actuales; actuales="$(stunnel_entries | paste -sd, -)"
    local nuevas="" p
    for p in $(echo "$lista" | tr ',' ' '); do
        [[ "$actuales" == *"$p:"* ]] || nuevas="$nuevas,$p:$wsp"
    done
    stunnel_entries_set "$actuales$nuevas"
    stunnel_apply
    ok "WebSocket+SSL (WSS) en puertos: $lista -> WS ($wsp) -> SSH"
}

write_pyproxy() {
    cat > "$BASE_DIR/pyproxy.py" <<'PYEOF'
#!/usr/bin/env python3
"""Proxy Python estilo VPSSV actualizado para XRAYPRO.

Uso: pyproxy.py <puerto> <puerto_local> <codigo> <texto>

Métodos soportados:
- Payload HTTP con X-Real-Host (defecto 127.0.0.1:<puerto_local>) y X-Split.
- WebSocket directo: GET con Upgrade: websocket; tras responder reenvía
  el flujo crudo (SSH) sin perder bytes que vengan pegados al payload.
- HTTP CONNECT host:puerto.
- Payload partido en varios segmentos (lee hasta el fin de cabeceras).
Solo acepta destinos locales (127.0.0.1/localhost).
"""
import socket, select, sys, threading

LISTEN_PORTS = [int(x) for x in (sys.argv[1] if len(sys.argv)>1 else "80").split(",") if x.strip().isdigit()]
LOCAL_PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 22
CODE = sys.argv[3] if len(sys.argv) > 3 else "200"
TEXT = sys.argv[4] if len(sys.argv) > 4 else "XRAYPRO"
DEFAULT_HOST = f"127.0.0.1:{LOCAL_PORT}"
RESPONSE = (f"HTTP/1.1 {CODE} {TEXT}\r\n\r\n"
            f"HTTP/1.1 {CODE} !!!conexion exitosa!!!\r\n\r\n").encode()
WS_RESPONSE = (f"HTTP/1.1 101 Switching Protocols\r\n"
               f"Upgrade: websocket\r\nConnection: Upgrade\r\n"
               f"Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n").encode()
BUFLEN = 4096 * 4
TIMEOUT = 60


def find_header(head, header):
    aux = head.find(header + ": ")
    if aux == -1:
        return ""
    aux = head.find(":", aux)
    head = head[aux + 2:]
    aux = head.find("\r\n")
    if aux == -1:
        return ""
    return head[:aux]


def read_headers(client):
    """Lee hasta el fin de cabeceras; devuelve (cabeceras, bytes sobrantes)."""
    data = b""
    client.settimeout(10)
    while b"\r\n\r\n" not in data and len(data) < 65536:
        chunk = client.recv(BUFLEN)
        if not chunk:
            break
        data += chunk
    head, _, rest = data.partition(b"\r\n\r\n")
    return head.decode("latin-1", "ignore"), rest


def target_from(head):
    """Destino según el método: CONNECT, X-Real-Host o el defecto."""
    first = head.split("\r\n", 1)[0]
    parts = first.split()
    if len(parts) >= 2 and parts[0].upper() == "CONNECT":
        return parts[1]
    host_port = find_header(head, "X-Real-Host")
    if host_port:
        return host_port
    if len(parts) >= 2 and "://" in parts[1]:
        url = parts[1].split("://", 1)[1]
        hostport = url.split("/", 1)[0]
        if ":" in hostport:
            return hostport
    return DEFAULT_HOST


def relay(client, target):
    socs = [client, target]
    count = 0
    while True:
        count += 1
        recv, _, err = select.select(socs, [], socs, 3)
        if err:
            break
        if recv:
            for s in recv:
                try:
                    data = s.recv(BUFLEN)
                except OSError:
                    return
                if not data:
                    return
                other = target if s is client else client
                try:
                    other.sendall(data)
                except OSError:
                    return
                count = 0
        if count >= TIMEOUT:
            break


def handle(client, addr):
    target = None
    try:
        head, rest = read_headers(client)
        if find_header(head, "X-Split"):
            more = client.recv(BUFLEN)
            rest = more + rest if more else rest
        host_port = target_from(head)
        if not (host_port.startswith("127.0.0.1") or host_port.startswith("localhost")):
            client.sendall(b"HTTP/1.1 403 Forbidden!\r\n\r\n")
            return
        host, _, port = host_port.partition(":")
        target = socket.create_connection((host, int(port or LOCAL_PORT)), timeout=10)
        client.settimeout(None)
        if "upgrade: websocket" in head.lower():
            client.sendall(WS_RESPONSE)
        else:
            client.sendall(RESPONSE)
        if rest:
            target.sendall(rest)
        relay(client, target)
    except (OSError, ValueError):
        pass
    finally:
        for s in (client, target):
            if s:
                try:
                    s.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
                s.close()


def escucha(puerto):
    srv = socket.socket(socket.AF_INET)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("0.0.0.0", puerto))
    srv.listen(200)
    print(f"Proxy Python escuchando en {puerto} -> {DEFAULT_HOST}", flush=True)
    while True:
        c, addr = srv.accept()
        threading.Thread(target=handle, args=(c, addr), daemon=True).start()


def main():
    for puerto in LISTEN_PORTS:
        threading.Thread(target=escucha, args=(puerto,), daemon=True).start()
    threading.Event().wait()


if __name__ == "__main__":
    main()
PYEOF
    chmod 755 "$BASE_DIR/pyproxy.py"
}

write_udp_custom() {
    cat > "$BASE_DIR/udp_custom.py" <<'PYEOF'
#!/usr/bin/env python3
# UDP-Custom propio de XRAYPRO: túnel UDP con contraseña.
# Protocolo: el cliente envía un primer datagrama con
#   "XPUDP1 <contraseña> <host> <puerto>\n" y el servidor
# responde "OK\n"; después cada datagrama se reenvía tal
# cual al destino y las respuestas vuelven al cliente.
# Uso: udp_custom.py <puerto> <contraseña>
import socket, sys, threading, time

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 36712
PASS = sys.argv[2] if len(sys.argv) > 2 else ""

srv = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
srv.bind(("0.0.0.0", PORT))
sesiones = {}  # addr cliente -> (socket destino, ultimo uso)
lock = threading.Lock()

def limpia():
    while True:
        time.sleep(30)
        ahora = time.time()
        with lock:
            viejas = [a for a, (_, t) in sesiones.items() if ahora - t > 120]
            for a in viejas:
                sesiones[a][0].close()
                del sesiones[a]

def retorno(cliente, destino_sock):
    while True:
        try:
            datos, _ = destino_sock.recvfrom(65535)
        except OSError:
            return
        try:
            srv.sendto(datos, cliente)
        except OSError:
            return

threading.Thread(target=limpia, daemon=True).start()
while True:
    try:
        datos, cliente = srv.recvfrom(65535)
    except OSError:
        continue
    with lock:
        sesion = sesiones.get(cliente)
    if sesion is None:
        try:
            texto = datos.decode("utf-8", "ignore").strip()
            partes = texto.split()
            if len(partes) != 4 or partes[0] != "XPUDP1" or partes[1] != PASS:
                srv.sendto(b"ERR\n", cliente)
                continue
            destino = (socket.gethostbyname(partes[2]), int(partes[3]))
            ds = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            ds.connect(destino)
            with lock:
                sesiones[cliente] = (ds, time.time())
            threading.Thread(target=retorno, args=(cliente, ds), daemon=True).start()
            srv.sendto(b"OK\n", cliente)
        except Exception:
            try:
                srv.sendto(b"ERR\n", cliente)
            except OSError:
                pass
        continue
    ds, _ = sesion
    with lock:
        sesiones[cliente] = (ds, time.time())
    try:
        ds.send(datos)
    except OSError:
        pass
PYEOF
    chmod 755 "$BASE_DIR/udp_custom.py"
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
BANNER = sys.argv[4] if len(sys.argv) > 4 else "XRAYPRO"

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
FLUSH_MS = 0.02     # sellar chunk parcial tras 50 ms sin datos nuevos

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
        # El trafico SSH es ping-pong: si ya produjimos algo en este lote,
        # no esperar el deadline completo por los chunks vacios (eso
        # sumaba 10 s por ronda y el kex SSH expiraba a los 20 s).
        producidos = 0
        while self.next_produce < upto_seq:
            if self.chunk_size and len(self.buffer) >= self.chunk_size:
                self.chunks[self.next_produce] = bytes(self.buffer[: self.chunk_size])
                del self.buffer[: self.chunk_size]
                self.next_produce += 1
                producidos += 1
                continue
            if self.buffer and (self.ssh_closed or (time.time() - self.last_data) >= FLUSH_MS):
                self.chunks[self.next_produce] = bytes(self.buffer)
                self.buffer = bytearray()
                self.next_produce += 1
                producidos += 1
                continue
            limite = deadline if producidos == 0 else min(deadline, time.time() + 0.25)
            if self.ssh_closed or time.time() >= limite:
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
            self._produce_locked(claim + count, time.time() + 0.2)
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

write_hcr_server() {
    cat > "$BASE_DIR/hcr_server.py" <<'PYEOF'
#!/usr/bin/env python3
"""Servidor HCR (HTTP Core Relay) — implementación limpia.

Escrita desde cero a partir del formato de frames documentado en
ANALISIS_HCR.txt (cabecera de petición de 62 bytes, respuesta de
14 bytes, máscara XOR con keystream SHA-256 en contador). No se
copió código de ninguna implementación existente.

Cada sesión HCR se entrega a un destino TCP local (por defecto el
SSH en 127.0.0.1:22): la autenticación real es la del SSH que
viaja dentro del túnel, igual que en BHTTP.

Uso:
    python3 hcr_server.py [--listen 0.0.0.0:8080] [--target 127.0.0.1:22]
"""
import argparse
import hashlib
import socket
import struct
import sys
import threading
import time

VERSION = 0x01
MAX_PAYLOAD = 262144          # 256 KB
DOWN_FRAME = 16384            # bytes leídos del destino por frame
DOWN_BUFFER_CAP = 4 * 1024 * 1024
POLL_TIMEOUT = 10.0
IDLE_TIMEOUT = 300.0
REORDER_WINDOW = 255

CODE_CONNECT, CODE_DATA, CODE_POLL, CODE_ACK, CODE_CLOSE, CODE_PING = 1, 2, 3, 4, 5, 6
STATUS_OK, STATUS_POLL_DATA, STATUS_POLL_TIMEOUT, STATUS_CLOSED, STATUS_ERROR = 0, 1, 2, 3, 4


def mask(session_id: bytes, code: int, seq: int, direction: int, data: bytes) -> bytes:
    """XOR con keystream SHA-256 en contador (ofuscación del protocolo)."""
    if not data:
        return data
    keystream = bytearray()
    for block_index in range((len(data) + 31) // 32):
        seed = (session_id + bytes([code]) + struct.pack(">Q", seq)
                + bytes([direction]) + struct.pack(">I", block_index))
        keystream += hashlib.sha256(seed).digest()
    mixed = int.from_bytes(data, "big") ^ int.from_bytes(
        bytes(keystream[:len(data)]), "big")
    return mixed.to_bytes(len(data), "big")


def recv_exact(sock: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        part = sock.recv(n - len(buf))
        if not part:
            raise ConnectionError("conexión cerrada")
        buf += part
    return bytes(buf)


class Session:
    """Una sesión HCR unida a una conexión TCP destino (SSH)."""

    def __init__(self, session_id: bytes, target_addr):
        self.session_id = session_id
        self.target = socket.create_connection(target_addr, timeout=10)
        self.target.settimeout(None)
        self.cond = threading.Condition()
        self.down_frames = []        # frames de bajada por índice
        self.acked = -1              # último índice confirmado por Ack
        self.up_expected = 0         # próximo seq de subida esperado
        self.up_pending = {}         # seq -> payload fuera de orden
        self.closed = False
        self.last_activity = time.time()
        self._reader = threading.Thread(target=self._read_target, daemon=True)
        self._reader.start()

    def touch(self):
        self.last_activity = time.time()

    def _buffered_bytes(self):
        return sum(len(f) for f in self.down_frames[self.acked + 1:])

    def _read_target(self):
        try:
            while True:
                with self.cond:
                    while (not self.closed
                           and self._buffered_bytes() >= DOWN_BUFFER_CAP):
                        self.cond.wait(timeout=1.0)
                    if self.closed:
                        return
                data = self.target.recv(DOWN_FRAME)
                if not data:
                    break
                with self.cond:
                    self.down_frames.append(data)
                    self.cond.notify_all()
        except OSError:
            pass
        with self.cond:
            self.closed = True
            self.cond.notify_all()

    def write_upload(self, seq: int, payload: bytes) -> int:
        """Subida con reordenación; devuelve el próximo seq esperado."""
        with self.cond:
            self.touch()
            if seq == self.up_expected:
                self._deliver(payload)
                self.up_expected += 1
                while self.up_expected in self.up_pending:
                    self._deliver(self.up_pending.pop(self.up_expected))
                    self.up_expected += 1
            elif self.up_expected < seq <= self.up_expected + REORDER_WINDOW:
                self.up_pending.setdefault(seq, payload)
            # seq < esperado: duplicado, se ignora (idempotente)
            return self.up_expected

    def _deliver(self, payload: bytes):
        try:
            self.target.sendall(payload)
        except OSError:
            self.closed = True
            self.cond.notify_all()

    def poll(self, seq: int, max_chunks: int):
        """Long-poll de bajada. Devuelve (status, payload_sin_máscara)."""
        max_chunks = max(1, min(32, max_chunks))
        deadline = time.time() + POLL_TIMEOUT
        with self.cond:
            self.touch()
            while seq >= len(self.down_frames) and not self.closed:
                remaining = deadline - time.time()
                if remaining <= 0:
                    return STATUS_POLL_TIMEOUT, b""
                self.cond.wait(timeout=remaining)
            if seq >= len(self.down_frames):
                return STATUS_CLOSED, b""
            chunks = self.down_frames[seq:seq + max_chunks]
            payload = b"".join(struct.pack(">I", len(c)) + c for c in chunks)
            return STATUS_POLL_DATA, payload

    def ack(self, seq: int):
        with self.cond:
            self.touch()
            if seq > self.acked:
                self.acked = seq
            self.cond.notify_all()

    def close(self):
        with self.cond:
            self.closed = True
            self.cond.notify_all()
        try:
            self.target.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        try:
            self.target.close()
        except OSError:
            pass


class HCRServer:
    def __init__(self, listen_addr, target_addr, max_sessions=10000,
                 max_per_ip=200):
        self.listen_addr = listen_addr
        self.target_addr = target_addr
        self.max_sessions = max_sessions
        self.max_per_ip = max_per_ip
        self.sessions = {}
        self.lock = threading.Lock()
        self.per_ip = {}

    def serve_forever(self):
        addrs = self.listen_addr if isinstance(self.listen_addr, list) else [self.listen_addr]
        threading.Thread(target=self._reaper, daemon=True).start()
        srvs = []
        for a in addrs:
            srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                srv.bind(a); srv.listen(128)
            except OSError as e:
                print(f"HCR puerto {a[1]} no disponible ({e}); se omite", flush=True)
                srv.close(); continue
            srvs.append(srv)
            print(f"HCR escuchando en {a[0]}:{a[1]} -> destino "
                  f"{self.target_addr[0]}:{self.target_addr[1]}", flush=True)
        if not srvs:
            raise SystemExit("HCR: ningun puerto disponible")
        for srv in srvs[1:]:
            threading.Thread(target=self._accept_loop, args=(srv,), daemon=True).start()
        self._accept_loop(srvs[0])

    def _accept_loop(self, srv):
        while True:
            conn, addr = srv.accept()
            threading.Thread(target=self._handle_conn, args=(conn, addr),
                             daemon=True).start()

    def _reaper(self):
        while True:
            time.sleep(30)
            now = time.time()
            with self.lock:
                stale = [sid for sid, s in self.sessions.items()
                         if now - s.last_activity > IDLE_TIMEOUT]
                for sid in stale:
                    self.sessions.pop(sid).close()

    def _get_or_create_session(self, session_id: bytes, client_ip: str):
        with self.lock:
            session = self.sessions.get(session_id)
            if session is not None:
                return session
            if len(self.sessions) >= self.max_sessions:
                return None
            if self.per_ip.get(client_ip, 0) >= self.max_per_ip:
                return None
            session = Session(session_id, self.target_addr)
            self.sessions[session_id] = session
            self.per_ip[client_ip] = self.per_ip.get(client_ip, 0) + 1
            return session

    def _drop_session(self, session_id: bytes):
        with self.lock:
            session = self.sessions.pop(session_id, None)
        if session is not None:
            session.close()

    def _reply(self, conn, session_id, code, seq, status, payload=b""):
        masked = mask(session_id, code, seq, 1, payload)
        header = struct.pack(">BBQI", status, VERSION, seq, len(masked))
        conn.sendall(header + masked)

    def _handle_conn(self, conn: socket.socket, addr):
        client_ip = addr[0]
        try:
            conn.settimeout(IDLE_TIMEOUT)
            while True:
                header = recv_exact(conn, 62)
                code, version = header[0], header[1]
                session_id = header[2:18]
                # AuthKey header[18:50]: no se valida (la autenticación
                # real es el SSH interior, como en BHTTP).
                seq, payload_len = struct.unpack(">QI", header[50:62])
                if version != VERSION or code not in (1, 2, 3, 4, 5, 6) \
                        or payload_len > MAX_PAYLOAD \
                        or session_id == b"\x00" * 16:
                    return
                raw = recv_exact(conn, payload_len) if payload_len else b""
                payload = mask(session_id, code, seq, 0, raw)

                if code == CODE_CONNECT:
                    if seq != 0 or payload_len != 0:
                        self._reply(conn, session_id, code, seq, STATUS_ERROR)
                        continue
                    try:
                        session = self._get_or_create_session(session_id,
                                                               client_ip)
                    except OSError:
                        session = None
                    if session is None:
                        self._reply(conn, session_id, code, seq, STATUS_ERROR)
                        continue
                    token = session_id + b"\x00" * 16
                    self._reply(conn, session_id, code, seq, STATUS_OK, token)
                    continue

                with self.lock:
                    session = self.sessions.get(session_id)
                if session is None:
                    self._reply(conn, session_id, code, seq, STATUS_CLOSED)
                    continue

                if code == CODE_DATA:
                    expected = session.write_upload(seq, payload)
                    self._reply(conn, session_id, code, expected, STATUS_OK)
                elif code == CODE_POLL:
                    max_chunks = struct.unpack(">H", payload[:2])[0] \
                        if len(payload) >= 2 else 1
                    status, data = session.poll(seq, max_chunks)
                    self._reply(conn, session_id, code, seq, status, data)
                elif code == CODE_ACK:
                    session.ack(seq)
                    self._reply(conn, session_id, code, seq, STATUS_OK)
                elif code == CODE_PING:
                    status = STATUS_CLOSED if session.closed else STATUS_OK
                    if status == STATUS_OK:
                        session.touch()
                    self._reply(conn, session_id, code, seq, status)
                elif code == CODE_CLOSE:
                    self._reply(conn, session_id, code, seq, STATUS_CLOSED)
                    self._drop_session(session_id)
        except (ConnectionError, OSError):
            pass
        finally:
            try:
                conn.close()
            except OSError:
                pass


def parse_addr(text: str, default_port: int):
    host, sep, port = text.rpartition(":")
    if not sep:
        return text, default_port
    return host or "0.0.0.0", int(port)


def main():
    parser = argparse.ArgumentParser(description="Servidor HCR")
    parser.add_argument("--listen", default="0.0.0.0:8080",
                        help="dirección de escucha host:puerto")
    parser.add_argument("--target", default="127.0.0.1:22",
                        help="destino TCP de cada sesión (SSH local)")
    args = parser.parse_args()
    listen = [parse_addr(x.strip(), 8080) if ":" in x else ("0.0.0.0", int(x))
              for x in args.listen.split(",") if x.strip()]
    target = parse_addr(args.target, 22)
    HCRServer(listen, target).serve_forever()


if __name__ == "__main__":
    main()
PYEOF
    chmod 755 "$BASE_DIR/hcr_server.py"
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
data.setdefault("domain", "")
ssh = data.setdefault("ssh", {})
ssh.setdefault("users", [])
from datetime import datetime
for u in ssh["users"]:
    e = u.get("expiry")
    if isinstance(e, (int, float)) and e > 0:
        u["expiry"] = datetime.fromtimestamp(e).date().isoformat()
    elif e == 0:
        u["expiry"] = ""
svc = ssh.setdefault("services", {})
for nombre, defecto in [("openssh", {"port": 22, "enabled": True}),
                        ("dropbear", {"port": 2222, "enabled": False}),
                        ("stunnel", {"port": 443, "enabled": False}),
                        ("sslh", {"port": 8443, "enabled": False}),
                        ("ws", {"port": 8080, "enabled": False}),
                        ("udpgw", {"port": 7300, "enabled": False}),
                        ("slowdns", {"domain": "", "port": 5300, "enabled": False, "pubkey": ""}),
                        ("bhttp", {"port": 8082, "enabled": False}),
                        ("hcr", {"port": 8080, "enabled": False}),
                        ("wss", {"port": 8444, "enabled": False}),
                        ("squid", {"port": 3128, "enabled": False}),
                        ("openvpn", {"port": 1194, "enabled": False}),
                        ("udpcustom", {"port": 36712, "enabled": False}),
                        ("hysteria", {"port": 36713, "enabled": False}),
                        ("tuic", {"port": 443, "enabled": False}),
                        ("py_simple", {"port": 8081, "enabled": False}),
                        ("py_secured", {"port": 8082, "enabled": False}),
                        ("py_direct", {"port": 80, "enabled": False}),
                        ("py_openvpn", {"port": 8083, "enabled": False}),
                        ("py_get", {"port": 8799, "enabled": False}),
                        ("py_bypass", {"port": 8084, "enabled": False})]:
    svc.setdefault(nombre, defecto)
    for s in svc.values():
        s.setdefault("ports", [s.get("port", 0)])
json.dump(data, open(f, "w"), indent=2)
PY
}

ssh_svc_get() {  # nombre campo
    python3 -c "import json,sys;d=json.load(open('$DATA_FILE'));print(d.get('ssh',{}).get('services',{}).get('$1',{}).get('$2',''))"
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


ssh_sys_create() {  # nombre contraseña
    if id "$1" >/dev/null 2>&1; then return 1; fi
    useradd -m -s /bin/false "$1" 2>/dev/null || return 1
    echo "$1:$2" | chpasswd 2>/dev/null || return 1
    return 0
}

ssh_create_user() {
    ssh_init_data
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
    elif [[ "$opt" != "1" ]]; then
        pass="$opt"
    else
        pass="$(python3 -c "import secrets,string;print(''.join(secrets.choice(string.ascii_letters+string.digits) for _ in range(10)))")"
    fi
    read -rp "Días de vigencia (0 = sin vencimiento) [30]: " days; days="${days:-30}"
    read -rp "Conexiones simultáneas máximas [1]: " maxc; maxc="${maxc:-1}"
    if ! ssh_sys_create "$name" "$pass"; then
        err "No se pudo crear el usuario del sistema."; return
    fi
    local expiry; expiry="$(python3 -c "import sys; from datetime import date, timedelta; d=int(sys.argv[1]); print((date.today()+timedelta(days=d)).isoformat() if d>0 else '')" "$days")"
    python3 - "$DATA_FILE" "$name" "$expiry" "$maxc" <<'PY'
import json, sys
f, name, expiry, maxc = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
data = json.load(open(f))
data["ssh"]["users"].append({"name": name, "expiry": expiry, "enable": True, "maxConn": maxc})
json.dump(data, open(f, "w"), indent=2)
PY
    render_card green "USUARIO SSH CREADO" \
        "Usuario:     $name" \
        "Contraseña:  $pass" \
        "Vence:       ${expiry:-sin vencimiento}" \
        "Conexiones:  $maxc" \
        "Servidor:    $(server_address)" \
        "Puerto SSH:  $(ssh_svc_get openssh port)" \
        "Dropbear:    $(ssh_svc_get dropbear port)" \
        "UDPGW:       $(server_address):$(ssh_svc_get udpgw port)"
}

# ---------- Listas como submenús (estilo VPS-SV) ----------

ssh_users_card() {  # imprime la tarjeta de usuarios SSH (stderr para pick)
    python3 - "$DATA_FILE" <<'PY'
import json, sys, time, math
from datetime import date
data = json.load(open(sys.argv[1])); now = time.time()
users = data.get("ssh", {}).get("users", [])
CYAN = "[0;36m"; GREEN = "[0;32m"; RED = "[0;31m"; YELLOW = "[0;33m"
BOLD = "[1m"; OFF = "[0m"; WHITE = "[1;37m"; GREY = "[0;37m"

def dias_restantes(exp):
    if not exp:
        return None
    if isinstance(exp, (int, float)):
        return int(math.ceil((exp - now) / 86400))
    try:
        y, m, d = map(int, str(exp).split("-"))
        return (date(y, m, d) - date.today()).days
    except Exception:
        return 0

def fecha_txt(exp):
    if not exp:
        return "sin venc."
    if isinstance(exp, (int, float)):
        return date.fromtimestamp(exp).strftime("%d/%m/%Y")
    try:
        y, m, d = str(exp).split("-")
        return f"{d}/{m}/{y}"
    except Exception:
        return str(exp)

print()
print(f"{CYAN}╭─{BOLD} LISTA DE USUARIOS SSH {OFF}{CYAN}" + "─" * 46 + f"{OFF}")
print(f"{CYAN}│{OFF}  {WHITE}{'N°':<4}{'Usuario':<16}{'Vence':<12}{'Días':<7}{'Conex.':<8}Estado{OFF}")
print(f"{CYAN}│{OFF}  {GREY}" + "─" * 52 + f"{OFF}")
if not users:
    print(f"{CYAN}│{OFF}  {GREY}(sin usuarios SSH todavía){OFF}")
for i, u in enumerate(users, 1):
    dr = dias_restantes(u.get("expiry", 0))
    if dr is None:
        dias = "∞"; estado = f"{GREEN}activo{OFF}" if u.get("enable", True) else f"{RED}bloqueado{OFF}"
    elif dr <= 0:
        dias = "0"; estado = f"{RED}VENCIDO{OFF}"
    else:
        dias = str(dr); estado = f"{GREEN}activo{OFF}" if u.get("enable", True) else f"{RED}bloqueado{OFF}"
    print(f"{CYAN}│{OFF}  {WHITE}{i:<4}{u['name']:<16}{fecha_txt(u.get('expiry', 0)):<12}{dias:<7}{u.get('maxConn', 1):<8}{OFF}{estado}")
print(f"{CYAN}╰" + "─" * 53 + f"{OFF}")
print(f"  {WHITE}0) Volver{OFF}")
PY
}

ssh_pick_user() {
    ssh_users_card >&2
    read -rp "Número de usuario (0 para volver): " n
    local count; count="$(python3 -c "import json;print(len(json.load(open('$DATA_FILE')).get('ssh',{}).get('users',[])))")"
    if ! [[ "$n" =~ ^[0-9]+$ ]] || (( n < 1 || n > count )); then
        [[ "$n" != "0" ]] && err "Número inválido."
        return 1
    fi
    echo $((n - 1))
}

ssh_user_detail() {  # idx
    python3 - "$DATA_FILE" "$1" "$(server_address)" <<'PY'
import json, sys, time, math, subprocess
from datetime import date
data = json.load(open(sys.argv[1])); idx = int(sys.argv[2]); server = sys.argv[3]
u = data["ssh"]["users"][idx]
CYAN = "[0;36m"; GREEN = "[0;32m"; RED = "[0;31m"
BOLD = "[1m"; OFF = "[0m"; WHITE = "[1;37m"; GREY = "[0;37m"

def dias_restantes(exp):
    if not exp:
        return None
    if isinstance(exp, (int, float)):
        return int(math.ceil((exp - time.time()) / 86400))
    try:
        y, m, d = map(int, str(exp).split("-"))
        return (date(y, m, d) - date.today()).days
    except Exception:
        return 0

def fecha_txt(exp):
    if not exp:
        return "sin vencimiento"
    if isinstance(exp, (int, float)):
        return date.fromtimestamp(exp).strftime("%d/%m/%Y")
    try:
        y, m, d = str(exp).split("-")
        return f"{d}/{m}/{y}"
    except Exception:
        return str(exp)

def conexiones(nombre):
    try:
        out = subprocess.run(["pgrep", "-c", "-u", nombre], capture_output=True, text=True)
        return int(out.stdout.strip() or 0)
    except Exception:
        return 0

dr = dias_restantes(u.get("expiry", 0))
estado = "activo" if u.get("enable", True) else "bloqueado"
if dr is not None and dr <= 0:
    estado = "VENCIDO"
marca = f"{GREEN}{estado}{OFF}" if estado == "activo" else f"{RED}{estado}{OFF}"
dias = "sin vencimiento" if dr is None else f"{max(dr, 0)} días"
svc = data.get("ssh", {}).get("services", {})
def puertos(clave):
    s = svc.get(clave, {})
    return ",".join(str(p) for p in s.get("ports", [s.get("port", "-")]))
print()
print(f"{CYAN}╭─{BOLD} DETALLE DEL USUARIO {OFF}{CYAN}" + "─" * 46 + f"{OFF}")
for etiqueta, valor in [
    ("Usuario:", u["name"]),
    ("Estado:", marca),
    ("Vence:", fecha_txt(u.get("expiry", 0))),
    ("Días restantes:", dias),
    ("Conexiones máx:", str(u.get("maxConn", 1))),
    ("Conectado ahora:", "sí" if conexiones(u["name"]) > 0 else "no"),
    ("Servidor:", server),
    ("Puerto SSH:", puertos("openssh")),
    ("Puerto Dropbear:", puertos("dropbear")),
    ("UDPGW:", puertos("udpgw")),
]:
    print(f"{CYAN}│{OFF}  {WHITE}{etiqueta:<18}{OFF}{valor}")
print(f"{CYAN}╰" + "─" * 53 + f"{OFF}")
print(f"  {WHITE}0) Volver{OFF}")
PY
}

ssh_list_users() {
    while true; do
        ssh_users_card
        echo "  1) Ver detalle de un usuario"
        read -rp "Elige (0 para volver): " op
        case "$op" in
            1)
                local idx; idx="$(ssh_pick_user)" || continue
                ssh_user_detail "$idx"
                pause
                ;;
            0) break ;;
            *) err "Opción no válida." ;;
        esac
    done
}

ssh_renew_user() {
    local idx; idx="$(ssh_pick_user)" || return
    read -rp "Días a sumar [30]: " days; days="${days:-30}"
    python3 - "$DATA_FILE" "$idx" "$days" <<'PY'
import json, sys, time
from datetime import date, timedelta, datetime
f, idx, days = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
data = json.load(open(f)); u = data["ssh"]["users"][idx]
exp = u.get("expiry", 0)
if isinstance(exp, (int, float)) and exp > 0:
    base = datetime.fromtimestamp(exp).date()
elif exp:
    y, m, d = map(int, str(exp).split("-")); base = date(y, m, d)
else:
    base = date.today()
base = max(base, date.today())
u["expiry"] = (base + timedelta(days=days)).isoformat()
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
    python3 - "$DATA_FILE" <<'PY'
import json, sys, subprocess
data = json.load(open(sys.argv[1]))
CYAN = "\033[0;36m"; GREEN = "\033[0;32m"
BOLD = "\033[1m"; OFF = "\033[0m"; WHITE = "\033[1;37m"; GREY = "\033[0;37m"
def conexiones(nombre):
    try:
        out = subprocess.run(["pgrep", "-c", "-u", nombre], capture_output=True, text=True)
        return int(out.stdout.strip() or 0)
    except Exception:
        return 0
print()
print(f"{CYAN}╭─{BOLD} USUARIOS SSH CONECTADOS {OFF}{CYAN}" + "─" * 46 + f"{OFF}")
print(f"{CYAN}│{OFF}  {WHITE}{'Usuario':<18}{'Sesiones':<10}Estado{OFF}")
print(f"{CYAN}│{OFF}  {GREY}" + "─" * 52 + f"{OFF}")
users = data.get("ssh", {}).get("users", [])
if not users:
    print(f"{CYAN}│{OFF}  {GREY}(sin usuarios SSH todavía){OFF}")
for u in users:
    c = conexiones(u["name"])
    marca = f"{GREEN}● conectado{OFF}" if c > 0 else f"{GREY}○ desconectado{OFF}"
    print(f"{CYAN}│{OFF}  {WHITE}{u['name']:<18}{c:<10}{OFF}{marca}")
print(f"{CYAN}╰" + "─" * 53 + f"{OFF}")
print(f"  {WHITE}0) Volver{OFF}")
PY
}


# Bloquea vencidos y corta conexiones que pasan el límite.
expire_now() {
    gen_config
    ssh_expire_check
}

ssh_expire_check() {
    ssh_init_data
    python3 - "$DATA_FILE" <<'PY' | while read -r accion nombre; do
import json, sys, time
data = json.load(open(sys.argv[1])); now = time.time()
from datetime import date
for u in data.get("ssh", {}).get("users", []):
    exp = u.get("expiry") or ""
    vencido = False
    if exp:
        try:
            y, m, d = map(int, exp.split("-"))
            vencido = (date(y, m, d) - date.today()).days <= 0
        except Exception:
            vencido = False
    if vencido and u.get("enable", True):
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
    local port
    while true; do
        read -rp "Puerto UDPGW [$(ssh_svc_get udpgw port)]: " port; port="${port:-$(ssh_svc_get udpgw port)}"
        proto_validar_puertos udpgw "$port" && break
    done
    ssh_ports_set udpgw "$port"; ssh_svc_set udpgw enabled True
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
    local sport
    while true; do
        read -rp "Puerto SlowDNS (UDP) [$(ssh_svc_get slowdns port)]: " sport
        sport="${sport:-$(ssh_svc_get slowdns port)}"
        proto_validar_puertos slowdns "$sport" && break
    done
    ssh_ports_set slowdns "$sport"
    ssh_svc_set slowdns domain "$dominio"; ssh_svc_set slowdns enabled True
    # Un binario presente pero roto (descarga cortada, HTML de
    # error, otra arquitectura) da "Exec format error" en
    # systemd y antes bloqueaba la re-descarga para siempre.
    if [[ -x /usr/local/bin/dnstt-server ]] && \
       ! /usr/local/bin/dnstt-server -h >/dev/null 2>&1; then
        info "El dnstt que había está roto; se baja de nuevo..."
        rm -f /usr/local/bin/dnstt-server
    fi
    if [[ ! -x /usr/local/bin/dnstt-server ]]; then
        info "Descargando dnstt..."
        local arch; arch="$(uname -m)"
        local asset="dnstt-server-linux-amd64"
        [[ "$arch" == "aarch64" ]] && asset="dnstt-server-linux-arm64"
        curl -Ls -o /usr/local/bin/dnstt-server "https://github.com/net2share/dnstt/releases/download/latest/$asset" 2>/dev/null || true
        chmod +x /usr/local/bin/dnstt-server 2>/dev/null || true
        if ! /usr/local/bin/dnstt-server -h >/dev/null 2>&1; then
            info "La descarga no sirvió; compilando dnstt desde el código fuente..."
            ssh_apt golang-go git
            rm -rf /tmp/dnstt-src
            git clone -q https://www.bamsoftware.com/git/dnstt.git /tmp/dnstt-src 2>/dev/null || true
            (cd /tmp/dnstt-src/dnstt-server && go build -o /usr/local/bin/dnstt-server . 2>/dev/null) || true
        fi
    fi
    if [[ ! -x /usr/local/bin/dnstt-server ]] || \
       ! /usr/local/bin/dnstt-server -h >/dev/null 2>&1; then
        err "No se pudo obtener dnstt-server. Revisa la conexión del servidor."
        return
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
ExecStartPre=/bin/sh -c "iptables -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports $(ssh_svc_get slowdns port) 2>/dev/null || iptables -t nat -I PREROUTING -p udp --dport 53 -j REDIRECT --to-ports $(ssh_svc_get slowdns port)"
ExecStartPre=/bin/sh -c "iptables -C INPUT -p udp --dport $(ssh_svc_get slowdns port) -j ACCEPT 2>/dev/null || iptables -I INPUT -p udp --dport $(ssh_svc_get slowdns port) -j ACCEPT"
ExecStart=/usr/local/bin/dnstt-server -udp :$(ssh_svc_get slowdns port) -privkey-file $BASE_DIR/slowdns/server.key $dominio 127.0.0.1:$(ssh_svc_get openssh port)
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable xraypro-slowdns >/dev/null 2>&1
    systemctl restart xraypro-slowdns 2>/dev/null || true
    ssh_fw_open "$(ssh_svc_get slowdns port)" udp
    ssh_fw_open 53 udp
    sleep 1
    local base; base="$(echo "$dominio" | cut -d. -f2-)"
    if systemctl is-active --quiet xraypro-slowdns; then
        ok "SlowDNS activo: $dominio"
    else
        err "SlowDNS no arrancó. Registro:"
        journalctl -u xraypro-slowdns -n 8 --no-pager 2>/dev/null | tail -8
    fi
    render_card cyan "SLOWDNS · DATOS PARA LA APP Y EL DNS" \
        "Dominio túnel: $dominio" \
        "Llave pública: $pub" \
        "DNS de la app: 8.8.8.8 (o el del operador)" \
        "Registro A:   ns.$base -> $(server_address)" \
        "Registro NS:  $dominio -> ns.$base"
}

setup_bhttp() {
    local port
    while true; do
        read -rp "Puerto BHTTP [$(ssh_svc_get bhttp port)]: " port; port="${port:-$(ssh_svc_get bhttp port)}"
        proto_validar_puertos bhttp "$port" && break
    done
    ssh_ports_set bhttp "$port"; ssh_svc_set bhttp enabled True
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
    sleep 1
    local estado; estado="$(systemctl is-active xraypro-bhttp 2>/dev/null)"
    render_card cyan "BHTTP CONFIGURADO" \
        "Estado:  $(marca_estado "$estado")" \
        "Puerto:  $port" \
        "Destino: SSH 127.0.0.1:$(ssh_svc_get openssh port)" \
        "Servidor para la app: $(server_address):$port"
    if [[ "$estado" != "active" ]]; then
        warn "El servicio no arrancó. Registro:"
        journalctl -u xraypro-bhttp -n 8 --no-pager 2>/dev/null | tail -8
    fi
}

setup_hcr() {
    local port
    while true; do
        read -rp "Puertos HCR separados por coma [$(ssh_ports_get hcr)]: " port; port="${port:-$(ssh_ports_get hcr)}"
        port="${port:-8080}"
        proto_validar_puertos hcr "$port" && break
    done
    ssh_ports_set hcr "$port"; port="$(ssh_ports_get hcr)"; ssh_svc_set hcr enabled True
    write_hcr_server
    cat > /etc/systemd/system/xraypro-hcr.service <<EOF
[Unit]
Description=XRAYPRO HCR -> SSH
After=network.target

[Service]
User=root
ExecStart=/usr/bin/python3 $BASE_DIR/hcr_server.py --listen $port --target 127.0.0.1:$(ssh_svc_get openssh port)
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable xraypro-hcr >/dev/null 2>&1
    systemctl restart xraypro-hcr 2>/dev/null || true
    local _p; for _p in ${port//,/ }; do ssh_fw_open "$_p" tcp; done
    sleep 1
    local estado; estado="$(systemctl is-active xraypro-hcr 2>/dev/null)"
    render_card cyan "HCR CONFIGURADO · DATOS PARA EL GEN" \
        "Estado:  $(marca_estado "$estado")" \
        "Servidor: $(server_address)" \
        "Puerto:  $port" \
        "Destino: SSH 127.0.0.1:$(ssh_svc_get openssh port)" \
        "TLS: apagado (hcr_tls: false)" \
        "Gen: tipo HCR · TunnelType 9"
    if [[ "$estado" != "active" ]]; then
        warn "El servicio no arrancó. Registro:"
        journalctl -u xraypro-hcr -n 8 --no-pager 2>/dev/null | tail -8
    fi
}

ssh_status() {
    echo "Servicios SSH / túneles:"
    for svc in openssh dropbear stunnel sslh ws wss squid openvpn udpgw slowdns bhttp udpcustom hysteria hcr tuic; do
        local port; port="$(ssh_svc_get "$svc" port)"
        local en; en="$(ssh_svc_get "$svc" enabled)"
        local estado="apagado"
        case "$svc" in
            openssh) systemctl is-active --quiet ssh 2>/dev/null && estado="activo" ;;
            dropbear) systemctl is-active --quiet dropbear 2>/dev/null && estado="activo" ;;
            stunnel) systemctl is-active --quiet xraypro-stunnel 2>/dev/null && estado="activo" ;;
            sslh) systemctl is-active --quiet sslh 2>/dev/null && estado="activo" ;;
            ws) systemctl is-active --quiet xraypro-ws 2>/dev/null && estado="activo" ;;
            udpgw) systemctl is-active --quiet xraypro-udpgw 2>/dev/null && estado="activo" ;;
            slowdns) systemctl is-active --quiet xraypro-slowdns 2>/dev/null && estado="activo" ;;
            bhttp) systemctl is-active --quiet xraypro-bhttp 2>/dev/null && estado="activo" ;;
            hcr) systemctl is-active --quiet xraypro-hcr 2>/dev/null && estado="activo" ;;
            tuic) systemctl is-active --quiet xraypro-tuic 2>/dev/null && estado="activo" ;;
            hysteria) systemctl is-active --quiet xraypro-hysteria 2>/dev/null && estado="activo" ;;
            udpcustom) systemctl is-active --quiet xraypro-udpcustom 2>/dev/null && estado="activo" ;;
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

# ---------- puertos: apagado NO reserva ----------
# Un protocolo apagado no reserva su puerto: solo bloquea un
# servicio ACTIVO que realmente escucha ahí (ss). Si el puerto
# lo tiene guardado un protocolo apagado, se ofrece liberarlo
# o reasignarlo, pero nunca impide usarlo en otro protocolo.

proto_nombre() {
    case "$1" in
        openssh) echo "OpenSSH" ;; dropbear) echo "Dropbear" ;;
        stunnel) echo "Stunnel (SSL)" ;; sslh) echo "SSLH" ;;
        ws) echo "WebSocket" ;; wss) echo "WebSocket+SSL" ;;
        squid) echo "Squid" ;; openvpn) echo "OpenVPN" ;;
        udpgw) echo "UDPGW" ;; slowdns) echo "SlowDNS" ;;
        bhttp) echo "BHTTP" ;; udpcustom) echo "UDP-Custom" ;;
        hysteria) echo "UDP-Hysteria" ;; hcr) echo "HCR" ;; tuic) echo "TUIC" ;;
        py_simple) echo "Proxy Python SIMPLE" ;;
        py_secured) echo "Proxy Python SECURED" ;;
        py_direct) echo "Proxy Python DIRECT" ;;
        py_openvpn) echo "Proxy Python OPENVPN" ;;
        py_get) echo "Proxy Python GETTUNEL" ;;
        py_bypass) echo "Proxy Python TCP BYPASS" ;;
        *) echo "$1" ;;
    esac
}

proto_tipo_puerto() {  # clave -> tcp|udp
    case "$1" in
        slowdns|openvpn|udpcustom|hysteria|udpgw|tuic) echo "udp" ;;
        *) echo "tcp" ;;
    esac
}

proto_escuchando() {  # puerto tcp|udp -> línea de ss si escucha
    local flag="-ltnp"; [[ "$2" == "udp" ]] && flag="-lunp"
    ss $flag 2>/dev/null | awk -v suf=":$1" '$4 ~ suf"$" {print; exit}'
}

proto_duenos() {  # clave puerto [tcp|udp] -> dueños del mismo tipo (443 UDP no choca con 443 TCP)
    python3 - "$DATA_FILE" "$1" "$2" "${3:-}" <<'PY'
import json, sys
f, clave, puerto, tipo = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
UDP = {"slowdns", "openvpn", "udpcustom", "hysteria", "udpgw", "tuic"}
svc = json.load(open(f)).get("ssh", {}).get("services", {})
for nombre, s in svc.items():
    if nombre == clave:
        continue
    if tipo and ("udp" if nombre in UDP else "tcp") != tipo:
        continue
    puertos = s.get("ports", [s.get("port", 0)])
    if puerto in [int(x) for x in puertos if str(x).isdigit()]:
        print(nombre)
PY
}

proto_liberar_puerto() {  # clave puerto: lo quita de ese protocolo
    python3 - "$DATA_FILE" "$1" "$2" <<'PY'
import json, sys
f, clave, puerto = sys.argv[1], sys.argv[2], int(sys.argv[3])
d = json.load(open(f)); s = d["ssh"]["services"][clave]
s["ports"] = [int(x) for x in s.get("ports", [s.get("port", 0)])
              if str(x).isdigit() and int(x) != puerto]
s["port"] = s["ports"][0] if s["ports"] else 0
if not s["ports"]:
    s["enabled"] = False
if "entries" in s:
    s["entries"] = [e for e in s["entries"] if int(e.get("accept", 0)) != puerto]
json.dump(d, open(f, "w"), indent=2)
PY
}

proto_puerto_libre_sugerido() {  # desde -> primer puerto sin dueño ni escucha
    local p="$1" tipo="${2:-tcp}" i
    for i in $(seq 1 200); do
        p=$((p + 1)); (( p > 65535 )) && p=1025
        [[ -n "$(proto_escuchando "$p" "$tipo")" ]] && continue
        [[ -n "$(proto_duenos "" "$p" "$tipo")" ]] && continue
        echo "$p"; return
    done
    echo 0
}

proto_reasignar_puerto() {  # clave puerto_viejo puerto_nuevo
    python3 - "$DATA_FILE" "$1" "$2" "$3" <<'PY'
import json, sys
f, clave, viejo, nuevo = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
d = json.load(open(f)); s = d["ssh"]["services"][clave]
s["ports"] = [nuevo if int(x) == viejo else int(x)
              for x in s.get("ports", [s.get("port", 0)]) if str(x).isdigit()]
s["port"] = s["ports"][0] if s["ports"] else 0
if "entries" in s:
    for e in s["entries"]:
        if int(e.get("accept", 0)) == viejo:
            e["accept"] = nuevo
json.dump(d, open(f, "w"), indent=2)
PY
}

# Valida una lista de puertos para un protocolo. Devuelve 1 solo
# si hay choque REAL: otro protocolo activo con ese puerto o un
# proceso escuchando ahí que no sea este mismo servicio.
proto_validar_puertos() {  # clave "8080,8880"
    local clave="$1" lista="$2" tipo; tipo="$(proto_tipo_puerto "$clave")"
    local unit; unit="$(ssh_proto_unit "$clave")"
    local actuales; actuales=",$(ssh_ports_get "$clave"),"
    local vistos=" " p dueno dueno_unit escucha resp nuevo
    for p in $(echo "$lista" | tr ',' ' '); do
        if ! [[ "$p" =~ ^[0-9]+$ ]] || (( p < 1 || p > 65535 )); then
            err "Puerto no válido: $p" >&2; return 1
        fi
        [[ "$vistos" == *" $p "* ]] && continue
        vistos="$vistos$p "
        for dueno in $(proto_duenos "$clave" "$p" "$tipo"); do
            dueno_unit="$(ssh_proto_unit "$dueno")"
            # wss y stunnel comparten proceso: no chocan entre sí.
            [[ "$dueno_unit" == "$unit" ]] && continue
            if systemctl is-active --quiet "$dueno_unit" 2>/dev/null; then
                err "El puerto $p lo está usando $(proto_nombre "$dueno") (activo). Apágalo o elige otro puerto." >&2
                return 1
            fi
            echo "  $(proto_nombre "$dueno") está apagado: su puerto $p NO está reservado, puedes usarlo." >&2
            read -rp "  ¿Liberarlo de $(proto_nombre "$dueno")? [l=liberar, r=reasignar, Enter=dejarlo]: " resp
            case "$resp" in
                l|L)
                    proto_liberar_puerto "$dueno" "$p"
                    echo "  Puerto $p liberado de $(proto_nombre "$dueno")." >&2 ;;
                r|R)
                    nuevo="$(proto_puerto_libre_sugerido "$p" "$tipo")"
                    if [[ "$nuevo" != "0" ]]; then
                        proto_reasignar_puerto "$dueno" "$p" "$nuevo"
                        echo "  $(proto_nombre "$dueno") reasignado al puerto $nuevo." >&2
                    fi ;;
            esac
        done
        escucha="$(proto_escuchando "$p" "$tipo")"
        if [[ -n "$escucha" ]]; then
            # Reconfigurar el mismo puerto que ya escucha este servicio: ok.
            if systemctl is-active --quiet "$unit" 2>/dev/null && [[ "$actuales" == *",$p,"* ]]; then
                continue
            fi
            err "El puerto $p ya está en uso de verdad: $escucha" >&2
            return 1
        fi
    done
    return 0
}

ssh_ask_ports() {  # clave -> eco de la lista elegida (validada)
    local actual lista
    while true; do
        actual="$(ssh_ports_get "$1")"
        read -rp "Puertos (separados por coma) [$actual]: " lista
        lista="${lista:-$actual}"
        lista="$(echo "$lista" | tr -d ' ')"
        if proto_validar_puertos "$1" "$lista"; then
            echo "$lista"; return
        fi
        echo "  Elige otro puerto (un protocolo apagado no reserva el suyo)." >&2
    done
}

stunnel_unit_write() {
    cat > /etc/systemd/system/xraypro-stunnel.service <<'UNIT'
[Unit]
Description=XRAYPRO Stunnel (SSL -> SSH)
After=network.target
StartLimitIntervalSec=0

[Service]
Type=simple
ExecStart=/usr/bin/stunnel /etc/stunnel/xraypro.conf
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
    systemctl daemon-reload 2>/dev/null || true
    systemctl disable stunnel4 >/dev/null 2>&1 || true
    systemctl enable xraypro-stunnel >/dev/null 2>&1 || true
}

stunnel_entries() {  # eco "accept:connect" por línea (migra puertos viejos)
    python3 - "$DATA_FILE" "$(ssh_svc_get openssh port)" <<'PY'
import json, sys
f, sshport = sys.argv[1], sys.argv[2]
d = json.load(open(f)); s = d["ssh"]["services"]["stunnel"]
ents = s.get("entries")
if not ents:
    ents = [{"accept": int(p), "connect": int(sshport)} for p in s.get("ports", [s.get("port", 443)])]
    pyd = s.get("pydirectPort")
    if pyd:
        ents.append({"accept": int(pyd), "connect": 18080})
    s["entries"] = ents
    json.dump(d, open(f, "w"), indent=2)
for e in ents:
    print(f"{e['accept']}:{e['connect']}")
PY
}

stunnel_entries_set() {  # "443:22,8443:80"
    python3 - "$DATA_FILE" "$1" <<'PY'
import json, sys
f, lista = sys.argv[1], sys.argv[2]
ents = []
for par in lista.split(","):
    a, _, c = par.partition(":")
    if a.isdigit() and c.isdigit():
        ents.append({"accept": int(a), "connect": int(c)})
d = json.load(open(f)); s = d["ssh"]["services"]["stunnel"]
s["entries"] = ents
s["ports"] = [e["accept"] for e in ents]
s["port"] = ents[0]["accept"] if ents else 0
json.dump(d, open(f, "w"), indent=2)
PY
}

gen_stunnel_conf() {
    mkdir -p /etc/stunnel
    # Certificado válido o regenerar: uno corrupto tumba Stunnel al
    # arrancar sin decir el motivo en las últimas líneas del registro.
    if ! openssl x509 -noout -in /etc/stunnel/xraypro.pem >/dev/null 2>&1; then
        openssl req -x509 -newkey rsa:2048 -nodes -keyout /tmp/xp_key.pem \
            -out /tmp/xp_cert.pem -days 3650 -subj "/CN=xraypro" >/dev/null 2>&1
        cat /tmp/xp_cert.pem /tmp/xp_key.pem > /etc/stunnel/xraypro.pem
        rm -f /tmp/xp_key.pem /tmp/xp_cert.pem
    fi
    # Una sección por entrada SSL (accept -> connect), sin puertos
    # repetidos: Stunnel se tumba entero si dos secciones piden el mismo.
    local usados=" " i=1 par a c
    {
        echo "foreground = yes"
        echo "cert = /etc/stunnel/xraypro.pem"
        echo "client = no"
        for par in $(stunnel_entries); do
            a="${par%%:*}"; c="${par##*:}"
            [[ "$usados" == *" $a "* ]] && continue
            usados="$usados$a "
            echo "[SSL-$i]"
            echo "accept = $a"
            echo "connect = 127.0.0.1:$c"
            i=$((i+1))
        done
    } > /etc/stunnel/xraypro.conf
    stunnel_unit_write
    systemctl reset-failed xraypro-stunnel 2>/dev/null || true
    systemctl restart xraypro-stunnel 2>/dev/null || true
}

setup_openssh() {
    local lista; lista="$(ssh_ask_ports openssh)"
    ssh_ports_set openssh "$lista"
    mkdir -p /etc/ssh/sshd_config.d
    # Clientes SSH antiguos (trilead de Fenix/TURBO-VPN) solo negocian
    # ssh-rsa (SHA1) y DH clasicos: OpenSSH 8.8+ los trae apagados.
    [[ -f /etc/ssh/ssh_host_rsa_key ]] || ssh-keygen -t rsa -b 3072 -f /etc/ssh/ssh_host_rsa_key -N "" >/dev/null 2>&1 || true
    {
        for p in $(echo "$lista" | tr ',' ' '); do echo "Port $p"; done
        echo "PasswordAuthentication yes"
        echo "PermitRootLogin yes"
        echo "MaxSessions 10"
        echo "ClientAliveInterval 60"
        echo "AllowTcpForwarding yes"
        echo "HostKeyAlgorithms +ssh-rsa"
        echo "PubkeyAcceptedAlgorithms +ssh-rsa"
        echo "KexAlgorithms +diffie-hellman-group14-sha1,diffie-hellman-group-exchange-sha1,diffie-hellman-group1-sha1"
        echo "MACs +hmac-sha1,hmac-sha1-96"
        echo "Ciphers +aes128-cbc,aes192-cbc,aes256-cbc,3des-cbc"
    } > /etc/ssh/sshd_config.d/xraypro.conf
    if ! sshd -t 2>/dev/null; then
        warn "La config SSH no pasó la prueba; revisa sshd -t."
    fi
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

stunnel_ask_redirect() {  # eco del puerto interno destino
    local sshp; sshp="$(ssh_svc_get openssh port)"
    local wsp; wsp="$(ssh_svc_get ws port)"
    echo "Selecciona el puerto interno de redirección:" >&2
    echo "  1) SSH (OpenSSH, puerto $sshp)" >&2
    echo "  2) Proxy Python (puerto $wsp) — SSL+WS" >&2
    echo "  3) Otro puerto interno (Dropbear, Squid, OpenVPN...)" >&2
    local op destino=""
    read -rp "Elige [1]: " op; op="${op:-1}"
    case "$op" in
        1) destino="$sshp" ;;
        2) destino="$wsp" ;;
        3)
            while true; do
                read -rp "Puerto interno: " destino
                if [[ "$destino" =~ ^[0-9]+$ ]] && ss -ltn 2>/dev/null | grep -q ":$destino "; then
                    break
                fi
                err "Puerto no válido o sin servicio escuchando." >&2
            done
            ;;
        *) destino="$sshp" ;;
    esac
    echo "$destino"
}

stunnel_ask_sslport() {  # eco del puerto SSL (libre o ya nuestro)
    local puerto=""
    while true; do
        read -rp "Puerto SSL (el que escucha Stunnel) [443]: " puerto
        puerto="${puerto:-443}"
        if ! [[ "$puerto" =~ ^[0-9]+$ ]]; then
            err "Puerto no válido." >&2; continue
        fi
        proto_validar_puertos stunnel "$puerto" || continue
        break
    done
    echo "$puerto"
}

stunnel_apply() {  # aplica entradas, abre firewall y reporta
    ssh_svc_set stunnel enabled True
    systemctl disable --now stunnel4 2>/dev/null || true
    systemctl disable --now stunnel 2>/dev/null || true
    gen_stunnel_conf
    local par
    for par in $(stunnel_entries); do ssh_fw_open "${par%%:*}" tcp; done
    sleep 1
    if systemctl is-active --quiet xraypro-stunnel; then
        ok "Stunnel (SSL) activo:"
        for par in $(stunnel_entries); do
            echo "   ${par%%:*} -> 127.0.0.1:${par##*:}"
        done
    else
        err "Stunnel no arrancó. Registro del servicio:"
        journalctl -u xraypro-stunnel -n 30 --no-pager 2>/dev/null | grep -iE "error|fail|bind|cert|cannot|invalid" | tail -8
        journalctl -u xraypro-stunnel -n 6 --no-pager 2>/dev/null | tail -6
    fi
}

setup_stunnel() {
    ssh_apt stunnel4
    local destino sslport
    destino="$(stunnel_ask_redirect)"
    sslport="$(stunnel_ask_sslport)"
    stunnel_entries_set "$sslport:$destino"
    stunnel_apply
}

stunnel_add_port() {
    ssh_apt stunnel4
    local destino sslport actuales
    destino="$(stunnel_ask_redirect)"
    sslport="$(stunnel_ask_sslport)"
    actuales="$(stunnel_entries | paste -sd, -)"
    stunnel_entries_set "$actuales,$sslport:$destino"
    stunnel_apply
}

stunnel_pydirect() {
    # SSL+PyDirect estilo VPSSV: Proxy Python en el 80 y Stunnel 443 -> 80
    if ! systemctl is-active --quiet xraypro-ws 2>/dev/null; then
        setup_ws
    fi
    local wsp; wsp="$(ssh_svc_get ws port)"
    if [[ "$wsp" != "80" ]]; then
        warn "El Proxy Python está en el puerto $wsp; el 443 redirigirá a ese puerto."
    fi
    proto_validar_puertos stunnel "443" || return
    local actuales; actuales="$(stunnel_entries | grep -v '^443:' | paste -sd, -)"
    if [[ -n "$actuales" ]]; then
        stunnel_entries_set "$actuales,443:$wsp"
    else
        stunnel_entries_set "443:$wsp"
    fi
    stunnel_apply
}

write_pyproxy() {
    cat > "$BASE_DIR/pyproxy.py" <<'PYEOF'
#!/usr/bin/env python3
"""Proxy Python estilo VPSSV para XRAYPRO.

Uso: pyproxy.py <puerto> <puerto_local> <codigo> <texto>
Lee X-Real-Host (defecto 127.0.0.1:<puerto_local>), respeta X-Split y
responde HTTP/1.1 <codigo> <texto> + segunda respuesta, luego reenvía.
Solo acepta destinos locales (127.0.0.1/localhost).
"""
import socket, select, sys, threading

LISTEN_PORTS = [int(x) for x in (sys.argv[1] if len(sys.argv)>1 else "80").split(",") if x.strip().isdigit()]
LOCAL_PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 22
CODE = sys.argv[3] if len(sys.argv) > 3 else "200"
TEXT = sys.argv[4] if len(sys.argv) > 4 else "XRAYPRO"
DEFAULT_HOST = f"127.0.0.1:{LOCAL_PORT}"
RESPONSE = (f"HTTP/1.1 {CODE} {TEXT}\r\n\r\n"
            f"HTTP/1.1 {CODE} !!!conexion exitosa!!!\r\n\r\n").encode()
BUFLEN = 4096 * 4
TIMEOUT = 60


def find_header(head, header):
    aux = head.find(header + ": ")
    if aux == -1:
        return ""
    aux = head.find(":", aux)
    head = head[aux + 2:]
    aux = head.find("\r\n")
    if aux == -1:
        return ""
    return head[:aux]


def relay(client, target):
    socs = [client, target]
    count = 0
    while True:
        count += 1
        recv, _, err = select.select(socs, [], socs, 3)
        if err:
            break
        if recv:
            for s in recv:
                try:
                    data = s.recv(BUFLEN)
                except OSError:
                    return
                if not data:
                    return
                other = target if s is client else client
                try:
                    other.sendall(data)
                except OSError:
                    return
                count = 0
        if count >= TIMEOUT:
            break


def handle(client, addr):
    target = None
    try:
        buf = client.recv(BUFLEN).decode("latin-1", "ignore")
        host_port = find_header(buf, "X-Real-Host") or DEFAULT_HOST
        if find_header(buf, "X-Split"):
            client.recv(BUFLEN)
        if not (host_port.startswith("127.0.0.1") or host_port.startswith("localhost")):
            client.sendall(b"HTTP/1.1 403 Forbidden!\r\n\r\n")
            return
        host, _, port = host_port.partition(":")
        target = socket.create_connection((host, int(port or LOCAL_PORT)), timeout=10)
        client.sendall(RESPONSE)
        relay(client, target)
    except (OSError, ValueError):
        pass
    finally:
        for s in (client, target):
            if s:
                try:
                    s.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
                s.close()


def escucha(puerto):
    srv = socket.socket(socket.AF_INET)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("0.0.0.0", puerto))
    srv.listen(200)
    print(f"Proxy Python escuchando en {puerto} -> {DEFAULT_HOST}", flush=True)
    while True:
        c, addr = srv.accept()
        threading.Thread(target=handle, args=(c, addr), daemon=True).start()


def main():
    for puerto in LISTEN_PORTS:
        threading.Thread(target=escucha, args=(puerto,), daemon=True).start()
    threading.Event().wait()


if __name__ == "__main__":
    main()
PYEOF
    chmod +x "$BASE_DIR/pyproxy.py"
}

ws_apply() {  # lista localp codigo texto: escribe unidad y arranca
    local lista="$1" localp="$2" codigo="$3" texto="$4"
    ssh_ports_set ws "$lista"; ssh_svc_set ws enabled True
    python3 - "$DATA_FILE" "$localp" "$codigo" "$texto" <<'PYEOF2'
import json, sys
f, localp, codigo, texto = sys.argv[1:5]
d = json.load(open(f)); s = d["ssh"]["services"]["ws"]
s["localPort"] = int(localp); s["httpCode"] = codigo; s["httpText"] = texto
json.dump(d, open(f, "w"), indent=2)
PYEOF2
    write_pyproxy
    cat > /etc/systemd/system/xraypro-ws.service <<EOF
[Unit]
Description=XRAYPRO WebSocket -> SSH
After=network.target
StartLimitIntervalSec=0

[Service]
User=root
ExecStart=/usr/bin/python3 $BASE_DIR/pyproxy.py $lista $localp $codigo "$texto"
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable xraypro-ws >/dev/null 2>&1
    systemctl reset-failed xraypro-ws 2>/dev/null || true
    systemctl restart xraypro-ws 2>/dev/null || true
    local p
    for p in $(echo "$lista" | tr ',' ' '); do ssh_fw_open "$p" tcp; done
    sleep 1
    if systemctl is-active --quiet xraypro-ws; then
        ok "WebSocket activo: $lista -> 127.0.0.1:$localp (respuesta $codigo $texto)"
        return 0
    fi
    err "El WebSocket no arrancó. Registro:"
    journalctl -u xraypro-ws -n 8 --no-pager 2>/dev/null | tail -8
    return 1
}

setup_ws() {
    # Proxy Python estilo VPSSV: uno o varios puertos (ej. 8880,80),
    # todos -> mismo SSH local. El 8880 de GCP convive con el 80.
    local actual; actual="$(ssh_ports_get ws)"
    [[ -z "$actual" || "$actual" == "0" ]] && actual="8880,80"
    local lista=""
    while true; do
        echo "  Puertos separados por coma. Ej: 8880,80 (ambos -> SSH)."
        echo "  Ojo: si el 80 lo ocupa nginx/panel, se avisa y no se toca nada."
        read -rp "Puertos WebSocket [$actual]: " lista
        lista="${lista:-$actual}"; lista="$(echo "$lista" | tr -d ' ')"
        proto_validar_puertos ws "$lista" || continue
        break
    done
    local localp=""
    while true; do
        read -rp "Puerto local destino (22|443|80) [$(ssh_svc_get openssh port)]: " localp
        localp="${localp:-$(ssh_svc_get openssh port)}"
        if [[ "$localp" =~ ^[0-9]+$ ]] && ss -ltn 2>/dev/null | grep -q ":$localp "; then
            break
        fi
        err "Ese puerto local no existe o no tiene servicio escuchando."
    done
    local codigo texto
    read -rp "Respuesta HTTP (101|200|300) [101]: " codigo; codigo="${codigo:-101}"
    read -rp "Texto de estado [XRAYPRO]: " texto; texto="${texto:-XRAYPRO}"
    ws_apply "$lista" "$localp" "$codigo" "$texto"
}

ws_add_puerto80() {
    # Segundo WebSocket en el 80 SIN tocar el/los puertos actuales
    # (ej. 8880 de GCP sigue igual). Si el 80 está ocupado por
    # nginx/panel/otro, avisa quién es y no mata ni mueve nada.
    local actuales; actuales="$(ssh_ports_get ws)"
    if [[ ",$actuales," == *",80,"* ]]; then
        ok "El WebSocket ya escucha en el 80 (puertos: $actuales)."
        return
    fi
    local ocupante; ocupante="$(proto_escuchando 80 tcp)"
    if [[ -n "$ocupante" ]]; then
        err "El puerto 80 ya está ocupado, no se toca nada:"
        echo "  $ocupante"
        echo "  Suele ser nginx del panel/XPanel. Libéralo tú o usa otro puerto."
        return
    fi
    local lista="80"
    [[ -n "$actuales" && "$actuales" != "0" ]] && lista="$actuales,80"
    proto_validar_puertos ws "$lista" || return
    local localp codigo texto
    localp="$(python3 -c "import json;print(json.load(open('$DATA_FILE'))['ssh']['services']['ws'].get('localPort',22))" 2>/dev/null || echo 22)"
    codigo="$(python3 -c "import json;print(json.load(open('$DATA_FILE'))['ssh']['services']['ws'].get('httpCode','101'))" 2>/dev/null || echo 101)"
    texto="$(python3 -c "import json;print(json.load(open('$DATA_FILE'))['ssh']['services']['ws'].get('httpText','XRAYPRO'))" 2>/dev/null || echo XRAYPRO)"
    if ws_apply "$lista" "$localp" "$codigo" "$texto"; then
        ok "Segundo WebSocket en el 80 listo. Puertos: $lista -> SSH $localp"
    else
        warn "Revirtiendo a los puertos anteriores: $actuales"
        ws_apply "$actuales" "$localp" "$codigo" "$texto"
    fi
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

# ---------- Proxies Python (lógica VPS-SV) ----------

pyproxy_setup() {  # clave modo
    local clave="$1" modo="$2"
    local lista; lista="$(ssh_ask_ports "$clave")"
    ssh_ports_set "$clave" "$lista"; ssh_svc_set "$clave" enabled True
    read -rp "Texto del banner (mini-banner) [XRAYPRO]: " banner
    banner="${banner:-XRAYPRO}"
    local extra=""
    if [[ "$modo" == "get" ]]; then
        read -rp "Contraseña del proxy GETTUNEL: " extra
        [[ -z "$extra" ]] && { err "Necesita contraseña."; return; }
    fi
    if [[ "$modo" == "openvpn" ]]; then
        read -rp "Puerto TCP de OpenVPN [1194]: " extra; extra="${extra:-1194}"
    fi
    python3 - "$DATA_FILE" "$clave" "$banner" "$extra" <<'PY'
import json, sys
f, clave, banner, extra = sys.argv[1:5]
data = json.load(open(f))
s = data["ssh"]["services"][clave]
s["banner"] = banner; s["extra"] = extra
json.dump(data, open(f, "w"), indent=2)
PY
    write_pyproxy
    cat > "/etc/systemd/system/xraypro-$clave.service" <<EOF
[Unit]
Description=XRAYPRO WebSocket -> SSH $modo
After=network.target

[Service]
User=root
ExecStart=/usr/bin/python3 $BASE_DIR/pyproxy.py $modo $lista "$banner" $(ssh_svc_get openssh port) "$extra"
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable "xraypro-$clave" >/dev/null 2>&1
    systemctl restart "xraypro-$clave" 2>/dev/null || true
    for p in $(echo "$lista" | tr ',' ' '); do ssh_fw_open "$p" tcp; done
    ok "Proxy Python $modo en puertos: $lista · banner: $banner"
}

pyproxy_menu() {
    while true; do
        local estados=""
        for svc in py_simple py_secured py_direct py_openvpn py_get py_bypass; do
            estados="$estados $svc:$(systemctl is-active "xraypro-$svc" 2>/dev/null)"
        done
        python3 - "$DATA_FILE" "$estados" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
estados = dict(p.split(":") for p in sys.argv[2].split())
svc = data.get("ssh", {}).get("services", {})
CYAN = "\033[0;36m"; YELLOW = "\033[0;33m"; GREEN = "\033[0;32m"
RED = "\033[0;31m"; BOLD = "\033[1m"; OFF = "\033[0m"; WHITE = "\033[1;37m"
def top(color, title):
    print(f"{color}╭─{BOLD} {title} {OFF}{color}" + "─" * 46 + f"{OFF}")
def line(color, text):
    print(f"{color}│{OFF} {WHITE}{text}{OFF}")
def bottom(color):
    print(f"{color}╰" + "─" * 53 + f"{OFF}")
print()
top(YELLOW, "PROXIES PYTHON")
nombres = [("py_simple", "Proxy Python SIMPLE"), ("py_secured", "Proxy Python SECURED"),
           ("py_direct", "Proxy Python DIRECT"), ("py_openvpn", "Proxy Python OPENVPN"),
           ("py_get", "Proxy Python GETTUNEL"), ("py_bypass", "Proxy Python TCP BYPASS")]
for i, (clave, nombre) in enumerate(nombres, 1):
    activo = estados.get(clave) == "active"
    marca = f"{GREEN}● activo{OFF}" if activo else f"{RED}○ apagado{OFF}"
    puertos = ",".join(str(p) for p in svc.get(clave, {}).get("ports", [svc.get(clave, {}).get("port", "-")]))
    line(YELLOW, f"{i}) {nombre:<28} :{puertos:<12} {marca}")
line(YELLOW, "7) Detener todos los proxies")
bottom(YELLOW)
print(f"  {WHITE}0) Volver{OFF}")
PY
        read -rp "Elige: " op
        case "$op" in
            1) ssh_proto_menu py_simple "Proxy Python SIMPLE" ;;
            2) ssh_proto_menu py_secured "Proxy Python SECURED" ;;
            3) ssh_proto_menu py_direct "Proxy Python DIRECT" ;;
            4) ssh_proto_menu py_openvpn "Proxy Python OPENVPN" ;;
            5) ssh_proto_menu py_get "Proxy Python GETTUNEL" ;;
            6) ssh_proto_menu py_bypass "Proxy Python TCP BYPASS" ;;
            7) for s in py_simple py_secured py_direct py_openvpn py_get py_bypass; do systemctl stop "xraypro-$s" 2>/dev/null; done; ok "Todos los proxies detenidos." ;;
            0) break ;;
            *) err "Opción no válida." ;;
        esac
    done
}

ssl_pydirect_auto() {
    # SSL + Python Direct (auto-configuración, como VPS-SV)
    if ! systemctl is-active --quiet xraypro-py_direct 2>/dev/null; then
        ssh_ports_set py_direct "18080"
        write_pyproxy
        cat > /etc/systemd/system/xraypro-py_direct.service <<EOF
[Unit]
Description=XRAYPRO WebSocket -> SSH direct
After=network.target

[Service]
User=root
ExecStart=/usr/bin/python3 $BASE_DIR/pyproxy.py direct 18080 "XRAYPRO" $(ssh_svc_get openssh port) ""
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl enable xraypro-py_direct >/dev/null 2>&1
        systemctl restart xraypro-py_direct 2>/dev/null || true
    fi
    ssh_apt stunnel4
    local pssl
    while true; do
        read -rp "Puerto SSL para PyDirect [8443]: " pssl; pssl="${pssl:-8443}"
        proto_validar_puertos stunnel "$pssl" && break
    done
    python3 - "$DATA_FILE" "$pssl" <<'PY'
import json, sys
f, p = sys.argv[1], int(sys.argv[2])
data = json.load(open(f))
s = data["ssh"]["services"]["stunnel"]
s["pydirectPort"] = p
json.dump(data, open(f, "w"), indent=2)
PY
    gen_stunnel_conf
    ssh_fw_open "$pssl" tcp
    ok "SSL+PyDirect listo: puerto SSL $pssl -> Python Direct -> SSH."
}

server_address() {
    local d; d="$(py_get domain)"
    if [[ -n "$d" && "$d" != "None" ]]; then echo "$d"; else curl -s -4 --max-time 3 https://api.ipify.org || echo "127.0.0.1"; fi
}

ssh_proto_unit() {
    case "$1" in
        openssh) echo "ssh" ;; dropbear) echo "dropbear" ;;
        stunnel) echo "xraypro-stunnel" ;; sslh) echo "sslh" ;;
        ws) echo "xraypro-ws" ;; udpgw) echo "xraypro-udpgw" ;;
        slowdns) echo "xraypro-slowdns" ;; bhttp) echo "xraypro-bhttp" ;;
        wss) echo "xraypro-stunnel" ;; squid) echo "squid" ;;
        openvpn) echo "openvpn-server@xraypro" ;;
        udpcustom) echo "xraypro-udpcustom" ;; hysteria) echo "xraypro-hysteria" ;; tuic) echo "xraypro-tuic" ;;
        hcr) echo "xraypro-hcr" ;;
        py_*) echo "xraypro-$1" ;;
    esac
}

ssh_proto_setup() {
    case "$1" in
        openssh) setup_openssh ;; dropbear) setup_dropbear ;;
        stunnel) setup_stunnel ;; sslh) setup_sslh ;;
        ws) setup_ws ;; udpgw) setup_udpgw ;;
        slowdns) setup_slowdns ;; bhttp) setup_bhttp ;; wss) setup_wss ;;
        squid) setup_squid ;; openvpn) setup_openvpn ;;
        udpcustom) setup_udpcustom ;; hysteria) setup_hysteria ;; tuic) setup_tuic ;;
        hcr) setup_hcr ;;
        py_simple) pyproxy_setup py_simple simple ;;
        py_secured) pyproxy_setup py_secured secured ;;
        py_direct) pyproxy_setup py_direct direct ;;
        py_openvpn) pyproxy_setup py_openvpn openvpn ;;
        py_get) pyproxy_setup py_get get ;;
        py_bypass) pyproxy_setup py_bypass bypass ;;
    esac
}

render_ssh_menu() {
    local estados=""
    for svc in openssh dropbear stunnel sslh ws wss squid openvpn udpgw slowdns bhttp udpcustom hysteria hcr tuic; do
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
           ("ws", "WebSocket"), ("wss", "WebSocket+SSL"),
           ("squid", "Squid proxy"), ("openvpn", "OpenVPN"),
           ("udpgw", "UDPGW"), ("slowdns", "SlowDNS"), ("bhttp", "BHTTP"),
           ("udpcustom", "UDP-Custom"), ("hysteria", "UDP-Hysteria"),
           ("hcr", "HCR"), ("tuic", "TUIC (UDP)")]
for i, (clave, nombre) in enumerate(nombres, 11):
    activo = estados.get(clave) == "active"
    marca = f"{GREEN}● activo{OFF}" if activo else f"{RED}○ apagado{OFF}"
    puertos = ",".join(str(p) for p in svc.get(clave, {}).get("ports", [svc.get(clave, {}).get("port", "-")]))
    line(YELLOW, f"{i}) {nombre:<18} :{puertos:<14} {marca}")
line(YELLOW, "26) Proxies Python (SIMPLE/DIRECT/GET...)")
print(f"{YELLOW}│{OFF}  {GREY}Un protocolo apagado no reserva su puerto:{OFF}")
print(f"{YELLOW}│{OFF}  {GREY}puedes usarlo en otro protocolo.{OFF}")

bottom(YELLOW)
print("  0) Volver al menú principal")
PY
}

ssh_proto_estado() {  # clave nombre unit
    local clave="$1" nombre="$2" unit="$3"
    local estado desde
    estado="$(systemctl is-active "$unit" 2>/dev/null)"
    desde="$(systemctl show "$unit" -p ActiveEnterTimestamp --value 2>/dev/null)"
    render_card cyan "ESTADO: $nombre" \
        "Estado:  $(marca_estado "$estado")" \
        "Puertos: $(ssh_ports_get "$clave")" \
        "Servicio: $unit" \
        "Activo desde: ${desde:-—}"
    systemctl status "$unit" --no-pager 2>/dev/null | head -8
    if [[ "$clave" == "tuic" ]] || { [[ "$clave" == "hysteria" ]] && [[ "$(sb_hysteria_engine)" == "singbox" ]]; }; then
        sb_user_list "$clave"
    fi
    if [[ "$clave" == "slowdns" ]]; then
        local dom pub redir escucha
        dom="$(ssh_svc_get slowdns domain)"
        pub="$(ssh_svc_get slowdns pubkey)"
        if iptables -t nat -C PREROUTING -p udp --dport 53 -j REDIRECT --to-ports "$(ssh_svc_get slowdns port)" 2>/dev/null; then
            redir="sí (53 -> $(ssh_svc_get slowdns port))"
        else
            redir="NO (falta; reconfigura con la opción 1)"
        fi
        escucha="$(ss -ulnp 2>/dev/null | grep -E ":$(ssh_svc_get slowdns port) |:53 " | head -3)"
        render_card cyan "SLOWDNS · DIAGNÓSTICO" \
            "Dominio guardado: ${dom:-—}" \
            "Llave pública: ${pub:-—}" \
            "Redirección 53: $redir" \
            "Escucha UDP: ${escucha:-sin escucha}"
        echo "  Últimas líneas del registro:"
        journalctl -u xraypro-slowdns -n 6 --no-pager 2>/dev/null | tail -6
    fi
}

ssh_proto_menu() {  # clave nombre
    local clave="$1" nombre="$2" unit; unit="$(ssh_proto_unit "$clave")"
    while true; do
        local estado; estado="$(systemctl is-active "$unit" 2>/dev/null)"
        python3 - "$nombre" "$estado" "$(ssh_ports_get "$clave")" "$clave" <<'PYEOF'
import sys
nombre, estado, puertos, clave = sys.argv[1:5]
CYAN = "\033[0;36m"; GREEN = "\033[0;32m"; RED = "\033[0;31m"
BOLD = "\033[1m"; OFF = "\033[0m"; WHITE = "\033[1;37m"; GREY = "\033[0;37m"
marca = f"{GREEN}● activo{OFF}" if estado == "active" else f"{RED}○ apagado{OFF}"
print()
print(f"{CYAN}╭─{BOLD} {nombre} {OFF}{CYAN}" + "─" * 46 + f"{OFF}")
print(f"{CYAN}│{OFF}  {WHITE}Estado:{OFF} {marca}   {WHITE}Puertos:{OFF} {GREY}{puertos}{OFF}")
for o in ["1) Configurar / instalar", "2) Editar puertos", "3) Encender",
          "4) Apagar", "5) Ver estado (systemctl)"]:
    print(f"{CYAN}│{OFF}  {WHITE}{o}{OFF}")
if clave == "openvpn":
    print(f"{CYAN}│{OFF}  {WHITE}6) Generar cliente .ovpn{OFF}")
if clave == "ws":
    print(f"{CYAN}│{OFF}  {WHITE}6) Agregar segundo WebSocket en el 80 (sin tocar el 8880){OFF}")
if clave == "stunnel":
    print(f"{CYAN}│{OFF}  {WHITE}6) Agregar puerto SSL{OFF}")
    print(f"{CYAN}│{OFF}  {WHITE}7) SSL+PyDirect (443 -> Python/WS){OFF}")
if clave in ("tuic", "hysteria"):
    print(f"{CYAN}│{OFF}  {WHITE}6) Crear usuario{OFF}")
    print(f"{CYAN}│{OFF}  {WHITE}7) Listar usuarios y enlaces{OFF}")
    print(f"{CYAN}│{OFF}  {WHITE}8) Borrar usuario{OFF}")
if clave == "hysteria":
    print(f"{CYAN}│{OFF}  {WHITE}9) Migrar a sing-box (usuarios por contraseña){OFF}")
print(f"{CYAN}╰" + "─" * 53 + f"{OFF}")
print(f"  {WHITE}0) Volver{OFF}")
PYEOF
        read -rp "Elige: " op
        case "$op" in
            1) ssh_proto_setup "$clave" ;;
            2) ssh_proto_setup "$clave" ;;
            3)
                if proto_validar_puertos "$clave" "$(ssh_ports_get "$clave")"; then
                    if systemctl start "$unit" 2>/dev/null; then
                        ssh_svc_set "$clave" enabled True
                        ok "$nombre encendido."
                    else
                        err "No arrancó; configúralo primero (opción 1)."
                    fi
                fi
                ;;
            4)
                systemctl stop "$unit" 2>/dev/null
                ssh_svc_set "$clave" enabled False
                ok "$nombre apagado. Su puerto queda libre para otro protocolo."
                ;;
            5) ssh_proto_estado "$clave" "$nombre" "$unit" ;;
            6) [[ "$clave" == "ws" ]] && ws_add_puerto80; [[ "$clave" == "openvpn" ]] && openvpn_cliente; [[ "$clave" == "stunnel" ]] && stunnel_add_port
               [[ "$clave" == "tuic" || "$clave" == "hysteria" ]] && sb_user_create "$clave" ;;
            7) [[ "$clave" == "stunnel" ]] && stunnel_pydirect
               [[ "$clave" == "tuic" || "$clave" == "hysteria" ]] && sb_user_list "$clave" ;;
            8) [[ "$clave" == "tuic" || "$clave" == "hysteria" ]] && sb_user_delete "$clave" ;;
            9) [[ "$clave" == "hysteria" ]] && hysteria_migrar_singbox ;;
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
            16) ssh_proto_menu wss "WebSocket+SSL (WSS)" ;;
            17) ssh_proto_menu squid "Squid proxy" ;;
            18) ssh_proto_menu openvpn "OpenVPN" ;;
            19) ssh_proto_menu udpgw "UDPGW" ;;
            20) ssh_proto_menu slowdns "SlowDNS" ;;
            21) ssh_proto_menu bhttp "BHTTP" ;;
            22) ssh_proto_menu udpcustom "UDP-Custom" ;;
            23) ssh_proto_menu hysteria "UDP-Hysteria" ;;
            24) ssh_proto_menu hcr "HCR" ;;
            25) ssh_proto_menu tuic "TUIC (UDP)" ;;
            26) pyproxy_menu ;;
            0) break ;;
            *) err "Opción no válida." ;;
        esac
    done
}

# ---------- menú ----------
# Diseño B: tarjetas por sección con recuadros de colores.
# ---------- XRAYPRO v3 estilo VPS-SV (actualizado) ----------

sys_stats() {
    local ram_total ram_uso cpus up
    ram_total="$(free -m | awk 'NR==2{print $2}')"
    ram_uso="$(free -m | awk 'NR==2{printf "%.0f", $3*100/$2}')"
    cpus="$(nproc 2>/dev/null || echo '?')"
    up="$(uptime -p 2>/dev/null | sed 's/up //')"
    echo "$ram_total $ram_uso $cpus $up"
}

# ---------- Tarjetas de resultados (diseño en todo el script) ----------

render_card() {  # color titulo linea1 linea2...  (sin opción 0)
    local color="$1" titulo="$2"; shift 2
    python3 - "$color" "$titulo" "$@" <<'PYEOF'
import sys
color, titulo, lineas = sys.argv[1], sys.argv[2], sys.argv[3:]
COLORES = {"cyan": "\033[0;36m", "yellow": "\033[0;33m", "green": "\033[0;32m",
           "magenta": "\033[0;35m", "red": "\033[0;31m"}
C = COLORES.get(color, "\033[0;36m")
BOLD = "\033[1m"; OFF = "\033[0m"; WHITE = "\033[1;37m"
print()
print(f"{C}╭─{BOLD} {titulo} {OFF}{C}" + "─" * 46 + f"{OFF}")
for l in lineas:
    print(f"{C}│{OFF}  {WHITE}{l}{OFF}")
print(f"{C}╰" + "─" * 53 + f"{OFF}")
PYEOF
}

marca_estado() {  # active|otro -> texto con color
    if [[ "$1" == "active" ]]; then
        printf '\033[0;32m● activo\033[0m'
    else
        printf '\033[0;31m○ apagado\033[0m'
    fi
}

render_submenu() {  # color titulo opcion1 opcion2...
    local color="$1" titulo="$2"; shift 2
    python3 - "$color" "$titulo" "$@" <<'PYEOF'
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
PYEOF
}

render_main() {
    local ip total_xray total_ssh conectados vencidos stats
    ip="$(curl -s -4 --max-time 3 https://api.ipify.org || echo '?')"
    total_xray="$(python3 -c "import json;print(sum(len(i['clients']) for i in json.load(open('$DATA_FILE'))['inbounds']))" 2>/dev/null)"
    total_ssh="$(python3 -c "import json;print(len(json.load(open('$DATA_FILE'))['ssh']['users']))" 2>/dev/null)"
    conectados="$(python3 -c "
import json, subprocess
n=0
for u in json.load(open('$DATA_FILE'))['ssh']['users']:
    r=subprocess.run(['pgrep','-c','-u',u['name']],capture_output=True,text=True)
    if int(r.stdout.strip() or 0)>0: n+=1
print(n)" 2>/dev/null)"
    vencidos="$(python3 -c "
import json
from datetime import date
n=0
for u in json.load(open('$DATA_FILE'))['ssh']['users']:
    e=u.get('expiry')
    if e:
        y,m,d=map(int,e.split('-'))
        if (date(y,m,d)-date.today()).days<=0: n+=1
print(n)" 2>/dev/null)"
    stats="$(sys_stats)"
    local xray_st check_st timer_st
    xray_st="$(systemctl is-active xray 2>/dev/null)"
    check_st="$(systemctl is-active xraypro-check 2>/dev/null)"
    timer_st="$(systemctl is-active xraypro-expire.timer 2>/dev/null)"
    python3 - "$ip" "$total_xray" "$total_ssh" "$conectados" "$vencidos" "$stats" "$xray_st" "$check_st" "$timer_st" "$(py_get checkPort)" "$XRAYPRO_VERSION" <<'PY'
import sys
ip, tx, ts, con, ven, stats, xst, cst, tst, port, VERSION = sys.argv[1:12]
ram_total, ram_uso, cpus = stats.split()[:3]
up = " ".join(stats.split()[3:])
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

def st(s):
    return f"{GREEN}[ON]{OFF}" if s == "active" else f"{RED}[OFF]{OFF}"

print()
center("X R A Y P R O", CYAN)
center(f"Panel Xray + SSH · Versión {VERSION}", GREY)
center(f"IP {ip} · Chequeo :{port}", CYAN)
print("─" * 54)
print(f"  {WHITE}RAM:{OFF} {ram_total} MB ({ram_uso}% en uso)   {WHITE}CPU:{OFF} {cpus} núcleos")
print(f"  {WHITE}Encendido:{OFF} {up}")
print(f"  {WHITE}SSH registrados:{OFF} {ts}   {WHITE}Xray:{OFF} {tx}   {WHITE}Conectados:{OFF} {con}   {WHITE}Vencidos:{OFF} {ven}")
print(f"  {WHITE}Xray{OFF} {st(xst)}  {WHITE}Chequeo{OFF} {st(cst)}  {WHITE}Limitador{OFF} {st(tst)}")
print()
top(CYAN, "MENÚ PRINCIPAL")
line(CYAN, "1) 👥 Administrar cuentas SSH")
line(CYAN, "2) 🔑 Administrar cuentas Xray (UUID)")
line(CYAN, "3) 🔌 Protocolos de conexión")
line(CYAN, "4) 🧰 Herramientas")
line(CYAN, "5) 📊 Monitor de protocolos")
line(CYAN, "6) 🤖 Bot de Telegram")
line(CYAN, "7) 🔄 Actualizar XRAYPRO")
line(CYAN, "8) 🗑  Desinstalar XRAYPRO")
line(CYAN, "9) ℹ  Ver versión")
line(CYAN, "10) 🌐 Panel web (TURBO PANEL)")
bottom(CYAN)
print(f"  {WHITE}0) Salir{OFF}")
PY
}

submenu_xray() {
    while true; do
        if panel_mode_on; then
            warn "Modo panel activo: los inbounds y usuarios Xray se gestionan en el panel TX-UI (menú principal → 10)."
        fi
        render_submenu yellow "CUENTAS XRAY" \
            "1) Usuarios UUID" \
            "2) Inbounds" \
            "3) Servicio Xray"
        read -rp "Elige: " op
        case "$op" in
            1) submenu_usuarios ;; 2) submenu_inbounds ;; 3) submenu_servicio ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
    done
}

submenu_ssh_cuentas() {
    while true; do
        render_submenu green "CUENTAS SSH" \
            "1) Crear usuario SSH" \
            "2) Listar usuarios SSH" \
            "3) Renovar usuario SSH" \
            "4) Cambiar contraseña" \
            "5) Bloquear / desbloquear" \
            "6) Borrar usuario SSH" \
            "7) Ver conectados" \
            "8) Crear demo (temporal)" \
            "9) CheckUser SSH"
        read -rp "Elige: " op
        case "$op" in
            1) ssh_create_user ;; 2) ssh_list_users ;; 3) ssh_renew_user ;;
            4) ssh_change_pass ;; 5) ssh_toggle_user ;; 6) ssh_delete_user ;;
            7) ssh_connected ;; 8) ssh_create_demo ;; 9) checkuser_menu ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

ssh_create_demo() {
    ssh_init_data
    local nombre="demo$RANDOM" pass
    pass="$(tr -dc 'a-z0-9' < /dev/urandom | head -c 8)"
    read -rp "Horas de la demo [3]: " horas; horas="${horas:-3}"
    local fecha; fecha="$(date -d "+$horas hours" +%F)"
    useradd -M -s /bin/false "$nombre" 2>/dev/null || { err "No se pudo crear."; return; }
    echo "$nombre:$pass" | chpasswd
    python3 - "$DATA_FILE" "$nombre" "$fecha" <<'PY'
import json, sys
f, nombre, fecha = sys.argv[1:4]
data = json.load(open(f))
data["ssh"]["users"].append({"name": nombre, "expiry": fecha, "enable": True, "maxConn": 1})
json.dump(data, open(f, "w"), indent=2)
PY
    ok "Demo creada: usuario $nombre · contraseña $pass · vence hoy $fecha (bloqueo por fecha, no por hora exacta)."
}

# ---------- protocolos nuevos ----------

setup_squid() {
    ssh_apt squid
    local lista; lista="$(ssh_ask_ports squid)"
    ssh_ports_set squid "$lista"; ssh_svc_set squid enabled True
    {
        echo "auth_param basic program /usr/lib/squid/basic_pam_auth"
        echo "auth_param basic realm XRAYPRO"
        echo "acl autenticados proxy_auth REQUIRED"
        for p in $(echo "$lista" | tr ',' ' '); do echo "http_port $p"; done
        echo "acl puertos_seguros port 443"
        echo "acl metodo_connect method CONNECT"
        echo "http_access allow autenticados"
        echo "http_access deny all"
        echo "visible_hostname xraypro"
        echo "forwarded_for off"
    } > /etc/squid/squid.conf
    for p in $(echo "$lista" | tr ',' ' '); do ssh_fw_open "$p" tcp; done
    systemctl enable squid >/dev/null 2>&1
    systemctl restart squid 2>/dev/null || true
    ok "Squid (proxy HTTP) en puertos: $lista · entra con tu usuario y contraseña SSH."
}

setup_openvpn() {
    ssh_apt openvpn
    ssh_apt easy-rsa
    local lista; lista="$(ssh_ask_ports openvpn)"
    ssh_ports_set openvpn "$lista"; ssh_svc_set openvpn enabled True
    local primero; primero="$(echo "$lista" | cut -d, -f1)"
    local dir=/etc/openvpn/xraypro
    mkdir -p "$dir"
    if [[ ! -f "$dir/ca.crt" ]]; then
        export EASYRSA_BATCH=1
        cd "$dir" || return
        /usr/share/easy-rsa/easyrsa init-pki >/dev/null 2>&1
        /usr/share/easy-rsa/easyrsa build-ca nopass >/dev/null 2>&1
        /usr/share/easy-rsa/easyrsa build-server-full server nopass >/dev/null 2>&1
        /usr/share/easy-rsa/easyrsa gen-dh >/dev/null 2>&1
        cp pki/ca.crt pki/issued/server.crt pki/private/server.key pki/dh.pem "$dir/" 2>/dev/null
        openvpn --genkey secret "$dir/ta.key" 2>/dev/null
    fi
    local pam_plugin
    pam_plugin="$(find /usr -name "openvpn-auth-pam.so" 2>/dev/null | head -1)"
    cat > /etc/openvpn/server/xraypro.conf <<EOF
port $primero
proto udp
dev tun
ca $dir/ca.crt
cert $dir/server.crt
key $dir/server.key
dh $dir/dh.pem
tls-auth $dir/ta.key 0
server 10.8.0.0 255.255.255.0
push "redirect-gateway def1 bypass-dhcp"
push "dhcp-option DNS 1.1.1.1"
keepalive 10 120
persist-key
persist-tun
EOF
    [[ -n "$pam_plugin" ]] && echo "plugin $pam_plugin login" >> /etc/openvpn/server/xraypro.conf
    sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1
    local eth; eth="$(ip route get 8.8.8.8 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')"
    iptables -t nat -C POSTROUTING -s 10.8.0.0/24 -o "$eth" -j MASQUERADE 2>/dev/null || \
        iptables -t nat -A POSTROUTING -s 10.8.0.0/24 -o "$eth" -j MASQUERADE 2>/dev/null || true
    ssh_fw_open "$primero" udp
    systemctl enable openvpn-server@xraypro >/dev/null 2>&1
    systemctl restart openvpn-server@xraypro 2>/dev/null || true
    ok "OpenVPN en UDP $primero · entra con tu usuario y contraseña SSH."
    echo "Genera el archivo .ovpn de un cliente en Protocolos -> OpenVPN -> Generar cliente."
}

openvpn_cliente() {
    local dir=/etc/openvpn/xraypro
    [[ -f "$dir/ca.crt" ]] || { err "Primero configura OpenVPN."; return; }
    local salida="/root/cliente-xraypro.ovpn"
    {
        echo "client"
        echo "dev tun"
        echo "proto udp"
        echo "remote $(server_address) $(ssh_svc_get openvpn port)"
        echo "resolv-retry infinite"
        echo "nobind"
        echo "persist-key"
        echo "persist-tun"
        echo "remote-cert-tls server"
        echo "auth-user-pass"
        echo "verb 3"
        echo "<ca>"; cat "$dir/ca.crt"; echo "</ca>"
        echo "<tls-auth>"; cat "$dir/ta.key"; echo "</tls-auth>"
        echo "key-direction 1"
    } > "$salida"
    ok "Cliente guardado en $salida (pídelo con: cat $salida)"
    echo "El cliente entra con su usuario y contraseña SSH."
}

setup_udpcustom() {
    local lista; lista="$(ssh_ask_ports udpcustom)"
    ssh_ports_set udpcustom "$lista"; ssh_svc_set udpcustom enabled True
    read -rp "Contraseña UDP-Custom: " pass
    [[ -z "$pass" ]] && { err "Necesita contraseña."; return; }
    python3 - "$DATA_FILE" "$pass" <<'PY'
import json, sys
f, pw = sys.argv[1], sys.argv[2]
data = json.load(open(f)); data["ssh"]["services"]["udpcustom"]["password"] = pw
json.dump(data, open(f, "w"), indent=2)
PY
    write_udp_custom
    local primero; primero="$(echo "$lista" | cut -d, -f1)"
    cat > /etc/systemd/system/xraypro-udpcustom.service <<EOF
[Unit]
Description=XRAYPRO UDP-Custom
After=network.target

[Service]
User=root
ExecStart=/usr/bin/python3 $BASE_DIR/udp_custom.py $primero $pass
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable xraypro-udpcustom >/dev/null 2>&1
    systemctl restart xraypro-udpcustom 2>/dev/null || true
    ssh_fw_open "$primero" udp
    ok "UDP-Custom en UDP $primero (implementación propia de XRAYPRO, con contraseña)."
}

# ---------- TUIC / Hysteria2 con sing-box ----------
# Motor: sing-box oficial de SagerNet (binario compartido con TURBO PANEL).
# TUIC: servicio xraypro-tuic, config $SINGBOX_DIR/tuic.json, usuarios
# UUID+contraseña. Hysteria2 nuevo: xraypro-hysteria con sing-box y
# contraseña por usuario; una instalación apernet anterior (/etc/hysteria)
# se respeta tal cual hasta que Antonio elija migrarla (opción 9 del
# submenú, conserva puerto y contraseña como primer usuario).
# Los usuarios viven en users.json: ssh.services.<clave>.users[].
SINGBOX_BIN="/usr/local/bin/sing-box"
SINGBOX_DIR="$BASE_DIR/singbox"

singbox_install() {
    [[ -x "$SINGBOX_BIN" ]] && return 0
    local arch tag ver tmp
    case "$(uname -m)" in
        x86_64|amd64) arch="amd64" ;;
        aarch64|arm64) arch="arm64" ;;
        *) err "Arquitectura no soportada por sing-box: $(uname -m)"; return 1 ;;
    esac
    tag="$(curl -sI --max-time 20 https://github.com/SagerNet/sing-box/releases/latest 2>/dev/null | tr -d '\r' | awk -F/ 'tolower($0) ~ /^location:/ {print $NF}')"
    [[ -n "$tag" ]] || tag="v1.14.10"
    ver="${tag#v}"; tmp="$(mktemp -d)"
    echo "Descargando sing-box $tag oficial (SagerNet, linux-$arch)..."
    if curl -L --fail --max-time 180 -o "$tmp/sb.tar.gz" \
            "https://github.com/SagerNet/sing-box/releases/download/$tag/sing-box-$ver-linux-$arch.tar.gz" \
        && tar --no-same-owner -xzf "$tmp/sb.tar.gz" -C "$tmp" \
        && install -m 755 "$tmp/sing-box-$ver-linux-$arch/sing-box" "$SINGBOX_BIN"; then
        rm -rf "$tmp"; ok "sing-box instalado: $("$SINGBOX_BIN" version 2>/dev/null | head -1)"; return 0
    fi
    rm -rf "$tmp"; err "No pude descargar sing-box. Revisa internet y reintenta."; return 1
}

singbox_cert() {  # clave -> certificado autofirmado en $SINGBOX_DIR/certs/
    local clave="$1" host san
    mkdir -p "$SINGBOX_DIR/certs"
    [[ -f "$SINGBOX_DIR/certs/$clave.crt" && -f "$SINGBOX_DIR/certs/$clave.key" ]] && return 0
    host="$(server_address)"
    if [[ "$host" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then san="IP:$host"; else san="DNS:$host"; fi
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$host" \
        -keyout "$SINGBOX_DIR/certs/$clave.key" -out "$SINGBOX_DIR/certs/$clave.crt" \
        -addext "subjectAltName=$san" >/dev/null 2>&1 \
        || openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$host" \
            -keyout "$SINGBOX_DIR/certs/$clave.key" -out "$SINGBOX_DIR/certs/$clave.crt" >/dev/null 2>&1
    chmod 600 "$SINGBOX_DIR/certs/$clave.key" 2>/dev/null
}

sb_hysteria_engine() {  # singbox|apernet (instalación anterior se respeta)
    local e; e="$(ssh_svc_get hysteria engine)"
    if [[ "$e" == "singbox" || "$e" == "apernet" ]]; then echo "$e"; return; fi
    if [[ -f /etc/hysteria/config.yaml && -x /usr/local/bin/hysteria ]]; then echo "apernet"; else echo "singbox"; fi
}

sb_users_count() {  # clave
    python3 -c "import json;d=json.load(open('$DATA_FILE'));print(len(d.get('ssh',{}).get('services',{}).get('$1',{}).get('users',[])))"
}

sb_user_add() {  # clave nombre uuid contraseña (uuid vacío en hysteria)
    SB_PASS="$4" python3 - "$DATA_FILE" "$1" "$2" "$3" <<'PY'
import json, os, sys
f, clave, nombre, uuid = sys.argv[1:5]
d = json.load(open(f)); s = d["ssh"]["services"][clave]
users = s.setdefault("users", [])
if any(u["name"] == nombre for u in users):
    sys.exit(2)
u = {"name": nombre, "password": os.environ["SB_PASS"]}
if clave == "tuic":
    u["uuid"] = uuid
users.append(u)
json.dump(d, open(f, "w"), indent=2)
PY
}

sb_gen_pass() { python3 -c "import secrets,string;print(''.join(secrets.choice(string.ascii_letters+string.digits) for _ in range(12)))"; }

sb_links() {  # clave -> "nombre  enlace" por usuario
    python3 - "$DATA_FILE" "$1" "$(server_address)" <<'PY'
import json, sys
from urllib.parse import quote
f, clave, host = sys.argv[1:4]
s = json.load(open(f)).get("ssh", {}).get("services", {}).get(clave, {})
port = (s.get("ports") or [s.get("port", 443)])[0]
for u in s.get("users", []):
    if clave == "tuic":
        link = (f"tuic://{u['uuid']}:{quote(u['password'], safe='')}@{host}:{port}"
                f"?sni={quote(host, safe='')}&congestion_control=bbr&udp_relay_mode=native"
                f"&alpn=h3&allow_insecure=1#{quote(u['name'], safe='')}")
    else:
        link = (f"hysteria2://{quote(u['password'], safe='')}@{host}:{port}/"
                f"?insecure=1&sni={quote(host, safe='')}#XRAYPRO-{quote(u['name'], safe='')}")
    print(f"{u['name']}  {link}")
PY
}

sb_write_config() {  # clave -> $SINGBOX_DIR/<clave>.json (un inbound por puerto)
    mkdir -p "$SINGBOX_DIR"
    python3 - "$DATA_FILE" "$1" "$SINGBOX_DIR" <<'PY'
import json, os, sys
f, clave, sbdir = sys.argv[1:4]
s = json.load(open(f))["ssh"]["services"][clave]
ports = [int(p) for p in s.get("ports", [s.get("port", 443)]) if str(p).isdigit()]
users = []
for u in s.get("users", []):
    if clave == "tuic":
        users.append({"name": u["name"], "uuid": u["uuid"], "password": u["password"]})
    else:
        users.append({"name": u["name"], "password": u["password"]})
inbounds = []
for port in ports:
    ib = {"type": clave if clave == "tuic" else "hysteria2",
          "tag": f"xraypro-{clave}-{port}", "listen": "::", "listen_port": port,
          "users": users,
          "tls": {"enabled": True, "alpn": ["h3"],
                  "certificate_path": f"{sbdir}/certs/{clave}.crt",
                  "key_path": f"{sbdir}/certs/{clave}.key"}}
    if clave == "tuic":
        ib["congestion_control"] = "bbr"; ib["zero_rtt_handshake"] = False
    else:
        ib["masquerade"] = "https://www.bing.com"
    inbounds.append(ib)
conf = {"log": {"level": "warning"}, "inbounds": inbounds,
        "outbounds": [{"type": "direct", "tag": "direct"}]}
path = f"{sbdir}/{clave}.json"
with open(path, "w") as fh:
    json.dump(conf, fh, indent=2)
os.chmod(path, 0o600)
PY
}

sb_apply() {  # clave: instala sing-box, genera config, valida y (re)arranca
    local clave="$1" unit="xraypro-$1" nombre estado p
    nombre="$(proto_nombre "$clave")"
    singbox_install || return 1
    singbox_cert "$clave"
    sb_write_config "$clave"
    if ! "$SINGBOX_BIN" check -c "$SINGBOX_DIR/$clave.json" >/dev/null 2>&1; then
        err "La config de $nombre no validó; no toqué el servicio. Detalle:"
        "$SINGBOX_BIN" check -c "$SINGBOX_DIR/$clave.json" 2>&1 | tail -5
        return 1
    fi
    cat > "/etc/systemd/system/$unit.service" <<EOF
[Unit]
Description=XRAYPRO $nombre (sing-box)
After=network.target

[Service]
User=root
ExecStart=$SINGBOX_BIN run -c $SINGBOX_DIR/$clave.json
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable "$unit" >/dev/null 2>&1
    systemctl restart "$unit" 2>/dev/null || true
    for p in $(ssh_ports_get "$clave" | tr ',' ' '); do ssh_fw_open "$p" udp; done
    sleep 1
    estado="$(systemctl is-active "$unit" 2>/dev/null)"
    render_card cyan "$nombre CONFIGURADO (sing-box)" \
        "Estado:  $(marca_estado "$estado")" \
        "Servidor: $(server_address)" \
        "Puerto UDP: $(ssh_ports_get "$clave") (443 UDP no choca con 443 TCP)" \
        "Usuarios: $(sb_users_count "$clave") · enlaces abajo" \
        "Abre el UDP en el firewall del proveedor (ej. OVH) si no conecta."
    sb_links "$clave"
    if [[ "$estado" != "active" ]]; then
        warn "El servicio no arrancó. Registro:"
        journalctl -u "$unit" -n 8 --no-pager 2>/dev/null | tail -8
        return 1
    fi
}

sb_ensure_user() {  # clave: si no hay usuarios, crea el primero
    local clave="$1" nombre pass uuid=""
    [[ "$(sb_users_count "$clave")" -gt 0 ]] && return 0
    echo "Primer usuario de $(proto_nombre "$clave"):"
    read -rp "Nombre [usuario1]: " nombre; nombre="${nombre:-usuario1}"
    read -rp "Contraseña [Enter = generar]: " pass; pass="${pass:-$(sb_gen_pass)}"
    if [[ "$clave" == "tuic" ]]; then
        read -rp "UUID [Enter = generar]: " uuid
        [[ -n "$uuid" ]] || uuid="$(python3 -c 'import uuid;print(uuid.uuid4())')"
    fi
    sb_user_add "$clave" "$nombre" "$uuid" "$pass" || { err "No pude crear el usuario."; return 1; }
    ok "Usuario $nombre creado."
}

sb_user_create() {  # clave
    local clave="$1" nombre pass uuid=""
    if [[ "$clave" == "hysteria" && "$(sb_hysteria_engine)" == "apernet" ]]; then
        warn "Hysteria2 está con el motor anterior (apernet, una sola contraseña)."
        warn "Para usuarios por contraseña: opción 9) Migrar a sing-box."
        return
    fi
    read -rp "Nombre del usuario: " nombre
    [[ "$nombre" =~ ^[a-zA-Z0-9_-]{1,32}$ ]] || { err "Nombre no válido (letras, números, - y _)."; return; }
    read -rp "Contraseña [Enter = generar]: " pass; pass="${pass:-$(sb_gen_pass)}"
    if [[ "$clave" == "tuic" ]]; then
        read -rp "UUID [Enter = generar]: " uuid
        [[ -n "$uuid" ]] || uuid="$(python3 -c 'import uuid;print(uuid.uuid4())')"
    fi
    if ! sb_user_add "$clave" "$nombre" "$uuid" "$pass"; then
        err "Ese usuario ya existe."; return
    fi
    ok "Usuario $nombre creado en $(proto_nombre "$clave")."
    if [[ -f "$SINGBOX_DIR/$clave.json" ]]; then
        sb_apply "$clave"
    else
        info "Configura el protocolo (opción 1) para activarlo. Enlace:"
        sb_links "$clave" | grep "^$nombre "
    fi
}

sb_user_list() {  # clave
    local clave="$1"
    if [[ "$clave" == "hysteria" && "$(sb_hysteria_engine)" == "apernet" ]]; then
        warn "Motor anterior (apernet): una sola contraseña para todos."
        warn "Para usuarios por contraseña: opción 9) Migrar a sing-box."
        return
    fi
    echo "Usuarios de $(proto_nombre "$clave") (puerto UDP $(ssh_ports_get "$clave")):"
    if [[ "$(sb_users_count "$clave")" -eq 0 ]]; then
        echo "  (ninguno todavía; crea uno con la opción 6)"
    else
        sb_links "$clave" | sed 's/^/  /'
    fi
}

sb_user_delete() {  # clave
    local clave="$1" nombre
    sb_user_list "$clave"
    [[ "$(sb_users_count "$clave")" -eq 0 ]] && return
    read -rp "Nombre del usuario a borrar: " nombre
    if python3 - "$DATA_FILE" "$clave" "$nombre" <<'PY'
import json, sys
f, clave, nombre = sys.argv[1:4]
d = json.load(open(f)); s = d["ssh"]["services"][clave]
antes = len(s.get("users", []))
s["users"] = [u for u in s.get("users", []) if u["name"] != nombre]
json.dump(d, open(f, "w"), indent=2)
sys.exit(0 if len(s["users"]) < antes else 1)
PY
    then
        ok "Usuario $nombre borrado."
        [[ -f "$SINGBOX_DIR/$clave.json" ]] && sb_apply "$clave"
    else
        err "No encontré ese usuario."
    fi
}

setup_tuic() {
    local lista; lista="$(ssh_ask_ports tuic)"
    ssh_ports_set tuic "$lista"; ssh_svc_set tuic enabled True
    sb_ensure_user tuic || return
    sb_apply tuic
}

setup_hysteria_singbox() {
    local lista; lista="$(ssh_ask_ports hysteria)"
    ssh_ports_set hysteria "$lista"; ssh_svc_set hysteria enabled True
    ssh_svc_set hysteria engine singbox
    sb_ensure_user hysteria || return
    sb_apply hysteria
}

hysteria_migrar_singbox() {
    if [[ "$(sb_hysteria_engine)" != "apernet" ]]; then
        info "Hysteria2 ya está con sing-box (usuarios por contraseña)."
        return
    fi
    local r pass nombre
    warn "Migra Hysteria2 al motor sing-box: mismo puerto UDP, usuarios con"
    warn "contraseña propia. Tu contraseña actual queda como primer usuario,"
    warn "así el enlace que ya tienes sigue funcionando. /etc/hysteria se"
    warn "conserva intacto como respaldo."
    read -rp "¿Migrar ahora? [s/N]: " r
    [[ "$r" =~ ^[sS]$ ]] || { info "Cancelado; no cambié nada."; return; }
    pass="$(grep -m1 '^password:' /etc/hysteria/config.yaml 2>/dev/null | cut -d' ' -f2- | tr -d '"')"
    [[ -n "$pass" ]] || pass="$(sb_gen_pass)"
    nombre="usuario1"
    [[ "$(sb_users_count hysteria)" -eq 0 ]] && sb_user_add hysteria "$nombre" "" "$pass"
    cp /etc/systemd/system/xraypro-hysteria.service /etc/systemd/system/xraypro-hysteria.service.apernet-bak 2>/dev/null
    ssh_svc_set hysteria engine singbox; ssh_svc_set hysteria enabled True
    if sb_apply hysteria; then
        ok "Hysteria2 migrado a sing-box. Crea más usuarios con la opción 6."
    else
        err "La migración no arrancó; vuelvo al motor anterior (apernet)."
        ssh_svc_set hysteria engine apernet
        cp /etc/systemd/system/xraypro-hysteria.service.apernet-bak /etc/systemd/system/xraypro-hysteria.service 2>/dev/null
        systemctl daemon-reload; systemctl restart xraypro-hysteria 2>/dev/null || true
    fi
}

setup_hysteria() {
    if [[ "$(sb_hysteria_engine)" == "apernet" ]]; then
        info "Hysteria2 con motor anterior (apernet) en /etc/hysteria: lo respeto."
        info "Para usuarios por contraseña: opción 9) Migrar a sing-box."
        setup_hysteria_legacy
    else
        setup_hysteria_singbox
    fi
}

setup_hysteria_legacy() {
    ssh_svc_set hysteria engine apernet
    local lista; lista="$(ssh_ask_ports hysteria)"
    ssh_ports_set hysteria "$lista"; ssh_svc_set hysteria enabled True
    read -rp "Contraseña Hysteria2: " pass
    [[ -z "$pass" ]] && { err "Necesita contraseña."; return; }
    local arch; arch="$(uname -m)"
    local bin="hysteria-linux-amd64"; [[ "$arch" == "aarch64" ]] && bin="hysteria-linux-arm64"
    if [[ ! -x /usr/local/bin/hysteria ]]; then
        echo "Descargando Hysteria2 oficial..."
        curl -L --fail -o /usr/local/bin/hysteria \
            "https://github.com/apernet/hysteria/releases/latest/download/$bin" || { err "Descarga falló."; return; }
        chmod +x /usr/local/bin/hysteria
    fi
    mkdir -p /etc/hysteria
    if [[ ! -f /etc/hysteria/cert.pem ]]; then
        openssl req -x509 -newkey rsa:2048 -nodes -keyout /etc/hysteria/key.pem \
            -out /etc/hysteria/cert.pem -days 3650 -subj "/CN=$(server_address)" >/dev/null 2>&1
    fi
    local primero; primero="$(echo "$lista" | cut -d, -f1)"
    cat > /etc/hysteria/config.yaml <<EOF
listen: :$primero
tls:
  cert: /etc/hysteria/cert.pem
  key: /etc/hysteria/key.pem
auth:
  type: password
  password: $pass
masquerade:
  type: proxy
  proxy:
    url: https://www.bing.com
    rewriteHost: true
EOF
    cat > /etc/systemd/system/xraypro-hysteria.service <<EOF
[Unit]
Description=XRAYPRO Hysteria2
After=network.target

[Service]
User=root
ExecStart=/usr/local/bin/hysteria server -c /etc/hysteria/config.yaml
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable xraypro-hysteria >/dev/null 2>&1
    systemctl restart xraypro-hysteria 2>/dev/null || true
    ssh_fw_open "$primero" udp
    ok "Hysteria2 en UDP $primero"
    echo "Enlace cliente: hysteria2://$pass@$(server_address):$primero/?insecure=1&sni=$(server_address)#XRAYPRO"
}

# ---------- herramientas ----------

tool_root() {
    local p1 p2
    echo "Esto pone contraseña a root y habilita entrar directo como root por SSH."
    read -rsp "Nueva contraseña de root: " p1; echo
    read -rsp "Repite la contraseña: " p2; echo
    if [[ -z "$p1" || "$p1" != "$p2" ]]; then err "Las contraseñas no coinciden o están vacías. No se cambió nada."; return; fi
    echo "root:$p1" | chpasswd || { err "No se pudo poner la contraseña."; return; }
    mkdir -p /etc/ssh/sshd_config.d
    cat > /etc/ssh/sshd_config.d/00-root.conf <<'CONF'
PermitRootLogin yes
PasswordAuthentication yes
CONF
    if ! sshd -t 2>/dev/null; then err "La configuración SSH no validó; no se reinició SSH."; return; fi
    systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null
    local ip; ip="$(server_address)"
    render_card magenta "VPS A ROOT LISTO" \
        "Ya puedes entrar directo como root:" \
        "ssh root@$ip" \
        "Prueba en una conexión nueva sin cerrar esta."
}


# ---------- limpiar VPS (paneles anteriores) ----------
# Borra SOLO instalaciones de paneles (XPanel, TX-UI y, si Antonio lo pide,
# TURBO PANEL): servicios, contenedores con nombre de panel, bloques nginx,
# crones, hooks y archivos. NUNCA toca SSH, root, red ni los datos de
# XRAYPRO (usuarios/inbounds), salvo eleccion aparte con otra confirmacion.
tool_limpiar_vps() {
    local r incluir_turbo=0 huerfanos=0 borrar_datos=0
    warn "Esto deja la VPS limpia de paneles anteriores, solo con XRAYPRO."
    warn "NO toca SSH, root ni la red. Tus usuarios/inbounds NO se tocan"
    warn "salvo que lo elijas aparte con otra confirmación."
    if turbo_instalado; then
        read -rp "¿Borrar también TURBO PANEL? [s/N]: " r
        [[ "$r" =~ ^[sS]$ ]] && incluir_turbo=1
    fi
    read -rp "¿Quitar también paquetes huérfanos (apt autoremove)? [s/N]: " r
    [[ "$r" =~ ^[sS]$ ]] && huerfanos=1
    read -rp "¿Borrar ADEMÁS usuarios/inbounds de XRAYPRO? [s/N]: " r
    if [[ "$r" =~ ^[sS]$ ]]; then
        read -rp "Escribe BORRAR XRAYPRO para confirmar eso: " r
        if [[ "$r" == "BORRAR XRAYPRO" ]]; then borrar_datos=1
        else info "Datos de XRAYPRO conservados."; fi
    fi

    # --- inventario exacto de lo que se borrará ---
    local unidades=() rutas=() nginxs=() crones=() hooks=() contenedores=() sudoers=()
    local u f c
    for u in checkuser89 x-ui tx-ui sing-box xpanel; do
        systemctl cat "$u" >/dev/null 2>&1 && unidades+=("$u")
    done
    [[ "$incluir_turbo" == "1" ]] && systemctl cat turbopanel-checkuser >/dev/null 2>&1 \
        && unidades+=("turbopanel-checkuser")
    for f in /var/www/html/app /var/www/html/cp /var/www/xpanel /var/www/xpanelport \
             /opt/xraypro-checkuser89 /usr/local/x-ui /etc/x-ui \
             /etc/xraypro/xpanel-ssl /etc/xraypro/turbopanel-ssl; do
        [[ -e "$f" ]] && rutas+=("$f")
    done
    if [[ "$incluir_turbo" == "1" ]]; then
        for f in "$TP_DIR" "$TP_STATE" "$TP_SRC"; do [[ -e "$f" ]] && rutas+=("$f"); done
    fi
    for f in /etc/nginx/sites-available/xpanel /etc/nginx/sites-enabled/xpanel; do
        [[ -e "$f" || -L "$f" ]] && nginxs+=("$f")
    done
    if [[ "$incluir_turbo" == "1" ]]; then
        for f in "$TP_CONF" "$TP_LINK"; do [[ -e "$f" || -L "$f" ]] && nginxs+=("$f"); done
    fi
    local default_panel=0
    if grep -qsE 'root[[:space:]]+/var/www/html/(cp|app)|xpanel' /etc/nginx/sites-available/default; then
        default_panel=1
    fi
    for f in /etc/cron.d/*; do
        [[ -f "$f" ]] || continue
        if grep -qsiE 'xpanel|x-ui|tx-ui|/var/www/html|/usr/local/x-ui' "$f"; then crones+=("$f")
        elif [[ "$incluir_turbo" == "1" ]] && grep -qsi 'turbopanel' "$f"; then crones+=("$f"); fi
    done
    local cron_root_lineas=0
    if crontab -l >/dev/null 2>&1; then
        cron_root_lineas="$(crontab -l 2>/dev/null | grep -ciE 'xpanel|x-ui|tx-ui|/var/www/html|/usr/local/x-ui' || true)"
        [[ "$incluir_turbo" == "1" ]] && cron_root_lineas=$((cron_root_lineas + $(crontab -l 2>/dev/null | grep -ci 'turbopanel' || true)))
    fi
    for f in /etc/letsencrypt/renewal-hooks/pre/xraypro-xpanel.sh \
             /etc/letsencrypt/renewal-hooks/post/xraypro-xpanel.sh \
             /etc/letsencrypt/renewal-hooks/deploy/xraypro-xpanel.sh \
             /etc/letsencrypt/renewal-hooks/deploy/xraypro-panel.sh; do
        [[ -e "$f" ]] && hooks+=("$f")
    done
    if [[ "$incluir_turbo" == "1" ]]; then
        for f in /etc/letsencrypt/renewal-hooks/pre/xraypro-turbopanel.sh \
                 /etc/letsencrypt/renewal-hooks/post/xraypro-turbopanel.sh \
                 /etc/letsencrypt/renewal-hooks/deploy/xraypro-turbopanel.sh; do
            [[ -e "$f" ]] && hooks+=("$f")
        done
    fi
    if command -v docker >/dev/null 2>&1; then
        while IFS= read -r c; do [[ -n "$c" ]] && contenedores+=("$c"); done < <(
            docker ps -a --format '{{.Names}} {{.Image}}' 2>/dev/null \
              | grep -iE 'xpanel|x-ui|tx-ui|sing-box|turbopanel' | awk '{print $1}')
    fi
    for f in /etc/sudoers.d/*; do
        [[ -f "$f" ]] && grep -qsiE 'xpanel|/var/www/html' "$f" && sudoers+=("$f")
    done
    local db_xpanel=""
    db_xpanel="$(xpanel_env_val DB_DATABASE 2>/dev/null)"
    [[ "$db_xpanel" =~ ^xpanel ]] || db_xpanel=""

    echo
    render_card magenta "SE BORRARÁ EXACTAMENTE ESTO" \
        "Servicios systemd: ${unidades[*]:-ninguno}" \
        "Contenedores Docker de panel: ${contenedores[*]:-ninguno}" \
        "Bloques nginx: ${nginxs[*]:-ninguno}$([[ "$default_panel" == "1" ]] && echo ' + default contaminado (se desactiva y se deja limpio)')" \
        "Carpetas/archivos: ${rutas[*]:-ninguno}" \
        "Crones: ${crones[*]:-ninguno} (líneas en crontab root: $cron_root_lineas)" \
        "Hooks SSL: ${hooks[*]:-ninguno}" \
        "Sudoers de panel: ${sudoers[*]:-ninguno}" \
        "Base de datos MariaDB: ${db_xpanel:-ninguna}" \
        "Paquetes huérfanos: $([[ "$huerfanos" == "1" ]] && echo 'sí (apt autoremove)' || echo no)" \
        "Datos XRAYPRO (usuarios/inbounds): $([[ "$borrar_datos" == "1" ]] && echo 'SÍ, se borran' || echo 'NO se tocan')" \
        "SSH, root y red: NO se tocan nunca"
    read -rp "Escribe BORRAR para ejecutar la limpieza: " r
    [[ "$r" == "BORRAR" ]] || { info "Cancelado. No se tocó nada."; return; }

    # --- respaldo previo en /root (si falla, no se borra nada) ---
    local fecha bk staging
    fecha="$(date +%Y%m%d-%H%M%S)"
    bk="/root/xraypro-limpieza-antes-borrar-$fecha.tar.gz"
    staging="$(mktemp -d /root/.limpieza-$fecha.XXXXXX)" || { err "No pude crear carpeta de respaldo."; return; }
    {
        echo "Limpieza XRAYPRO $XRAYPRO_VERSION — $fecha"
        echo "Servicios: ${unidades[*]:-}"; echo "Contenedores: ${contenedores[*]:-}"
        echo "Nginx: ${nginxs[*]:-} default_panel=$default_panel"
        echo "Rutas: ${rutas[*]:-}"; echo "Crones: ${crones[*]:-}"
        echo "Hooks: ${hooks[*]:-}"; echo "Sudoers: ${sudoers[*]:-}"
        echo "BD: $db_xpanel huerfanos=$huerfanos borrar_datos=$borrar_datos turbo=$incluir_turbo"
    } > "$staging/manifiesto.txt"
    crontab -l > "$staging/crontab-root.txt" 2>/dev/null || true
    ss -tulnp > "$staging/puertos-antes.txt" 2>/dev/null || true
    systemctl list-units --type=service --state=running --no-pager > "$staging/servicios-antes.txt" 2>/dev/null || true
    local respaldo=("$staging")
    for f in "${rutas[@]:-}" "${nginxs[@]:-}" "${crones[@]:-}" "${hooks[@]:-}" "${sudoers[@]:-}"; do
        [[ -n "$f" && -e "$f" ]] && respaldo+=("$f")
    done
    [[ -e /etc/nginx/sites-available/default ]] && respaldo+=(/etc/nginx/sites-available/default)
    [[ "$borrar_datos" == "1" && -e "$DATA_FILE" ]] && respaldo+=("$DATA_FILE")
    for u in "${unidades[@]:-}"; do
        [[ -n "$u" && -e "/etc/systemd/system/$u.service" ]] && respaldo+=("/etc/systemd/system/$u.service")
    done
    if ! tar -czf "$bk" --ignore-failed-read "${respaldo[@]}" 2>/dev/null; then
        err "El respaldo falló; no se borró nada. Revisa espacio en /root."
        rm -rf "$staging"; return
    fi
    rm -rf "$staging"
    ok "Respaldo previo: $bk"

    # --- ejecutar ---
    for c in "${contenedores[@]:-}"; do
        [[ -n "$c" ]] && { docker stop "$c" >/dev/null 2>&1; docker rm "$c" >/dev/null 2>&1; }
    done
    for u in "${unidades[@]:-}"; do
        [[ -n "$u" ]] || continue
        systemctl stop "$u" 2>/dev/null || true
        systemctl disable "$u" >/dev/null 2>&1 || true
        rm -f "/etc/systemd/system/$u.service"
    done
    pkill -f 'sb_xpanel|/usr/local/x-ui/x-ui' 2>/dev/null || true
    for f in "${nginxs[@]:-}" "${crones[@]:-}" "${hooks[@]:-}" "${sudoers[@]:-}"; do
        [[ -n "$f" ]] && rm -rf "$f"
    done
    if [[ "$default_panel" == "1" ]]; then
        rm -f /etc/nginx/sites-enabled/default
        cat > /etc/nginx/sites-available/default <<'NGINX'
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    root /var/www/html;
    location / { return 404; }
}
NGINX
    fi
    if [[ "$cron_root_lineas" -gt 0 ]]; then
        local patron='xpanel|x-ui|tx-ui|/var/www/html|/usr/local/x-ui'
        [[ "$incluir_turbo" == "1" ]] && patron="$patron|turbopanel"
        crontab -l 2>/dev/null | grep -viE "$patron" | crontab - 2>/dev/null || true
    fi
    for f in "${rutas[@]:-}"; do [[ -n "$f" ]] && rm -rf "$f"; done
    rm -f "$BASE_DIR/panel_mode" "$BASE_DIR/panel_cred.txt" \
          "$BASE_DIR/panel_domain.txt" "$BASE_DIR/panel_path.txt"
    if [[ -n "$db_xpanel" ]] && command -v mysql >/dev/null 2>&1; then
        mysql -e "DROP DATABASE IF EXISTS \`$db_xpanel\`;" 2>/dev/null \
            && ok "Base de datos $db_xpanel borrada." \
            || warn "No pude borrar la BD $db_xpanel (queda en MariaDB, sin panel)."
    fi
    systemctl daemon-reload 2>/dev/null || true
    systemctl reset-failed 2>/dev/null || true
    if command -v nginx >/dev/null 2>&1; then
        if nginx -t >/dev/null 2>&1; then
            systemctl reload nginx 2>/dev/null || systemctl restart nginx 2>/dev/null || true
        else
            warn "nginx -t no validó; revisa con: nginx -t"
        fi
    fi
    # El script vuelve a mandar: su Xray y su chequeo 89 quedan habilitados.
    systemctl enable xray xraypro-check >/dev/null 2>&1 || true
    if [[ "$borrar_datos" == "1" ]]; then
        printf '{"checkPort": 89, "domain": "", "telegram": {"token": "", "chatId": ""}, "inbounds": []}\n' > "$DATA_FILE"
        apply_config || true
    else
        systemctl restart xray 2>/dev/null || true
        systemctl restart xraypro-check 2>/dev/null || true
    fi
    if [[ "$huerfanos" == "1" ]]; then
        info "Quitando paquetes huérfanos (apt autoremove)..."
        DEBIAN_FRONTEND=noninteractive apt-get autoremove -y 2>&1 | tail -3
    fi

    # --- resultado: puertos y servicios ---
    local lineas=() pt ocupante
    for pt in 80 443 89 8081 8082 8083 8787; do
        ocupante="$(xpanel_puerto_ocupante "$pt" 2>/dev/null)"
        lineas+=("Puerto $pt: $([[ -n "$ocupante" ]] && echo "ocupado por $ocupante" || echo libre)")
    done
    lineas+=("SSH: $(marca_estado "$(systemctl is-active ssh 2>/dev/null || systemctl is-active sshd 2>/dev/null)")")
    lineas+=("Xray (script): $(marca_estado "$(systemctl is-active xray 2>/dev/null)")")
    lineas+=("Chequeo 89 (script): $(marca_estado "$(systemctl is-active xraypro-check 2>/dev/null)")")
    lineas+=("nginx: $(marca_estado "$(systemctl is-active nginx 2>/dev/null)")")
    lineas+=("Respaldo: $bk")
    lineas+=("Siguiente paso: Panel web > 1) TURBO PANEL > 1) Instalar")
    render_card magenta "VPS LIMPIA — SOLO XRAYPRO" "${lineas[@]}"
    info "Servicios activos ahora:"
    systemctl list-units --type=service --state=running --no-pager --no-legend 2>/dev/null \
        | awk '{print "  " $1}' | head -25
}

# ---------- GCP Cloud Run (dominio run.app) ----------
# Paquete seguro fiel al sshws-gcp-config original, servido solo desde
# nuestro repo ($REPO_RAW/gcp/). Necesita gcloud con la sesión Google
# de Antonio: nunca se pide contraseña aquí; el login es el oficial
# de gcloud (auth login / init) o Cloud Shell, donde ya viene.
GCP_DIR="$BASE_DIR/gcp"
gcp_asegurar_paquete() {
    local archivos=(ssh-manager.sh build-service-ssh.sh edit-service-ssh.sh \
        remove-service-ssh.sh fix-423-too-many-requests.sh \
        install-ssh-manager.sh README.md \
        sshws-gcp/Dockerfile sshws-gcp/main.go sshws-gcp/go.mod)
    local f falta=0
    for f in "${archivos[@]}"; do [[ -s "$GCP_DIR/$f" ]] || falta=1; done
    if [[ "$falta" == "1" ]]; then
        info "Descargando paquete GCP desde nuestro repo (thefather12/xraypro-script/gcp)..."
        mkdir -p "$GCP_DIR/sshws-gcp"
        for f in "${archivos[@]}"; do
            curl -fsSL --max-time 30 "$REPO_RAW/gcp/$f?v=$(date +%s)" -o "$GCP_DIR/$f" \
                || { err "No pude bajar gcp/$f de nuestro repo."; return 1; }
            [[ -s "$GCP_DIR/$f" ]] || { err "gcp/$f llegó vacío."; return 1; }
        done
        chmod +x "$GCP_DIR"/*.sh
        ok "Paquete GCP listo en $GCP_DIR"
    fi
    return 0
}

gcp_instalar_gcloud() {
    warn "Se instalará Google Cloud CLI desde el repo oficial de Google (apt)."
    read -rp "¿Instalar gcloud oficial ahora? [s/N]: " r
    [[ "$r" == "s" || "$r" == "S" ]] || return 1
    apt-get update -y >/dev/null 2>&1
    apt-get install -y apt-transport-https ca-certificates gnupg curl >/dev/null 2>&1
    curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg \
        | gpg --dearmor --yes -o /usr/share/keyrings/cloud.google.gpg \
        || { err "No pude bajar la llave oficial de Google."; return 1; }
    echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" \
        > /etc/apt/sources.list.d/google-cloud-sdk.list
    apt-get update -y >/dev/null 2>&1
    DEBIAN_FRONTEND=noninteractive apt-get install -y google-cloud-cli \
        || { err "Falló la instalación de google-cloud-cli."; return 1; }
    command -v gcloud >/dev/null && ok "gcloud instalado: $(gcloud --version 2>/dev/null | head -1)"
}

gcp_guia_cloud_shell() {
    render_card cyan "GCP EN CLOUD SHELL (RECOMENDADO)" \
        "1) En tu teléfono/PC abre: console.cloud.google.com" \
        "2) Toca el icono de Cloud Shell (terminal arriba a la derecha)." \
        "   Ahí gcloud y docker ya vienen, con tu sesión Google." \
        "3) Pega en pedazos cortos:" \
        "   A=https://raw.githubusercontent.com" \
        "   B=/thefather12/xraypro-script/main/gcp" \
        "   mkdir -p gcp/sshws-gcp && cd gcp" \
        "   for f in ssh-manager.sh build-service-ssh.sh edit-service-ssh.sh remove-service-ssh.sh fix-423-too-many-requests.sh install-ssh-manager.sh; do curl -fsSLO \$A\$B/\$f; done" \
        "   cd sshws-gcp" \
        "   for f in Dockerfile main.go go.mod; do curl -fsSLO \$A\$B/sshws-gcp/\$f; done" \
        "   cd .. && bash ssh-manager.sh" \
        "Nunca escribas tu contraseña Google en un script: el login" \
        "es solo el oficial de Google/gcloud."
}

gcp_cuenta() {
    local cuenta proyecto
    cuenta="$(gcloud config get-value account 2>/dev/null)"
    proyecto="$(gcloud config get-value project 2>/dev/null)"
    if [[ -z "$cuenta" || -z "$proyecto" ]]; then
        warn "gcloud no tiene sesión/proyecto en esta VPS."
        render_submenu cyan "SESIÓN GOOGLE (OFICIAL)" \
            "1) gcloud init (login oficial de Google)" \
            "2) gcloud auth login --no-launch-browser (pegar código)" \
            "3) Mejor en Cloud Shell (guía)"
        read -rp "Elige: " op
        case "$op" in
            1) gcloud init ;;
            2) gcloud auth login --no-launch-browser ;;
            3) gcp_guia_cloud_shell; return 1 ;;
            *) return 1 ;;
        esac
        cuenta="$(gcloud config get-value account 2>/dev/null)"
        proyecto="$(gcloud config get-value project 2>/dev/null)"
        [[ -z "$cuenta" ]] && { err "Sin sesión Google todavía."; return 1; }
    fi
    render_card cyan "CUENTA GOOGLE ACTIVA" \
        "Cuenta:   $cuenta" \
        "Proyecto: ${proyecto:-(sin proyecto, corre gcloud init)}"
    read -rp "¿Continuar con esta cuenta/proyecto? [s/N]: " r
    [[ "$r" == "s" || "$r" == "S" ]]
}

tool_gcp_cloudrun() {
    gcp_asegurar_paquete || return
    if ! command -v gcloud >/dev/null 2>&1; then
        warn "En esta VPS no está gcloud (hace falta tu sesión Google)."
        render_submenu cyan "GCP CLOUD RUN — FALTA GCLOUD" \
            "1) Instalar gcloud oficial de Google aquí" \
            "2) Hacerlo en Cloud Shell (guía, recomendado)"
        read -rp "Elige: " op
        case "$op" in
            1) gcp_instalar_gcloud || return ;;
            2) gcp_guia_cloud_shell; return ;;
            *) return ;;
        esac
    fi
    gcp_cuenta || return
    while true; do
        render_submenu cyan "GCP CLOUD RUN (DOMINIO run.app)" \
            "1) Construir servicio (build)" \
            "2) Editar servicio (DHOST/DPORT)" \
            "3) Remover servicio/imagen/repo" \
            "4) Reparar 423 (reiniciar servicios)" \
            "5) Panel SSH-WS completo (manager)" \
            "6) Instalar comando manager-ssh" \
            "7) Cambiar cuenta/proyecto Google" \
            "8) Guía Cloud Shell"
        read -rp "Elige: " op
        case "$op" in
            1)
                if ! command -v docker >/dev/null 2>&1; then
                    warn "Construir la imagen necesita docker y en esta VPS no está."
                    read -rp "¿Instalar docker.io con apt? [s/N]: " r
                    if [[ "$r" == "s" || "$r" == "S" ]]; then
                        DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io \
                            && systemctl enable --now docker 2>/dev/null
                    fi
                fi
                bash "$GCP_DIR/build-service-ssh.sh" ;;
            2) bash "$GCP_DIR/edit-service-ssh.sh" ;;
            3) bash "$GCP_DIR/remove-service-ssh.sh" ;;
            4) bash "$GCP_DIR/fix-423-too-many-requests.sh" ;;
            5) bash "$GCP_DIR/ssh-manager.sh" ;;
            6) bash "$GCP_DIR/install-ssh-manager.sh" ;;
            7) gcloud init; gcp_cuenta || true ;;
            8) gcp_guia_cloud_shell ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

submenu_herramientas() {
    while true; do
        render_submenu magenta "HERRAMIENTAS" \
            "1) Puertos en uso" \
            "2) Prueba de velocidad" \
            "3) Limpiar memoria (RAM/cache)" \
            "4) Monitor htop" \
            "5) Fail2Ban (protección SSH)" \
            "6) Bloquear torrents" \
            "7) Cambiar nombre del servidor" \
            "8) Auto iniciar el panel al entrar" \
            "9) Reiniciar el VPS" \
            "10) Pasar la VPS a root (contraseña)" \
            "11) Limpiar VPS (borrar instalaciones anteriores)" \
            "12) GCP Cloud Run (dominio run.app)"
        read -rp "Elige: " op
        case "$op" in
            1) tool_puertos ;;
            2) tool_speedtest ;;
            3) sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null; apt-get autoclean -y >/dev/null 2>&1; render_card magenta "MEMORIA" "RAM y caché limpiadas." "$(free -m | awk 'NR==2{printf "RAM en uso: %s MB de %s MB", $3, $2}')" ;;
            4) command -v htop >/dev/null || ssh_apt htop; htop ;;
            5) tool_fail2ban ;;
            6) tool_blockbt ;;
            7) read -rp "Nuevo nombre: " hn; hostnamectl set-hostname "$hn" 2>/dev/null && ok "Nombre cambiado a $hn (reinicia para verlo)." ;;
            8) tool_autorun ;;
            9) read -rp "¿Reiniciar el VPS ahora? [s/N]: " r; [[ "$r" == "s" ]] && reboot ;;
            10) tool_root ;;
            11) tool_limpiar_vps ;;
            12) tool_gcp_cloudrun ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}

tool_puertos() {
    python3 - <<'PY'
import subprocess
CYAN = "\033[0;36m"; BOLD = "\033[1m"; OFF = "\033[0m"; WHITE = "\033[1;37m"; GREY = "\033[0;37m"
try:
    out = subprocess.run(["ss", "-tulnp"], capture_output=True, text=True).stdout.splitlines()[1:]
except Exception:
    out = []
print()
print(f"{CYAN}╭─{BOLD} PUERTOS EN USO {OFF}{CYAN}" + "─" * 46 + f"{OFF}")
print(f"{CYAN}│{OFF}  {WHITE}{'Proto':<7}{'Puerto':<9}Proceso{OFF}")
print(f"{CYAN}│{OFF}  {GREY}" + "─" * 52 + f"{OFF}")
vistos = set()
for l in out:
    p = l.split()
    if len(p) < 5:
        continue
    proto = p[0]; local = p[4]
    puerto = local.rsplit(":", 1)[-1]
    proc = ""
    if "users:" in l:
        try:
            proc = l.split('users:(("')[1].split('"')[0]
        except Exception:
            proc = ""
    clave = (proto, puerto, proc)
    if clave in vistos:
        continue
    vistos.add(clave)
    print(f"{CYAN}│{OFF}  {WHITE}{proto:<7}{puerto:<9}{proc}{OFF}")
print(f"{CYAN}╰" + "─" * 53 + f"{OFF}")
print(f"  {WHITE}0) Volver{OFF}")
PY
}

tool_speedtest() {
    if ! command -v speedtest-cli >/dev/null; then ssh_apt speedtest-cli; fi
    local res
    res="$(speedtest-cli --simple 2>/dev/null)" || { err "No se pudo medir."; return; }
    local ping bajada subida
    ping="$(echo "$res" | grep -i ping | cut -d' ' -f2-)"
    bajada="$(echo "$res" | grep -i download | cut -d' ' -f2-)"
    subida="$(echo "$res" | grep -i upload | cut -d' ' -f2-)"
    render_card magenta "PRUEBA DE VELOCIDAD" \
        "Ping:     $ping" \
        "Bajada:   $bajada" \
        "Subida:   $subida"
}

tool_fail2ban() {
    ssh_apt fail2ban
    cat > /etc/fail2ban/jail.d/xraypro.conf <<'EOF'
[sshd]
enabled = true
maxretry = 5
bantime = 3600
EOF
    systemctl enable fail2ban >/dev/null 2>&1
    systemctl restart fail2ban 2>/dev/null || true
    ok "Fail2Ban activo: 5 intentos fallidos = 1 hora bloqueado."
}

tool_blockbt() {
    local reglas=("BitTorrent" "torrent" "announce" "peer_id")
    for r in "${reglas[@]}"; do
        iptables -C FORWARD -m string --string "$r" --algo bm -j DROP 2>/dev/null || \
            iptables -A FORWARD -m string --string "$r" --algo bm -j DROP 2>/dev/null || true
    done
    ok "Bloqueo de torrents aplicado (se pierde al reiniciar si no guardas iptables)."
}

tool_autorun() {
    if grep -q "xraypro" /root/.bashrc 2>/dev/null; then
        sed -i '/xraypro/d' /root/.bashrc
        ok "Auto inicio APAGADO."
    else
        echo '[[ $- == *i* ]] && xraypro' >> /root/.bashrc
        ok "Auto inicio ENCENDIDO: el panel abre solo al entrar por SSH."
    fi
}

monitor_protocolos() {
    while true; do
        clear
        local lineas=()
        for svc in openssh dropbear stunnel sslh ws wss squid openvpn udpgw slowdns bhttp udpcustom hysteria hcr tuic; do
            local unit estado puertos nombre
            unit="$(ssh_proto_unit "$svc")"
            estado="$(systemctl is-active "$unit" 2>/dev/null)"
            puertos="$(ssh_ports_get "$svc" 2>/dev/null)"
            case "$svc" in
                openssh) nombre="OpenSSH" ;; dropbear) nombre="Dropbear" ;;
                stunnel) nombre="Stunnel" ;; sslh) nombre="SSLH" ;;
                ws) nombre="WebSocket" ;; wss) nombre="WebSocket+SSL" ;;
                squid) nombre="Squid" ;; openvpn) nombre="OpenVPN" ;;
                udpgw) nombre="UDPGW" ;; slowdns) nombre="SlowDNS" ;;
                bhttp) nombre="BHTTP" ;; udpcustom) nombre="UDP-Custom" ;;
                hysteria) nombre="UDP-Hysteria" ;; hcr) nombre="HCR" ;;
                tuic) nombre="TUIC" ;;
                *) nombre="$svc" ;;
            esac
            lineas+=("$(printf '%-14s :%-12s %s' "$nombre" "$puertos" "$(marca_estado "$estado")")")
        done
        lineas+=("$(printf '%-14s :%-12s %s' "Xray" "inbounds" "$(marca_estado "$(systemctl is-active xray 2>/dev/null)")")")
        lineas+=("$(printf '%-14s :%-12s %s' "Chequeo" "$(py_get checkPort)" "$(marca_estado "$(systemctl is-active xraypro-check 2>/dev/null)")")")
        lineas+=("$(printf '%-14s :%-12s %s' "CheckUser" "$(checkuser_cfg_get port)" "$(marca_estado "$(systemctl is-active xraypro-checkuser 2>/dev/null)")")")
        render_card cyan "MONITOR DE PROTOCOLOS" "${lineas[@]}"
        echo "Enter para refrescar · 0 para volver"
        read -rp "" r
        [[ "$r" == "0" ]] && break
    done
}


add_user() {
    local idx; idx="$(pick_inbound)" || return
    [[ "$idx" =~ ^[0-9]+$ ]] || { err "Inbound no válido."; return; }
    read -rp "Nombre del usuario: " name
    [[ -z "$name" ]] && { err "El nombre no puede ir vacío."; return; }
    local protocol
    protocol="$(python3 -c "import json;print(json.load(open('$DATA_FILE'))['inbounds'][$idx]['protocol'])")"
    local uuid
    if [[ "$protocol" == "vmess" || "$protocol" == "vless" ]]; then
        render_submenu yellow "CREDENCIAL DEL USUARIO" \
            "1) Generar un UUID nuevo" "2) Pegar un UUID existente"
        read -rp "Elige [1]: " opt; opt="${opt:-1}"
        if [[ "$opt" == "2" ]]; then
            read -rp "Pega el UUID: " uuid
        else
            uuid="$(gen_uuid)"
        fi
    elif [[ "$protocol" == "shadowsocks" ]]; then
        render_submenu yellow "CONTRASEÑA SHADOWSOCKS" \
            "1) Generar" "2) Pegar (base64 16/32 bytes)"
        read -rp "Elige [1]: " opt; opt="${opt:-1}"
        if [[ "$opt" == "2" ]]; then
            read -rp "Pega la contraseña: " uuid
        else
            uuid="$(python3 -c "import base64,os;print(base64.b64encode(os.urandom(16)).decode())")"
        fi
    else
        render_submenu yellow "CONTRASEÑA DEL USUARIO" \
            "1) Generar" "2) Pegar una"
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

panel_mode_on() { [[ -f "$BASE_DIR/panel_mode" ]]; }

apply_config() {
    if panel_mode_on; then
        warn "Modo panel activo: el panel TX-UI manda en Xray. El script no toca la configuración."
        return 0
    fi
    cp "$XRAY_CONF" "$XRAY_CONF.bak" 2>/dev/null || true
    gen_config
    if ! "$XRAY_BIN" run -test -config "$XRAY_CONF" >/dev/null 2>&1; then
        err "La configuración generada no pasó la prueba de Xray. Se restauró la anterior."
        "$XRAY_BIN" run -test -config "$XRAY_CONF" 2>&1 | tail -5
        cp "$XRAY_CONF.bak" "$XRAY_CONF" 2>/dev/null || true
        return 1
    fi
    systemctl restart xray
    systemctl restart xraypro-check
    open_ports
    ok "Configuración aplicada y servicios reiniciados."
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


# Genera par X25519 corto (74 caracteres) para VLESS sin TLS con el binario Xray.
# El par ML-KEM-768 mide ~1610 caracteres y se corta al pegarlo en el Gen desde el teléfono.
# Imprime "decryption<TAB>encryption" o nada si no soporta vlessenc.
vlessenc_pair() {
    "$XRAY_BIN" vlessenc 2>/dev/null | python3 -c '
import sys, re
txt = sys.stdin.read()
pairs = re.findall(r"\"decryption\":\s*\"([^\"]+)\"\s*\n\s*\"encryption\":\s*\"([^\"]+)\"", txt)
if pairs:
    d, e = pairs[0]  # X25519 corto; pairs[-1] es ML-KEM-768 largo
    print(d + chr(9) + e)
'
}

# Inbounds predefinidos ordenados: VMess/VLESS/Trojan en WS, XHTTP y TCP-TLS.
preset_tags() { echo "vmess-ws vmess-xhttp vmess-tcp-tls vless-ws vless-xhttp vless-tcp-tls trojan-ws trojan-xhttp trojan-tcp-tls"; }

create_preset_inbounds() {
    read -rp "Puerto inicial [10001]: " base; base="${base:-10001}"
    local pair dec="" enc=""
    pair="$(vlessenc_pair)"
    if [[ -n "$pair" ]]; then IFS=$'	' read -r dec enc <<< "$pair"; fi
    # Puertos ya escuchando en el sistema (no solo en los datos): se omiten.
    local ocupados; ocupados="$(ss -tlnH 2>/dev/null | awk '{print $4}' | sed 's/.*://' | sort -un | tr '
' ',' )"
    # TLS solo si se puede generar el certificado autofirmado.
    local hay_tls=1
    command -v openssl >/dev/null 2>&1 || hay_tls=0
    cp "$DATA_FILE" "$DATA_FILE.bak" 2>/dev/null || true
    local result
    result="$(python3 - "$DATA_FILE" "$base" "$dec" "$enc" "$ocupados" "$hay_tls" <<'PY'
import json, sys
f, base, dec, enc = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
ocupados = {int(x) for x in sys.argv[5].split(",") if x.isdigit()}
hay_tls = sys.argv[6] == "1"
data = json.load(open(f))
ports = {ib["port"] for ib in data["inbounds"]}
tags = {ib["tag"] for ib in data["inbounds"]}
defs = []
for proto, path in (("vmess","/vmess"),("vless","/vless"),("trojan","/trojan")):
    defs.append((proto, "ws", "none", path))
    defs.append((proto, "xhttp", "none", "/xhttp" if proto=="vless" else "/xhttp-"+proto))
    defs.append((proto, "tcp", "tls", "/"))
created, skipped = [], []
for i, (proto, net, sec, path) in enumerate(defs):
    port = base + i
    tag = f"{proto}-{net}" + ("-tls" if sec == "tls" else "")
    if sec == "tls" and not hay_tls:
        skipped.append(f"{tag} :{port} (sin certificado, omitido)"); continue
    if port in ports or tag in tags:
        skipped.append(f"{tag} :{port} (ya existe, omitido)"); continue
    if port in ocupados:
        skipped.append(f"{tag} :{port} (puerto ocupado, omitido)"); continue
    ib = {"tag": tag, "protocol": proto, "network": net, "port": port,
          "host": "", "path": path, "mode": "auto", "padding": "default",
          "clients": [], "security": sec, "preset": True, "enable": True}
    if proto == "vless" and sec == "none" and dec:
        ib["vlessDecryption"] = dec; ib["vlessEncryption"] = enc
    data["inbounds"].append(ib); created.append(f"{tag} :{port}")
json.dump(data, open(f, "w"), indent=2)
print(chr(10).join(created) if created else "NINGUNO")
for x in skipped: print("OMITIDO " + x)
PY
)"
    echo "$result" | grep "^OMITIDO" | sed 's/^OMITIDO /  Omitido: /' || true
    if [[ "$(echo "$result" | head -1)" == "NINGUNO" ]]; then
        warn "No se creó ninguno: puertos ocupados o ya existen."
        return
    fi
    if apply_config; then
        ok "Inbounds predefinidos creados:"
        echo "$result" | grep -v "^OMITIDO"
    else
        err "La config no validó; se restauraron los datos anteriores."
        cp "$DATA_FILE.bak" "$DATA_FILE" 2>/dev/null || true
        apply_config
    fi
}

preset_estado() {
    python3 - "$DATA_FILE" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
tags = "vmess-ws vmess-xhttp vmess-tcp-tls vless-ws vless-xhttp vless-tcp-tls trojan-ws trojan-xhttp trojan-tcp-tls".split()
print()
for t in tags:
    ib = next((x for x in data["inbounds"] if x["tag"] == t), None)
    if not ib:
        print(f"  {t:<16} no creado")
    else:
        est = "activo" if ib.get("enable", True) else "APAGADO"
        print(f"  {t:<16} :{ib['port']:<6} {est}  usuarios: {len(ib.get('clients',[]))}")
PY
    systemctl is-active --quiet xray 2>/dev/null && ok "Xray activo." || err "Xray APAGADO. Usa la opción Reparar."
}

# Elige un predefinido existente; imprime su tag.
preset_pick() {
    local tags; tags="$(preset_tags)"
    python3 - "$DATA_FILE" $tags <<'PY' >&2
import json, sys
data = json.load(open(sys.argv[1])); tags = sys.argv[2:]
for i, t in enumerate(tags, 1):
    ib = next((x for x in data["inbounds"] if x["tag"] == t), None)
    est = "no creado" if not ib else (f":{ib['port']} " + ("activo" if ib.get("enable", True) else "APAGADO"))
    print(f"  {i}) {t:<16} {est}")
PY
    local op; read -rp "Elige protocolo: " op
    local i=1 t
    for t in $tags; do [[ "$op" == "$i" ]] && { echo "$t"; return; }; i=$((i+1)); done
}

preset_modificar_puerto() {
    local tag; tag="$(preset_pick)"; [[ -z "$tag" ]] && { err "Opción no válida."; return; }
    read -rp "Nuevo puerto para $tag: " np
    [[ "$np" =~ ^[0-9]+$ ]] || { err "Puerto no válido."; return; }
    if ss -tlnH 2>/dev/null | awk '{print $4}' | sed 's/.*://' | grep -qx "$np"; then
        err "El puerto $np ya está ocupado en el sistema. No se cambió nada."; return
    fi
    cp "$DATA_FILE" "$DATA_FILE.bak" 2>/dev/null || true
    python3 - "$DATA_FILE" "$tag" "$np" <<'PY' || { err "Ese puerto ya lo usa otro inbound."; cp "$DATA_FILE.bak" "$DATA_FILE"; return; }
import json, sys
f, tag, np = sys.argv[1], sys.argv[2], int(sys.argv[3])
data = json.load(open(f))
if any(ib["port"] == np and ib["tag"] != tag for ib in data["inbounds"]):
    sys.exit(1)
for ib in data["inbounds"]:
    if ib["tag"] == tag: ib["port"] = np
json.dump(data, open(f, "w"), indent=2)
PY
    apply_config || { cp "$DATA_FILE.bak" "$DATA_FILE"; apply_config; }
}

preset_toggle() {
    local tag; tag="$(preset_pick)"; [[ -z "$tag" ]] && { err "Opción no válida."; return; }
    python3 - "$DATA_FILE" "$tag" <<'PY'
import json, sys
f, tag = sys.argv[1], sys.argv[2]
data = json.load(open(f))
for ib in data["inbounds"]:
    if ib["tag"] == tag:
        ib["enable"] = not ib.get("enable", True)
        print("activo" if ib["enable"] else "APAGADO")
json.dump(data, open(f, "w"), indent=2)
PY
    apply_config
}

preset_apagar_todos() {
    read -rp "¿Apagar TODOS los predefinidos y usar solo tus inbounds? (s/n): " c
    [[ "$c" == "s" ]] || return
    python3 - "$DATA_FILE" $(preset_tags) <<'PY'
import json, sys
f, tags = sys.argv[1], set(sys.argv[2:])
data = json.load(open(f))
for ib in data["inbounds"]:
    if ib["tag"] in tags or ib.get("preset"):
        ib["enable"] = False
json.dump(data, open(f, "w"), indent=2)
PY
    apply_config && ok "Predefinidos apagados. Solo quedan tus inbounds."
}

preset_reparar() {
    warn "Reparando: se apagan los predefinidos y se reaplica la config validada."
    python3 - "$DATA_FILE" $(preset_tags) <<'PY'
import json, sys
f, tags = sys.argv[1], set(sys.argv[2:])
data = json.load(open(f))
for ib in data["inbounds"]:
    if ib["tag"] in tags or ib.get("preset"):
        ib["enable"] = False
json.dump(data, open(f, "w"), indent=2)
PY
    if apply_config; then
        systemctl is-active --quiet xray 2>/dev/null && ok "Xray encendido otra vez, sin predefinidos." || err "Xray sigue apagado; revisa: journalctl -u xray -n 20"
    fi
}

submenu_predefinidos() {
    while true; do
        render_submenu yellow "INBOUNDS PREDEFINIDOS" \
            "1) Ver estado" \
            "2) Crear predefinidos" \
            "3) Modificar puerto de un protocolo" \
            "4) Encender / apagar un protocolo" \
            "5) Apagar TODOS (usar solo mis inbounds)" \
            "6) Reparar Xray (apaga predefinidos)"
        read -rp "Elige: " op
        case "$op" in
            1) preset_estado ;; 2) create_preset_inbounds ;;
            3) preset_modificar_puerto ;; 4) preset_toggle ;;
            5) preset_apagar_todos ;; 6) preset_reparar ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
        pause
    done
}


# Opciones avanzadas de inbound (mismas que TURBO PANEL). Enter = defecto.
# Entrada: protocol network security + OPT_* actuales. Salida: OPT_*.
inbound_options_ask() {
    local protocol="$1" network="$2" security="$3" _o
    OPT_FP="${OPT_FP:-chrome}"; OPT_ALPN="${OPT_ALPN:-}"; OPT_SNI="${OPT_SNI:-}"
    OPT_SVC="${OPT_SVC:-}"; OPT_FLOW="${OPT_FLOW:-}"; OPT_AI="${OPT_AI:-1}"
    OPT_SNIFF="${OPT_SNIFF:-0}"; OPT_TLSMIN="${OPT_TLSMIN:-}"; OPT_TLSMAX="${OPT_TLSMAX:-}"
    render_card cyan "OPCIONES AVANZADAS (Enter = defecto)" \
        "Fingerprint: $OPT_FP · ALPN: ${OPT_ALPN:-automático}" \
        "SNI: ${OPT_SNI:-automático} · Sniffing: $OPT_SNIFF"
    if [[ "$security" == "tls" || "$security" == "reality" ]]; then
        render_submenu yellow "FINGERPRINT" "1) chrome" "2) firefox" "3) safari" "4) ios" "5) android" "6) edge" "7) randomized" "8) none"
        read -rp "Elige [Enter=$OPT_FP]: " _o
        case "$_o" in 1) OPT_FP=chrome;; 2) OPT_FP=firefox;; 3) OPT_FP=safari;; 4) OPT_FP=ios;; 5) OPT_FP=android;; 6) OPT_FP=edge;; 7) OPT_FP=randomized;; 8) OPT_FP=none;; esac
        render_submenu yellow "ALPN" "1) Automático" "2) h2" "3) http/1.1" "4) h2 + http/1.1"
        read -rp "Elige [Enter=${OPT_ALPN:-automático}]: " _o
        case "$_o" in 1) OPT_ALPN="";; 2) OPT_ALPN="h2";; 3) OPT_ALPN="http/1.1";; 4) OPT_ALPN="h2,http/1.1";; esac
        read -rp "SNI [Enter=${OPT_SNI:-automático}]: " _o; [[ -n "$_o" ]] && OPT_SNI="$_o"
    fi
    if [[ "$network" == "grpc" ]]; then
        read -rp "ServiceName gRPC [Enter=${OPT_SVC:-grpc}]: " _o; OPT_SVC="${_o:-${OPT_SVC:-grpc}}"
    fi
    if [[ "$protocol" == "vless" && "$network" == "tcp" && "$security" != "none" ]]; then
        render_submenu yellow "FLOW" "1) Automático (xtls-rprx-vision)" "2) Sin flow"
        read -rp "Elige [Enter=automático]: " _o
        case "$_o" in 1) OPT_FLOW="";; 2) OPT_FLOW="none";; esac
    fi
    if [[ "$security" == "tls" ]]; then
        read -rp "allowInsecure (certificado autofirmado) [Enter=$OPT_AI, 1=sí 0=no]: " _o
        [[ "$_o" == "0" || "$_o" == "1" ]] && OPT_AI="$_o"
        render_submenu yellow "TLS MÍNIMO" "1) Automático" "2) 1.2" "3) 1.3"
        read -rp "Elige [Enter=${OPT_TLSMIN:-automático}]: " _o
        case "$_o" in 1) OPT_TLSMIN="";; 2) OPT_TLSMIN="1.2";; 3) OPT_TLSMIN="1.3";; esac
        render_submenu yellow "TLS MÁXIMO" "1) Automático" "2) 1.2" "3) 1.3"
        read -rp "Elige [Enter=${OPT_TLSMAX:-automático}]: " _o
        case "$_o" in 1) OPT_TLSMAX="";; 2) OPT_TLSMAX="1.2";; 3) OPT_TLSMAX="1.3";; esac
    fi
    read -rp "Sniffing [Enter=$OPT_SNIFF, 1=encendido 0=apagado]: " _o
    [[ "$_o" == "0" || "$_o" == "1" ]] && OPT_SNIFF="$_o"
}

edit_inbound_options() {
    local idx; idx="$(pick_inbound)" || return
    local vals protocol network security
    vals="$(python3 - "$DATA_FILE" "$idx" <<'PY'
import json,sys
ib=json.load(open(sys.argv[1]))["inbounds"][int(sys.argv[2])]
print("\t".join(str(x) for x in [ib.get("protocol",""),ib.get("network",""),ib.get("security","none"),
 ib.get("fingerprint","chrome"),ib.get("alpn",""),ib.get("sni",""),ib.get("serviceName",""),
 ib.get("flow",""),ib.get("allowInsecure",1),ib.get("sniffing",0),ib.get("tlsMin",""),ib.get("tlsMax","")]))
PY
)"
    IFS=$'\t' read -r protocol network security OPT_FP OPT_ALPN OPT_SNI OPT_SVC OPT_FLOW OPT_AI OPT_SNIFF OPT_TLSMIN OPT_TLSMAX <<< "$vals"
    inbound_options_ask "$protocol" "$network" "$security"
    python3 - "$DATA_FILE" "$idx" "$OPT_FP" "$OPT_ALPN" "$OPT_SNI" "$OPT_SVC" "$OPT_FLOW" "$OPT_AI" "$OPT_SNIFF" "$OPT_TLSMIN" "$OPT_TLSMAX" <<'PY'
import json,sys
f,idx=sys.argv[1],int(sys.argv[2]); v=sys.argv[3:]
data=json.load(open(f)); ib=data["inbounds"][idx]
ib.update({"fingerprint":v[0],"alpn":v[1],"sni":v[2],"serviceName":v[3],"flow":v[4],
 "allowInsecure":int(v[5]),"sniffing":int(v[6]),"tlsMin":v[7],"tlsMax":v[8]})
json.dump(data,open(f,"w"),indent=2)
PY
    ok "Opciones del inbound actualizadas: fingerprint $OPT_FP · ALPN ${OPT_ALPN:-automático} · SNI ${OPT_SNI:-automático}"
    apply_config
}

create_inbound() {
    render_submenu yellow "CREAR INBOUND · PROTOCOLO" \
        "1) VMess" "2) VLESS" "3) Trojan" "4) Shadowsocks" "5) SOCKS" "6) HTTP"
    read -rp "Elige [1]: " proto; proto="${proto:-1}"
    local protocol="vmess"
    case "$proto" in
        2) protocol="vless" ;; 3) protocol="trojan" ;;
        4) protocol="shadowsocks" ;; 5) protocol="socks" ;;
        6) protocol="http" ;; *) protocol="vmess" ;;
    esac
    local network="tcp" security="none" host="" path="/$protocol" xmode="auto" xpadding="default"
    if [[ "$protocol" != "shadowsocks" && "$protocol" != "socks" && "$protocol" != "http" ]]; then
        render_submenu yellow "CREAR INBOUND · TRANSPORTE" \
            "1) XHTTP" "2) WebSocket" "3) TCP" "4) gRPC" "5) HTTPUpgrade" "6) mKCP"
        read -rp "Elige [1]: " net; net="${net:-1}"
        case "$net" in
            2) network="ws" ;; 3) network="tcp" ;; 4) network="grpc" ;;
            5) network="httpupgrade" ;; 6) network="mkcp" ;; *) network="xhttp" ;;
        esac
        if [[ "$protocol" == "vless" || "$protocol" == "trojan" ]]; then
            render_submenu yellow "CREAR INBOUND · SEGURIDAD" \
                "1) Ninguna" "2) Reality" "3) TLS (certificado autofirmado)"
            read -rp "Elige [1]: " sec; sec="${sec:-1}"
            case "$sec" in
                2) security="reality" ;; 3) security="tls" ;; *) security="none" ;;
            esac
        elif [[ "$protocol" == "vmess" ]]; then
            render_submenu yellow "CREAR INBOUND · SEGURIDAD" \
                "1) Ninguna" "2) TLS (certificado autofirmado)"
            read -rp "Elige [1]: " sec; sec="${sec:-1}"
            [[ "$sec" == "2" ]] && security="tls"
        fi
        if [[ "$network" == "xhttp" ]]; then
            render_submenu yellow "CREAR INBOUND · MODE XHTTP" \
                "1) auto (recomendado)" "2) packet-up" "3) stream-up" "4) stream-one"
            read -rp "Elige [1]: " md; md="${md:-1}"
            case "$md" in
                2) xmode="packet-up" ;; 3) xmode="stream-up" ;; 4) xmode="stream-one" ;; *) xmode="auto" ;;
            esac
            render_submenu yellow "CREAR INBOUND · PADDING XHTTP" \
                "1) Por defecto" "2) Sin padding" "3) Personalizado"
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
            [[ "$network" == "xhttp" && "$protocol" == "vless" ]] && path="/xhttp"
            read -rp "Ruta (path) [$path]: " _p; path="${_p:-$path}"
            [[ "$path" != /* ]] && path="/$path"
        fi
    fi
    OPT_FP="chrome"; OPT_ALPN=""; OPT_SNI=""; OPT_SVC=""; OPT_FLOW=""; OPT_AI="1"; OPT_SNIFF="0"; OPT_TLSMIN=""; OPT_TLSMAX=""
    if [[ "$protocol" != "shadowsocks" && "$protocol" != "socks" && "$protocol" != "http" ]]; then
        [[ "$network" == "grpc" ]] && OPT_SVC="$host"
        inbound_options_ask "$protocol" "$network" "$security"
        [[ "$network" == "grpc" && -n "$OPT_SVC" ]] && host="$OPT_SVC"
    fi
    render_card cyan "RESUMEN DEL INBOUND" \
        "Protocolo: $protocol" \
        "Transporte: $network" \
        "Seguridad: $security" \
        "Fingerprint: $OPT_FP · ALPN: ${OPT_ALPN:-automático} · SNI: ${OPT_SNI:-automático}"
    read -rp "Puerto [443]: " port; port="${port:-443}"
    read -rp "Nombre del inbound [${protocol}-${port}]: " tag; tag="${tag:-${protocol}-${port}}"
    local dest=""
    if [[ "$security" == "reality" ]]; then
        ok "Reality va en el Gen v2.2: pega el enlace del usuario y se llena solo."
        read -rp "Destino Reality [www.microsoft.com:443]: " dest; dest="${dest:-www.microsoft.com:443}"
    fi
    local vdec="" venc=""
    if [[ "$protocol" == "vless" && "$security" == "none" ]]; then
        local pair; pair="$(vlessenc_pair)"
        if [[ -n "$pair" ]]; then
            IFS=$'\t' read -r vdec venc <<< "$pair"
            ok "VLESS sin TLS: cifrado corto generado automáticamente (74 caracteres, fácil de pegar en el Gen)."
        else
            warn "Tu Xray no soporta vlessenc: el VLESS sin TLS puede no conectar en apps nuevas. Actualiza el núcleo (Servicio > 3)."
        fi
    fi
    local result
    result="$(python3 - "$DATA_FILE" "$tag" "$protocol" "$network" "$port" "$host" "$path" "$security" "$dest" "$xmode" "$xpadding" "$vdec" "$venc" "$OPT_FP" "$OPT_ALPN" "$OPT_SNI" "$OPT_SVC" "$OPT_FLOW" "$OPT_AI" "$OPT_SNIFF" "$OPT_TLSMIN" "$OPT_TLSMAX" <<'PY'
import json, sys, base64, os, subprocess
f, tag, protocol, network, port, host, path, security, dest, xmode, xpadding, vdec, venc = sys.argv[1:14]
fp, alpn, sni, svc, flow, ai, sniff, tlsmin, tlsmax = sys.argv[14:23]
data = json.load(open(f))
if any(ib["port"] == int(port) for ib in data["inbounds"]):
    print("PUERTO_OCUPADO"); sys.exit(0)
if any(ib["tag"] == tag for ib in data["inbounds"]):
    print("NOMBRE_OCUPADO"); sys.exit(0)
ib = {"tag": tag, "protocol": protocol, "network": network,
      "port": int(port), "host": host, "path": path,
      "mode": xmode, "padding": xpadding, "clients": [], "security": security,
      "fingerprint": fp, "alpn": alpn, "sni": sni, "serviceName": svc,
      "flow": flow, "allowInsecure": int(ai), "sniffing": int(sniff),
      "tlsMin": tlsmin, "tlsMax": tlsmax}
if vdec:
    ib["vlessDecryption"] = vdec; ib["vlessEncryption"] = venc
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
    render_card cyan "INBOUND · DATOS PARA EL GEN" \
        "Servidor: $(server_address)" \
        "Puerto: $port · Protocolo: $protocol · Transporte: $network" \
        "Ruta: $path · TLS: $security" \
        "Fingerprint: $OPT_FP · ALPN: ${OPT_ALPN:-automático} · SNI: ${OPT_SNI:-automático}" \
        "Flow: ${OPT_FLOW:-automático} · allowInsecure: $OPT_AI · Sniffing: $OPT_SNIFF" \
        "Crea el usuario en Usuarios UUID y su enlace sale con el cifrado incluido."
    if [[ -n "$venc" ]]; then
        echo "CIFRADO VLESS (campo del Gen):"
        echo "$venc"
    fi
}

days_to_expiry() { python3 -c "import time,sys; d=int(sys.argv[1]); print(int(time.time())+d*86400 if d>0 else 0)" "$1"; }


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

gen_config() {
    mkdir -p "$(dirname "$XRAY_CONF")"
    # Certificado autofirmado para inbounds con TLS (se genera una vez).
    if [[ ! -f "$(dirname "$XRAY_CONF")/xraypro.crt" ]]; then
        openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
            -keyout "$(dirname "$XRAY_CONF")/xraypro.key" \
            -out "$(dirname "$XRAY_CONF")/xraypro.crt" \
            -subj "/CN=xraypro" >/dev/null 2>&1 || true
    fi
    python3 - "$DATA_FILE" "$XRAY_CONF" <<'PY'
import json, sys, time
data = json.load(open(sys.argv[1]))
now = time.time()
inbounds = []
for ib in data.get("inbounds", []):
    if not ib.get("enable", True):
        continue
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
        elif ib["protocol"] == "trojan":
            clients.append({"password": c["uuid"], "email": c["name"]})
        else:
            _cl = {"id": c["uuid"], "email": c["name"]}
            _flow = ib.get("flow", "")
            if ib["protocol"] == "vless" and _flow == "none":
                pass
            elif ib["protocol"] == "vless" and _flow:
                _cl["flow"] = _flow
            elif ib["protocol"] == "vless" and ib.get("security") in ("reality", "tls") and ib.get("network", "xhttp") == "tcp":
                _cl["flow"] = "xtls-rprx-vision"
            clients.append(_cl)
    if ib["protocol"] == "vmess":
        settings = {"clients": clients}
    elif ib["protocol"] == "vless":
        # Sin TLS va el decryption guardado (X25519 corto); con TLS/Reality, none.
        settings = {"clients": clients,
                    "decryption": ib.get("vlessDecryption") or "none"}
    elif ib["protocol"] == "trojan":
        settings = {"clients": clients}
    elif ib["protocol"] == "shadowsocks":
        settings = {"method": ib.get("method", "2022-blake3-aes-128-gcm"),
                    "password": ib.get("serverPassword", ""), "clients": clients}
    elif ib["protocol"] in ("socks", "http"):
        settings = {"auth": "password", "accounts": [
            {"user": c["name"], "pass": c["uuid"]} for c in ib.get("clients", [])],
            "udp": True}
    else:
        settings = {"clients": clients}
    net = ib.get("network", "xhttp")
    _path = ib.get("path", "/") or "/"
    if not _path.startswith("/"):
        _path = "/" + _path
    stream = {"network": net, "security": "none"}
    if ib.get("security") == "reality":
        dest = ib.get("realityDest", "www.microsoft.com:443")
        stream["security"] = "reality"
        stream["realitySettings"] = {
            "show": False, "dest": dest, "xver": 0,
            "serverNames": [ib.get("sni") or dest.rsplit(":", 1)[0]],
            "privateKey": ib.get("realityPrivateKey", ""),
            "shortIds": [ib.get("realityShortId", "")],
        }
    if ib.get("security") == "tls":
        import os
        d = os.path.dirname(sys.argv[2])
        stream["security"] = "tls"
        _tls = {"certificates": [{
            "certificateFile": d + "/xraypro.crt",
            "keyFile": d + "/xraypro.key",
        }]}
        if ib.get("alpn"):
            _tls["alpn"] = [a.strip() for a in ib["alpn"].split(",") if a.strip()]
        if ib.get("sni"):
            _tls["serverName"] = ib["sni"]
        if ib.get("tlsMin"):
            _tls["minVersion"] = ib["tlsMin"]
        if ib.get("tlsMax"):
            _tls["maxVersion"] = ib["tlsMax"]
        stream["tlsSettings"] = _tls
    if net == "xhttp":
        stream["xhttpSettings"] = {
            "host": ib.get("host", ""), "path": _path,
            "mode": ib.get("mode", "packet-up"),
            "extra": {"xmux": {"hKeepAlivePeriod": 15}},
        }
    elif net == "ws":
        stream["wsSettings"] = {"host": ib.get("host", ""), "path": _path}
    elif net == "tcp":
        stream["tcpSettings"] = {"header": {"type": "none"}}
    elif net == "grpc":
        stream["grpcSettings"] = {"serviceName": ib.get("serviceName") or ib.get("host") or "grpc"}
    elif net == "httpupgrade":
        stream["httpupgradeSettings"] = {"host": ib.get("host", ""), "path": _path}
    elif net == "mkcp":
        stream["kcpSettings"] = {"header": {"type": "none"}}
    inbounds.append({
        "tag": ib["tag"], "listen": "0.0.0.0", "port": ib["port"],
        "protocol": ib["protocol"], "settings": settings,
        "streamSettings": stream,
        "sniffing": {"enabled": bool(ib.get("sniffing", 0)), "destOverride": ["http", "tls", "quic"]},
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

gen_uuid() { cat /proc/sys/kernel/random/uuid; }


list_inbounds() {
    python3 - "$DATA_FILE" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
CYAN = "\033[0;36m"; BOLD = "\033[1m"; OFF = "\033[0m"; WHITE = "\033[1;37m"; GREY = "\033[0;37m"
print()
print(f"{CYAN}╭─{BOLD} LISTA DE INBOUNDS {OFF}{CYAN}" + "─" * 46 + f"{OFF}")
print(f"{CYAN}│{OFF}  {WHITE}{'N°':<4}{'Nombre':<16}{'Protocolo':<12}{'Red':<12}{'Puerto':<8}Usuarios{OFF}")
print(f"{CYAN}│{OFF}  {GREY}" + "─" * 52 + f"{OFF}")
if not data["inbounds"]:
    print(f"{CYAN}│{OFF}  {GREY}(sin inbounds todavía){OFF}")
for i, ib in enumerate(data["inbounds"], 1):
    print(f"{CYAN}│{OFF}  {WHITE}{i:<4}{ib['tag']:<16}{ib['protocol'].upper():<12}{ib['network']:<12}{ib['port']:<8}{len(ib['clients'])}{OFF}")
print(f"{CYAN}╰" + "─" * 53 + f"{OFF}")
print(f"  {WHITE}0) Volver{OFF}")
PY
}

list_users() {
    python3 - "$DATA_FILE" <<'PY'
import json, sys, time, math
from datetime import date
data = json.load(open(sys.argv[1])); now = time.time()
CYAN = "[0;36m"; GREEN = "[0;32m"; RED = "[0;31m"
BOLD = "[1m"; OFF = "[0m"; WHITE = "[1;37m"; GREY = "[0;37m"
def dias_restantes(exp):
    if not exp:
        return None
    if isinstance(exp, (int, float)):
        return int(math.ceil((exp - now) / 86400))
    try:
        y, m, d = map(int, str(exp).split("-"))
        return (date(y, m, d) - date.today()).days
    except Exception:
        return 0
def fecha_txt(exp):
    if not exp:
        return "sin venc."
    if isinstance(exp, (int, float)):
        return date.fromtimestamp(exp).strftime("%d/%m/%Y")
    try:
        y, m, d = str(exp).split("-")
        return f"{d}/{m}/{y}"
    except Exception:
        return str(exp)
print()
print(f"{CYAN}╭─{BOLD} USUARIOS XRAY {OFF}{CYAN}" + "─" * 46 + f"{OFF}")
if not data["inbounds"]:
    print(f"{CYAN}│{OFF}  {GREY}(sin inbounds todavía){OFF}")
for ib in data["inbounds"]:
    print(f"{CYAN}│{OFF}  {WHITE}[{ib['tag']}] {ib['protocol'].upper()} :{ib['port']}{OFF}")
    if not ib["clients"]:
        print(f"{CYAN}│{OFF}  {GREY}   (sin usuarios){OFF}")
    for c in ib["clients"]:
        exp = c.get("expiry", 0)
        dr = dias_restantes(exp)
        dias = "sin venc." if dr is None else (f"{dr} días" if dr > 0 else "VENCIDO")
        activo = "activo" if c.get("enable", True) else "deshabilitado"
        if dr is not None and dr <= 0:
            activo = "VENCIDO"
        quota = c.get("quotaGB", 0)
        usado = c.get("usedBytes", 0) / 1e9
        consumo = f"{usado:.2f}/{quota:g} GB" if quota else f"{usado:.2f} GB"
        if quota and usado >= quota:
            consumo += " AGOTADO"
            activo = "AGOTADO"
        marca = f"{GREEN}{activo}{OFF}" if activo == "activo" else f"{RED}{activo}{OFF}"
        print(f"{CYAN}│{OFF}  {WHITE}   {c['name']:<16}{fecha_txt(exp):<12}{dias:<11}{consumo:<15}{OFF}{marca}")
print(f"{CYAN}╰" + "─" * 53 + f"{OFF}")
print(f"  {WHITE}0) Volver{OFF}")
PY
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

pick_inbound() {
    list_inbounds >&2
    read -rp "Número de inbound: " n
    local count; count="$(python3 -c "import json;print(len(json.load(open('$DATA_FILE'))['inbounds']))")"
    if ! [[ "$n" =~ ^[0-9]+$ ]] || (( n < 1 || n > count )); then
        err "Número inválido."; return 1
    fi
    echo $((n - 1))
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
fp = ib.get("fingerprint", "chrome"); alpn = ib.get("alpn", ""); sni = ib.get("sni", "")
if net == "grpc":
    path = ib.get("serviceName") or host or "grpc"
if proto == "vmess":
    v = {"v": "2", "ps": c["name"], "add": addr, "port": str(ib["port"]),
         "id": c["uuid"], "aid": "0", "scy": "auto", "net": net,
         "type": "none", "host": host, "path": path,
         "tls": "tls" if sec == "tls" else "", "sni": addr if sec == "tls" else "",
         "fp": "chrome" if sec == "tls" else "", "allowInsecure": "1" if sec == "tls" else ""}
    print("vmess://" + base64.b64encode(json.dumps(v).encode()).decode())
elif proto in ("vless", "trojan"):
    q = f"type={net}&host={host}&path={path}"
    if proto == "vless":
        q = "encryption=" + (ib.get("vlessEncryption") or "none") + "&" + q
    if sec == "reality":
        dest = ib.get("realityDest", "www.microsoft.com:443")
        q += (f"&security=reality&sni={sni or dest.rsplit(':',1)[0]}"
              + (f"&fp={fp}" if fp and fp != "none" else "")
              + f"&pbk={ib.get('realityPublicKey','')}&sid={ib.get('realityShortId','')}")
        if alpn:
            q += f"&alpn={alpn}"
        _flow = ib.get("flow", "")
        if proto == "vless" and _flow and _flow != "none":
            q += f"&flow={_flow}"
        elif proto == "vless" and net == "tcp" and _flow != "none":
            q += "&flow=xtls-rprx-vision"
    elif sec == "tls":
        q += f"&security=tls&sni={sni or addr}" + (f"&fp={fp}" if fp and fp != "none" else "") + f"&allowInsecure={int(ib.get('allowInsecure', 1))}"
        if alpn:
            q += f"&alpn={alpn}"
        _flow = ib.get("flow", "")
        if proto == "vless" and _flow and _flow != "none":
            q += f"&flow={_flow}"
        elif proto == "vless" and net == "tcp" and _flow != "none":
            q += "&flow=xtls-rprx-vision"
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

show_link() {
    local pos; pos="$(pick_user)"
    [[ -z "$pos" ]] && { err "Usuario no encontrado."; return; }
    local idx j
    read -r idx j <<< "$pos"
    local uuid
    uuid="$(python3 -c "import json;d=json.load(open('$DATA_FILE'));print(d['inbounds'][$idx]['clients'][$j]['uuid'])")"
    print_user_link "$idx" "$uuid"
}

edit_uuid() {
    local pos; pos="$(pick_user)"
    [[ -z "$pos" ]] && { err "Usuario no encontrado."; return; }
    local idx j
    read -r idx j <<< "$pos"
    local actual nombre proto
    actual="$(python3 -c "import json;d=json.load(open('$DATA_FILE'));print(d['inbounds'][$idx]['clients'][$j]['uuid'])")"
    nombre="$(python3 -c "import json;d=json.load(open('$DATA_FILE'));print(d['inbounds'][$idx]['clients'][$j]['name'])")"
    proto="$(python3 -c "import json;d=json.load(open('$DATA_FILE'));print(d['inbounds'][$idx]['protocol'])")"
    echo "Usuario: $nombre ($proto)"
    echo "UUID actual: $actual"
    read -rp "UUID nuevo (vacío = generar uno nuevo): " nuevo
    [[ -z "$nuevo" ]] && nuevo="$(gen_uuid)"
    local validado
    validado="$(python3 - "$DATA_FILE" "$idx" "$j" "$nuevo" "$proto" <<'PYEOF'
import json, sys, uuid as uuidlib
f, i, j, nuevo, proto = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4].strip(), sys.argv[5]
if proto in ("vmess", "vless"):
    try:
        nuevo = str(uuidlib.UUID(nuevo))
    except Exception:
        sys.exit(2)
elif not nuevo:
    sys.exit(2)
data = json.load(open(f))
for a, ib in enumerate(data["inbounds"]):
    for b, c in enumerate(ib["clients"]):
        if (a, b) != (i, j) and c["uuid"].lower() == nuevo.lower():
            sys.exit(3)
print(nuevo)
PYEOF
)"
    if [[ -z "$validado" ]]; then
        err "UUID nuevo no válido o ya usado por otro usuario. No se cambió nada."
        return
    fi
    nuevo="$validado"
    cp "$DATA_FILE" "$DATA_FILE.bak-edit-uuid"
    python3 - "$DATA_FILE" "$idx" "$j" "$nuevo" <<'PYEOF'
import json, sys
f, i, j, nuevo = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
data = json.load(open(f))
data["inbounds"][i]["clients"][j]["uuid"] = nuevo
json.dump(data, open(f, "w"), indent=2)
PYEOF
    if ! apply_config; then
        cp "$DATA_FILE.bak-edit-uuid" "$DATA_FILE"
        err "La configuración no pasó la prueba. Se restauró el UUID anterior."
        apply_config >/dev/null 2>&1 || true
        return
    fi
    rm -f "$DATA_FILE.bak-edit-uuid"
    ok "UUID de $nombre cambiado. Días, GB y estado se conservaron."
    echo "UUID nuevo: $nuevo"
    print_user_link "$idx" "$nuevo"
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

telegram_send() {
    local token chat
    token="$(python3 -c "import json;print(json.load(open('$DATA_FILE')).get('telegram',{}).get('token',''))" 2>/dev/null)"
    chat="$(python3 -c "import json;print(json.load(open('$DATA_FILE')).get('telegram',{}).get('chatId',''))" 2>/dev/null)"
    [[ -z "$token" || -z "$chat" ]] && return 0
    curl -s -X POST "https://api.telegram.org/bot$token/sendMessage"         -d chat_id="$chat" --data-urlencode text="$1" >/dev/null 2>&1 || true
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
ExecCondition=/usr/bin/test ! -f $BASE_DIR/panel_mode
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
    if [[ -f "$BASE_DIR/panel_mode" ]]; then
        systemctl enable xraypro-expire.timer >/dev/null 2>&1
        systemctl disable xray xraypro-check >/dev/null 2>&1 || true
    else
        systemctl enable xray xraypro-check xraypro-expire.timer >/dev/null 2>&1
    fi
}

submenu_servicio() {
    while true; do
        render_submenu cyan "SERVICIO" \
            "1) Estado del servicio" \
            "2) Reiniciar servicios" \
            "3) Actualizar núcleo Xray"
        read -rp "Elige: " op
        case "$op" in
            1) svc_status ;;
            2) if panel_mode_on; then systemctl restart x-ui; ok "Modo panel: TX-UI reiniciado (el chequeo lo responde el panel)."; else systemctl restart xray xraypro-check; ok "Servicios reiniciados."; fi ;;
            3) update_xray ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
    done
}

submenu_inbounds() {
    while true; do
        render_submenu yellow "INBOUNDS" \
            "1) Crear inbound" \
            "2) Listar inbounds" \
            "3) Borrar inbound" \
            "4) Inbounds predefinidos" \
            "5) Editar opciones (fingerprint/ALPN/SNI...)"
        read -rp "Elige: " op
        case "$op" in
            1) create_inbound ;; 2) list_inbounds ;; 3) delete_inbound ;;
            4) submenu_predefinidos ;; 5) edit_inbound_options ;;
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
            "7) Ver enlace de conexión" \
            "8) Editar / cambiar UUID de un usuario"
        read -rp "Elige: " op
        case "$op" in
            1) add_user ;; 2) list_users ;; 3) renew_user ;;
            4) change_gb ;; 5) toggle_user ;; 6) delete_user ;;
            7) show_link ;; 8) edit_uuid ;;
            0) break ;; *) err "Opción no válida." ;;
        esac
    done
}

# ---------- CheckUser SSH (CHECK USER APKS, lógica VPS-SV) ----------

checkuser_cfg_get() {  # clave
    python3 -c "import json;d=json.load(open('$DATA_FILE'));print(d.get('ssh',{}).get('checkuser',{}).get('$1',''))"
}

checkuser_start() {  # modo puerto formato
    local modo="$1" puerto="$2" formato="${3:-1}"
    python3 - "$DATA_FILE" "$modo" "$puerto" "$formato" <<'PY'
import json, sys
f, modo, puerto, formato = sys.argv[1:5]
data = json.load(open(f))
data.setdefault("ssh", {})["checkuser"] = {"mode": modo, "port": int(puerto), "formato": formato, "enabled": True}
json.dump(data, open(f, "w"), indent=2)
PY
    write_checkuser_server
    cat > /etc/systemd/system/xraypro-checkuser.service <<EOF
[Unit]
Description=XRAYPRO CheckUser SSH
After=network.target

[Service]
User=root
ExecStart=/usr/bin/python3 $BASE_DIR/checkuser_server.py $puerto $DATA_FILE $modo $formato
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable xraypro-checkuser >/dev/null 2>&1
    systemctl restart xraypro-checkuser 2>/dev/null || true
    ssh_fw_open "$puerto" tcp
    ok "CheckUser ($modo) activado."
    echo "URL: http://$(server_address):$puerto/checkUser"
    echo "Onlines: http://$(server_address):$puerto/online"
}

checkuser_stop() {
    systemctl stop xraypro-checkuser 2>/dev/null
    python3 - "$DATA_FILE" <<'PY'
import json, sys
f = sys.argv[1]; data = json.load(open(f))
data.setdefault("ssh", {}).setdefault("checkuser", {})["enabled"] = False
json.dump(data, open(f, "w"), indent=2)
PY
    ok "CheckUser desactivado."
}

checkuser_toggle() {  # basico|plus
    local modo="$1"
    local activo_modo; activo_modo="$(checkuser_cfg_get mode)"
    if systemctl is-active --quiet xraypro-checkuser 2>/dev/null && [[ "$activo_modo" == "$modo" ]]; then
        echo "Desactivando CheckUser ($modo)..."
        checkuser_stop
        return
    fi
    echo "Activando CheckUser ($modo)..."
    read -rp "¿Qué puerto deseas utilizar? [8888]: " puerto
    puerto="${puerto:-8888}"
    if ss -ltn 2>/dev/null | grep -q ":$puerto "; then
        err "El puerto $puerto ya está en uso. Elige otro."
        return
    fi
    local formato="1"
    if [[ "$modo" == "basico" ]]; then
        echo "Selecciona tipo de formato:"
        echo "  1) FORMATO YYYY/MM/DD (más común)"
        echo "  2) FORMATO DD/MM/YYYY"
        read -rp "Opción [1]: " formato; formato="${formato:-1}"
    fi
    checkuser_start "$modo" "$puerto" "$formato"
}

checkuser_menu() {
    while true; do
        local est modo_act puerto_act
        est="$(systemctl is-active xraypro-checkuser 2>/dev/null)"
        modo_act="$(checkuser_cfg_get mode)"
        puerto_act="$(checkuser_cfg_get port)"
        local m_bas="○ apagado" m_plus="○ apagado"
        if [[ "$est" == "active" && "$modo_act" == "basico" ]]; then m_bas="● activo"; fi
        if [[ "$est" == "active" && "$modo_act" == "plus" ]]; then m_plus="● activo"; fi
        python3 - "$m_bas" "$m_plus" "$puerto_act" <<'PY'
import sys
m_bas, m_plus, puerto = sys.argv[1:4]
CYAN = "\033[0;36m"; GREEN = "\033[0;32m"; RED = "\033[0;31m"
BOLD = "\033[1m"; OFF = "\033[0m"; WHITE = "\033[1;37m"
def marca(m):
    return f"{GREEN}{m}{OFF}" if m.startswith("●") else f"{RED}{m}{OFF}"
print()
print(f"{CYAN}╭─{BOLD} CHECK USER APKS {OFF}{CYAN}" + "─" * 46 + f"{OFF}")
print(f"{CYAN}│{OFF}  {WHITE}1) Activar CheckUser (BÁSICO){OFF}   {marca(m_bas)}")
print(f"{CYAN}│{OFF}  {WHITE}2) Activar CheckUser (PLUS){OFF}     {marca(m_plus)}")
print(f"{CYAN}│{OFF}  {WHITE}3) Ver URL y onlines{OFF}")
if puerto:
    print(f"{CYAN}│{OFF}  {WHITE}Puerto actual: {puerto}{OFF}")
print(f"{CYAN}╰" + "─" * 53 + f"{OFF}")
print(f"  {WHITE}0) Volver{OFF}")
PY
        read -rp "¿Qué deseas realizar? " op
        case "$op" in
            1) checkuser_toggle basico ;;
            2) checkuser_toggle plus ;;
            3)
                local p; p="$(checkuser_cfg_get port)"
                if [[ -n "$p" ]]; then
                    render_card cyan "CHECKUSER SSH" \
                        "CheckUser: http://$(server_address):$p/checkUser" \
                        "Onlines:   http://$(server_address):$p/online" \
                        "Modo:      $(checkuser_cfg_get mode)" \
                        "Conectados ahora:" \
                        "$(curl -s --max-time 3 "http://127.0.0.1:$p/online" || echo "(sin respuesta)")"
                else
                    warn "CheckUser aún no está configurado."
                fi
                ;;
            0) break ;;
            *) err "Opción no válida." ;;
        esac
        pause
    done
}

show_version() {
    local remota estado
    remota="$(curl -s --max-time 5 "$REPO_RAW/xraypro.sh" | grep -m1 'XRAYPRO_VERSION=' | cut -d'"' -f2)"
    if [[ -n "$remota" ]]; then
        if [[ "$remota" != "$XRAYPRO_VERSION" ]]; then
            estado="Hay una versión nueva. Actualiza con la opción 7."
        else
            estado="Estás en la versión más reciente."
        fi
        render_card cyan "VERSIÓN DE XRAYPRO" \
            "Instalada:    $XRAYPRO_VERSION" \
            "Repositorio:  $remota" \
            "$estado"
    else
        render_card cyan "VERSIÓN DE XRAYPRO" \
            "Instalada:    $XRAYPRO_VERSION" \
            "(No se pudo consultar el repositorio.)"
    fi
}

# ---------- entrada ----------
case "${1:-}" in
    expire-now) init_data; expire_now ;;
    refresh-services)
        init_data; write_check_server; write_bot; write_checkuser_server
        if [[ -f "$BASE_DIR/panel_mode" ]]; then
            systemctl stop xraypro-check 2>/dev/null || true
            systemctl restart xraypro-bot 2>/dev/null || true
        else
            systemctl restart xraypro-check xraypro-bot 2>/dev/null || true
        fi
        systemctl restart xraypro-checkuser 2>/dev/null || true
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
