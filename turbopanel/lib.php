<?php
// TURBO PANEL v6 — panel propio para XRAYPRO / TURBO-VPN. Sin ionCube, sin licencia, sin llamadas externas.
declare(strict_types=1);

function tp_db(): PDO {
    static $pdo = null;
    if ($pdo) return $pdo;
    $path = getenv('TURBOPANEL_DB') ?: __DIR__ . '/data/turbopanel.sqlite';
    @mkdir(dirname($path), 0775, true);
    $pdo = new PDO('sqlite:' . $path);
    $pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
    $pdo->setAttribute(PDO::ATTR_DEFAULT_FETCH_MODE, PDO::FETCH_ASSOC);
    $pdo->exec("CREATE TABLE IF NOT EXISTS admins(id INTEGER PRIMARY KEY AUTOINCREMENT, username TEXT UNIQUE NOT NULL, pass_hash TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'active', created_at TEXT DEFAULT CURRENT_TIMESTAMP)");
    $pdo->exec("CREATE TABLE IF NOT EXISTS users(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL DEFAULT 'uuid', username TEXT UNIQUE NOT NULL, password TEXT DEFAULT '', uuid TEXT DEFAULT '', end_date TEXT DEFAULT '', gb_limit INTEGER DEFAULT 0, status TEXT NOT NULL DEFAULT 'active', created_at TEXT DEFAULT CURRENT_TIMESTAMP)");
    // Migraciones v2 (equivalentes funcionales a las pantallas de XPanel)
    $cols = [];
    foreach ($pdo->query("PRAGMA table_info(users)") as $c) $cols[$c['name']] = true;
    foreach ([
        'email'=>"TEXT DEFAULT ''", 'phone'=>"TEXT DEFAULT ''", 'description'=>"TEXT DEFAULT ''",
        'limit_conn'=>"INTEGER DEFAULT 1", 'traffic_used'=>"REAL DEFAULT 0",
        'protocol'=>"TEXT DEFAULT 'vless'", 'port'=>"INTEGER DEFAULT 0",
        'start_on_connect'=>"INTEGER DEFAULT 0", 'valid_days'=>"INTEGER DEFAULT 0",
        'last_connect'=>"TEXT DEFAULT ''",
    ] as $name => $def) if (!isset($cols[$name])) $pdo->exec("ALTER TABLE users ADD COLUMN $name $def");
    $acols = [];
    foreach ($pdo->query("PRAGMA table_info(admins)") as $c) $acols[$c['name']] = true;
    if (!isset($acols['status'])) $pdo->exec("ALTER TABLE admins ADD COLUMN status TEXT NOT NULL DEFAULT 'active'");
    $pdo->exec("CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT DEFAULT '')");
    $pdo->exec("CREATE TABLE IF NOT EXISTS api_tokens(id INTEGER PRIMARY KEY AUTOINCREMENT, token TEXT UNIQUE NOT NULL, description TEXT DEFAULT '', allowed_ips TEXT DEFAULT '', created_at TEXT DEFAULT CURRENT_TIMESTAMP)");
    $pdo->exec("CREATE TABLE IF NOT EXISTS blocked_ips(id INTEGER PRIMARY KEY AUTOINCREMENT, ip TEXT UNIQUE NOT NULL, note TEXT DEFAULT '', created_at TEXT DEFAULT CURRENT_TIMESTAMP)");
    $pdo->exec("CREATE TABLE IF NOT EXISTS ip_adapters(id INTEGER PRIMARY KEY AUTOINCREMENT, domain TEXT DEFAULT '', ip TEXT DEFAULT '', status TEXT DEFAULT 'active', note TEXT DEFAULT '')");
    $pdo->exec("CREATE TABLE IF NOT EXISTS inbounds(id INTEGER PRIMARY KEY AUTOINCREMENT, tag TEXT UNIQUE NOT NULL, protocol TEXT NOT NULL DEFAULT 'vless', port INTEGER NOT NULL, network TEXT DEFAULT 'xhttp', security TEXT DEFAULT 'none', host TEXT DEFAULT '', path TEXT DEFAULT '/', mode TEXT DEFAULT 'packet-up', padding TEXT DEFAULT '', method TEXT DEFAULT '2022-blake3-aes-128-gcm', server_password TEXT DEFAULT '', reality_dest TEXT DEFAULT 'www.microsoft.com:443', reality_private TEXT DEFAULT '', reality_public TEXT DEFAULT '', reality_short TEXT DEFAULT '', fingerprint TEXT DEFAULT 'chrome', alpn TEXT DEFAULT '', sni TEXT DEFAULT '', service_name TEXT DEFAULT '', flow TEXT DEFAULT '', allow_insecure INTEGER DEFAULT 1, sniffing INTEGER DEFAULT 0, tls_min TEXT DEFAULT '', tls_max TEXT DEFAULT '', status TEXT NOT NULL DEFAULT 'active', created_at TEXT DEFAULT CURRENT_TIMESTAMP)");
    $icols=[]; foreach ($pdo->query("PRAGMA table_info(inbounds)") as $c) $icols[$c['name']]=true;
    foreach (['fingerprint'=>"TEXT DEFAULT 'chrome'",'alpn'=>"TEXT DEFAULT ''",'sni'=>"TEXT DEFAULT ''",'service_name'=>"TEXT DEFAULT ''",'flow'=>"TEXT DEFAULT ''",'allow_insecure'=>"INTEGER DEFAULT 1",'sniffing'=>"INTEGER DEFAULT 1",'tls_min'=>"TEXT DEFAULT ''",'tls_max'=>"TEXT DEFAULT ''",
      // v6: campos estilo 3x-ui (Basics/Stream/Security/Sniffing)
      'listen'=>"TEXT DEFAULT ''",'share_addr'=>"TEXT DEFAULT ''",'total_gb'=>"INTEGER DEFAULT 0",'traffic_reset'=>"TEXT DEFAULT 'never'",
      'ws_heartbeat'=>"INTEGER DEFAULT 0",'ws_headers'=>"TEXT DEFAULT ''",'accept_proxy'=>"INTEGER DEFAULT 0",
      'cert_source'=>"TEXT DEFAULT 'self'",'cert_file'=>"TEXT DEFAULT ''",'key_file'=>"TEXT DEFAULT ''",
      'cipher_suites'=>"TEXT DEFAULT ''",'curve_prefs'=>"TEXT DEFAULT ''",'reject_unknown_sni'=>"INTEGER DEFAULT 0",'ocsp_stapling'=>"INTEGER DEFAULT 0",
      'sniff_dest'=>"TEXT DEFAULT 'http,tls,quic'",'sniff_metadata'=>"INTEGER DEFAULT 0",'sniff_route'=>"INTEGER DEFAULT 0",
      'sniff_excluded_ip'=>"TEXT DEFAULT ''",'sniff_excluded_domain'=>"TEXT DEFAULT ''"] as $n=>$d) if(!isset($icols[$n])) $pdo->exec("ALTER TABLE inbounds ADD COLUMN $n $d");
    if (!isset($cols['inbound_id'])) $pdo->exec("ALTER TABLE users ADD COLUMN inbound_id INTEGER DEFAULT 0");
    if (!isset($cols['last_bytes'])) $pdo->exec("ALTER TABLE users ADD COLUMN last_bytes INTEGER DEFAULT 0");
    $pdo->exec("CREATE TABLE IF NOT EXISTS action_queue(id INTEGER PRIMARY KEY AUTOINCREMENT, action TEXT NOT NULL, param TEXT DEFAULT '', done INTEGER DEFAULT 0, created_at TEXT DEFAULT CURRENT_TIMESTAMP)");
    return $pdo;
}
function tp_setting(string $k, string $def = ''): string {
    $st = tp_db()->prepare("SELECT value FROM settings WHERE key=?"); $st->execute([$k]);
    $r = $st->fetch(); return $r ? (string)$r['value'] : $def;
}
function tp_set_setting(string $k, string $v): void {
    tp_db()->prepare("INSERT INTO settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value")->execute([$k, $v]);
}
function tp_days_left(?string $end, string $status): int {
    if ($status !== 'active') return 0;
    if (!$end) return 3650;
    $today = new DateTimeImmutable('today');
    $exp = DateTimeImmutable::createFromFormat('Y-m-d', $end);
    if (!$exp) return 0;
    $diff = (int)$today->diff($exp)->format('%r%a');
    return $diff >= 0 ? $diff : 0;
}
function tp_user_state(array $u): string {
    if (($u['status'] ?? '') !== 'active') return 'desactivado';
    if (!empty($u['gb_limit']) && (float)($u['traffic_used'] ?? 0) >= (float)$u['gb_limit']) return 'tráfico agotado';
    return tp_days_left($u['end_date'] ?: null, 'active') > 0 ? 'activo' : 'vencido';
}
function tp_checkuser(string $uuid): array {
    $uuid = trim(strtolower($uuid));
    if ($uuid === '') return ['days' => 0, 'found' => false, 'status' => 'not_found'];
    $st = tp_db()->prepare("SELECT * FROM users WHERE lower(uuid)=? LIMIT 1");
    $st->execute([$uuid]);
    $row = $st->fetch();
    if (!$row) return ['days' => 0, 'found' => false, 'status' => 'not_found'];
    $state = tp_user_state($row);
    if ($state !== 'activo') return ['days' => 0, 'found' => true, 'status' => $state === 'desactivado' ? 'disabled' : 'expired'];
    return ['days' => tp_days_left($row['end_date'] ?: null, $row['status']), 'found' => true, 'status' => 'active'];
}
function tp_e($v): string { return htmlspecialchars((string)$v, ENT_QUOTES, 'UTF-8'); }
function tp_valid_uuid(string $u): bool {
    return (bool)preg_match('/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i', trim($u));
}
function tp_uuid_taken(string $u, int $exceptId = 0): bool {
    $st = tp_db()->prepare("SELECT COUNT(*) c FROM users WHERE lower(uuid)=? AND id<>?");
    $st->execute([strtolower(trim($u)), $exceptId]);
    return (int)$st->fetch()['c'] > 0;
}
function tp_uuid(): string {
    $d = random_bytes(16); $d[6] = chr((ord($d[6]) & 0x0f) | 0x40); $d[8] = chr((ord($d[8]) & 0x3f) | 0x80);
    return vsprintf('%s%s-%s-%s-%s-%s%s%s', str_split(bin2hex($d), 4));
}
function tp_server_stats(): array {
    $load = function_exists('sys_getloadavg') ? sys_getloadavg() : [0,0,0];
    $mem = ['total'=>0,'used'=>0];
    if (is_readable('/proc/meminfo')) {
        $m = file_get_contents('/proc/meminfo');
        if (preg_match('/MemTotal:\s+(\d+)/', $m, $a)) $mem['total'] = (int)$a[1];
        if (preg_match('/MemAvailable:\s+(\d+)/', $m, $a)) $mem['used'] = $mem['total'] - (int)$a[1];
    }
    $diskTotal = @disk_total_space('/') ?: 0; $diskFree = @disk_free_space('/') ?: 0;
    $cpu = 0;
    if (is_readable('/proc/stat')) {
        $line = strtok(file_get_contents('/proc/stat'), "\n");
        $p = preg_split('/\s+/', trim($line)); array_shift($p);
        $total = array_sum(array_map('intval', $p)); $idle = (int)($p[3] ?? 0);
        $cpu = $total > 0 ? round(100 * (1 - $idle / $total), 1) : 0;
    }
    $up = is_readable('/proc/uptime') ? (int)floatval(file_get_contents('/proc/uptime')) : 0;
    return ['load'=>$load, 'mem'=>$mem, 'disk_total'=>$diskTotal, 'disk_used'=>$diskTotal-$diskFree, 'cpu'=>$cpu, 'uptime'=>$up,
            'hostname'=>gethostname() ?: '', 'php'=>PHP_VERSION];
}
function tp_online_ssh(): array {
    $out = [];
    $who = @shell_exec('who 2>/dev/null') ?: '';
    foreach (preg_split('/\n/', trim($who)) as $line) {
        if (!$line) continue;
        $p = preg_split('/\s+/', trim($line));
        $out[] = ['username'=>$p[0] ?? '', 'tty'=>$p[1] ?? '', 'since'=>trim(($p[2] ?? '') . ' ' . ($p[3] ?? '')), 'ip'=>trim($p[4] ?? '', '()')];
    }
    return $out;
}
function tp_queue(string $action, string $param = ''): void {
    tp_db()->prepare("INSERT INTO action_queue(action,param) VALUES(?,?)")->execute([$action, $param]);
}

