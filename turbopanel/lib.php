<?php
// TURBO PANEL v3 — panel propio para XRAYPRO / TURBO-VPN. Sin ionCube, sin licencia, sin llamadas externas.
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
    $pdo->exec("CREATE TABLE IF NOT EXISTS inbounds(id INTEGER PRIMARY KEY AUTOINCREMENT, tag TEXT UNIQUE NOT NULL, protocol TEXT NOT NULL DEFAULT 'vless', port INTEGER NOT NULL, network TEXT DEFAULT 'xhttp', security TEXT DEFAULT 'none', host TEXT DEFAULT '', path TEXT DEFAULT '/', mode TEXT DEFAULT 'packet-up', padding TEXT DEFAULT '', method TEXT DEFAULT '2022-blake3-aes-128-gcm', server_password TEXT DEFAULT '', reality_dest TEXT DEFAULT 'www.microsoft.com:443', reality_private TEXT DEFAULT '', reality_public TEXT DEFAULT '', reality_short TEXT DEFAULT '', vless_decryption TEXT DEFAULT '', vless_encryption TEXT DEFAULT '', status TEXT NOT NULL DEFAULT 'active', created_at TEXT DEFAULT CURRENT_TIMESTAMP)");
    $icols = [];
    foreach ($pdo->query("PRAGMA table_info(inbounds)") as $c) $icols[$c['name']] = true;
    foreach (['vless_decryption', 'vless_encryption'] as $name)
        if (!isset($icols[$name])) $pdo->exec("ALTER TABLE inbounds ADD COLUMN $name TEXT DEFAULT ''");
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
    if ($uuid === '') return ['days' => 0];
    $st = tp_db()->prepare("SELECT * FROM users WHERE lower(uuid)=? LIMIT 1");
    $st->execute([$uuid]);
    $row = $st->fetch();
    if (!$row || tp_user_state($row) !== 'activo') return ['days' => 0];
    return ['days' => tp_days_left($row['end_date'] ?: null, $row['status'])];
}
function tp_e($v): string { return htmlspecialchars((string)$v, ENT_QUOTES, 'UTF-8'); }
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

function tp_sync_queue(): void { tp_queue('sync_xray'); } // lo aplica apply-xray.php (cron root ≤1 min)
// Par X25519 corto (74 caracteres) para VLESS sin TLS, igual que el script:
// sin él, el VLESS sin TLS conecta pero no da internet en las apps nuevas.
// Devuelve [decryption, encryption] o null si el binario no soporta vlessenc.
function tp_vlessenc_pair(): ?array {
    $bin = getenv('TP_XRAY_BIN') ?: (trim((string)@shell_exec('command -v xray 2>/dev/null')) ?: '/usr/local/bin/xray');
    $out = (string)@shell_exec(escapeshellarg($bin) . ' vlessenc 2>/dev/null');
    if (preg_match('/"decryption":\s*"([^"]+)"\s*\n\s*"encryption":\s*"([^"]+)"/', $out, $m))
        return [$m[1], $m[2]]; // primer par = X25519 corto; el ML-KEM-768 es el largo
    return null;
}
// Genera y guarda el par si el inbound es VLESS sin TLS y aún no lo tiene.
function tp_ensure_vlessenc(array $ib): array {
    if (($ib['protocol'] ?? '') === 'vless' && ($ib['security'] ?? '') === 'none'
        && empty($ib['vless_decryption']) && ($pair = tp_vlessenc_pair())) {
        tp_db()->prepare("UPDATE inbounds SET vless_decryption=?, vless_encryption=? WHERE id=?")
            ->execute([$pair[0], $pair[1], $ib['id']]);
        $ib['vless_decryption'] = $pair[0]; $ib['vless_encryption'] = $pair[1];
    }
    return $ib;
}
function tp_inbounds(): array { return tp_db()->query("SELECT * FROM inbounds ORDER BY id")->fetchAll(); }
function tp_user_link(array $u, ?array $ib, string $addr): string {
    if (!$ib) return ($u['protocol'] ?? 'vless') . '://' . $u['uuid'] . '@' . $addr . ':' . ($u['port'] ?: 443) . '#' . $u['username'];
    $proto = $ib['protocol']; $net = $ib['network']; $sec = $ib['security'];
    $host = $ib['host']; $path = $ib['path'] ?: '/'; $name = rawurlencode($u['username']);
    if ($proto === 'vmess') {
        $v = ['v'=>'2','ps'=>$u['username'],'add'=>$addr,'port'=>(string)$ib['port'],'id'=>$u['uuid'],'aid'=>'0',
              'scy'=>'auto','net'=>$net,'type'=>'none','host'=>$host,'path'=>$path,
              'tls'=>$sec==='tls'?'tls':'','sni'=>$sec==='tls'?$addr:'','fp'=>$sec==='tls'?'chrome':'',
              'allowInsecure'=>$sec==='tls'?'1':''];
        return 'vmess://' . base64_encode(json_encode($v));
    }
    if ($proto === 'shadowsocks') {
        $ui = rtrim(strtr(base64_encode(($ib['method'] ?: '2022-blake3-aes-128-gcm') . ':' . $ib['server_password'] . ':' . $u['uuid']), '+/', '-_'), '=');
        return "ss://$ui@$addr:{$ib['port']}#$name";
    }
    $enc = ($proto === 'vless' && $sec === 'none' && !empty($ib['vless_encryption']))
        ? $ib['vless_encryption'] : 'none';
    $q = ($proto === 'vless' ? "encryption=$enc&" : '') . "type=$net&host=" . urlencode($host) . '&path=' . urlencode($path);
    if ($sec === 'reality') {
        $sni = explode(':', $ib['reality_dest'] ?: 'www.microsoft.com:443')[0];
        $q .= "&security=reality&sni=$sni&fp=chrome&pbk={$ib['reality_public']}&sid={$ib['reality_short']}";
        if ($proto === 'vless' && $net === 'tcp') $q .= '&flow=xtls-rprx-vision';
    } elseif ($sec === 'tls') $q .= "&security=tls&sni=$addr&fp=chrome&allowInsecure=1";
    return "$proto://{$u['uuid']}@$addr:{$ib['port']}?$q#$name";
}