function tp_sync_queue(): void { tp_queue('sync_xray'); tp_queue('sync_singbox'); } // apply-xray.php + apply-singbox.php (cron root ≤1 min)

function tp_port_conflict(int $port, int $exceptId = 0): string {
    // Choque con servicios del sistema/script (ej. WebSocket SSH en el 80 de la 5.55):
    // xray run -test NO abre puertos, así que sin esto el inbound se guarda, Xray no
    // puede escuchar y el cliente cae en el otro servicio (closed pipe, sin ping).
    $names = ['ws'=>'WebSocket SSH','wss'=>'WebSocket+SSL','openssh'=>'OpenSSH','dropbear'=>'Dropbear',
              'stunnel'=>'Stunnel SSL','bhttp'=>'BHTTP','hcr'=>'HCR','squid'=>'Squid','sslh'=>'SSLH'];
    $data = @json_decode((string)@file_get_contents(getenv('TP_USERS_JSON') ?: '/etc/xraypro/users.json'), true);
    if (is_array($data)) {
        foreach (($data['ssh']['services'] ?? []) as $k => $svc) {
            if (in_array($k, ['slowdns','openvpn','udpcustom','hysteria','udpgw','tuic'], true)) continue; // UDP no choca con TCP
            $ports = array_map('intval', (array)($svc['ports'] ?? [$svc['port'] ?? 0]));
            if (in_array($port, $ports, true) && !empty($svc['enable'] ?? $svc['enabled'] ?? true))
                return 'el puerto ' . $port . ' ya lo usa ' . ($names[$k] ?? $k) . ' del script';
        }
        foreach (($data['inbounds'] ?? []) as $ib) {
            if (($ib['source'] ?? '') !== 'turbopanel' && (int)($ib['port'] ?? 0) === $port && !empty($ib['enable'] ?? true))
                return 'el puerto ' . $port . ' ya lo usa un inbound del script (' . ($ib['tag'] ?? '') . ')';
        }
    }
    $out = (string)@shell_exec('ss -tlnp 2>/dev/null');
    foreach (explode("\n", $out) as $line) {
        if (!preg_match('/[:.]' . $port . '\\s/', $line)) continue;
        if (preg_match('/users:\(\("([^"]+)"/', $line, $m)) {
            if ($m[1] === 'xray') {
                // Xray ya escucha ahí: solo vale si es este mismo inbound al editarlo.
                if ($exceptId > 0) {
                    $st = tp_db()->prepare("SELECT COUNT(*) c FROM inbounds WHERE id=? AND port=?");
                    $st->execute([$exceptId, $port]);
                    if ((int)$st->fetch()['c'] > 0) return '';
                }
                return 'el puerto ' . $port . ' ya lo escucha Xray (otro inbound)';
            }
            $who = $m[1] === 'python3' ? 'WebSocket SSH (python)' : $m[1];
            return 'el puerto ' . $port . ' ya lo escucha ' . $who;
        }
        return 'el puerto ' . $port . ' ya está en escucha en el servidor';
    }
    return '';
}
function tp_free_port_hint(): int {
    foreach ([2052, 2082, 2086, 2095, 8881, 2053] as $p) if (tp_port_conflict($p) === '') return $p;
    return 2052;
}

function tp_inbounds(): array { return tp_db()->query("SELECT * FROM inbounds ORDER BY id")->fetchAll(); }
function tp_user_password(array $u): string {
    // Contraseña por usuario para TUIC/Hysteria2: se genera una vez y queda en la BD.
    if (!empty($u['password'])) return $u['password'];
    $pass = bin2hex(random_bytes(8));
    try { tp_db()->prepare("UPDATE users SET password=? WHERE id=?")->execute([$pass, $u['id']]); } catch (Throwable $e) {}
    return $pass;
}
function tp_link_alpn(array $ib): string {
    $a = array_values(array_filter(array_map('trim', explode(',', $ib['alpn'] ?? ''))));
    if (in_array($ib['network'] ?? '', ['ws','httpupgrade'], true) && $a && !in_array('http/1.1', $a, true)) $a[] = 'http/1.1';
    return implode(',', $a);
}
function tp_user_link(array $u, ?array $ib, string $addr): string {
    $proto0 = $ib['protocol'] ?? ($u['protocol'] ?? 'vless');
    if ($proto0 === 'tuic' || $proto0 === 'hysteria2') {
        $port = $ib ? (int)$ib['port'] : (int)($u['port'] ?: 443);
        $sni = $ib ? (($ib['sni'] ?? '') ?: (($ib['host'] ?? '') ?: $addr)) : $addr;
        $pass = rawurlencode(tp_user_password($u)); $name = rawurlencode($u['username']);
        if ($proto0 === 'tuic')
            return "tuic://{$u['uuid']}:$pass@$addr:$port?sni=" . urlencode($sni)
                 . "&congestion_control=bbr&udp_relay_mode=native&alpn=h3&allow_insecure=1#$name";
        return "hysteria2://$pass@$addr:$port/?insecure=1&sni=" . urlencode($sni) . "#$name";
    }
    if (!$ib) return ($u['protocol'] ?? 'vless') . '://' . $u['uuid'] . '@' . $addr . ':' . ($u['port'] ?: 443) . '#' . $u['username'];
    $proto = $ib['protocol']; $net = $ib['network']; $sec = $ib['security'];
    if (!empty($ib['share_addr'])) $addr = $ib['share_addr']; // estrategia de dirección compartida
    $host = $ib['host']; $path = $net === 'grpc' ? (($ib['service_name'] ?? '') ?: 'grpc') : ($ib['path'] ?: '/'); $name = rawurlencode($u['username']);
    if ($proto === 'vmess') {
        $v = ['v'=>'2','ps'=>$u['username'],'add'=>$addr,'port'=>(string)$ib['port'],'id'=>$u['uuid'],'aid'=>'0',
              'scy'=>'auto','net'=>$net,'type'=>'none','host'=>$host,'path'=>$path,
              'tls'=>$sec==='tls'?'tls':'','sni'=>$sec==='tls'?(($ib['sni']??'')?:($host?:$addr)):'','fp'=>$sec==='tls'?(($ib['fingerprint']??'chrome')==='none'?'':($ib['fingerprint']??'chrome')):'',
              'alpn'=>$sec==='tls'?tp_link_alpn($ib):'','allowInsecure'=>$sec==='tls'?(string)(int)($ib['allow_insecure']??1):''];
        return 'vmess://' . base64_encode(json_encode($v));
    }
    if ($proto === 'shadowsocks') {
        $ui = rtrim(strtr(base64_encode(($ib['method'] ?: '2022-blake3-aes-128-gcm') . ':' . $ib['server_password'] . ':' . $u['uuid']), '+/', '-_'), '=');
        return "ss://$ui@$addr:{$ib['port']}#$name";
    }
    $q = ($proto === 'vless' ? 'encryption=none&' : '') . "type=$net&host=" . urlencode($host);
    if ($net === 'grpc') $q .= '&serviceName=' . urlencode($path); // v2rayNG espera serviceName, no path
    else $q .= '&path=' . urlencode($path);
    if ($net === 'xhttp') $q .= '&mode=' . urlencode($ib['mode'] ?: 'packet-up');
    $fp = $ib['fingerprint'] ?? 'chrome'; $alpn = $ib['alpn'] ?? '';
    if ($sec === 'reality') {
        $sni = ($ib['sni'] ?? '') ?: explode(':', $ib['reality_dest'] ?: 'www.microsoft.com:443')[0];
        $q .= "&security=reality&sni=" . urlencode($sni) . ($fp !== 'none' && $fp !== '' ? "&fp=$fp" : '') . "&pbk={$ib['reality_public']}&sid={$ib['reality_short']}";
        $flow = ($ib['flow'] ?? '') ?: (($proto === 'vless' && $net === 'tcp') ? 'xtls-rprx-vision' : '');
        if ($flow !== '') $q .= '&flow=' . urlencode($flow);
    } elseif ($sec === 'tls') {
        $q .= "&security=tls&sni=" . urlencode(($ib['sni'] ?? '') ?: ($host ?: $addr)) . ($fp !== 'none' && $fp !== '' ? "&fp=$fp" : '') . '&allowInsecure=' . (int)($ib['allow_insecure'] ?? 1);
        $alpn = tp_link_alpn($ib); if ($alpn !== '') $q .= '&alpn=' . urlencode($alpn);
        $flow = $ib['flow'] ?? ''; if ($flow !== '') $q .= '&flow=' . urlencode($flow);
    }
    return "$proto://{$u['uuid']}@$addr:{$ib['port']}?$q#$name";
}
