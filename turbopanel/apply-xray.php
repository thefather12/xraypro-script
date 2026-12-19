<?php
// TURBO PANEL v3 — Aplica inbounds y usuarios del panel a Xray. Solo CLI, cron de root cada 1 min.
// Fusiona los inbounds del panel en /etc/xraypro/users.json (fuente del script, marcados
// source=turbopanel; los del script no se tocan), regenera config, valida con xray run -test,
// revierte si falla y reinicia Xray. Corta vencidos y tráfico agotado. El panel web no tiene sudo.
if (php_sapi_name() !== 'cli') { http_response_code(403); exit; }
require __DIR__ . '/lib.php';

$USERS_JSON = getenv('TP_USERS_JSON') ?: '/etc/xraypro/users.json';
$XRAY_CONF  = getenv('TP_XRAY_CONF') ?: '/usr/local/etc/xray/config.json';
$CERT_DIR   = getenv('TP_CERT_DIR') ?: '/etc/xraypro/certs';
$XRAY_BIN   = getenv('TP_XRAY_BIN') ?: (trim((string)shell_exec('command -v xray 2>/dev/null')) ?: '/usr/local/bin/xray');
$NO_RESTART = getenv('TP_NO_RESTART') === '1';
$db = tp_db();

// --- Tráfico real desde la API de stats de Xray (delta acumulado en traffic_used GB) ---
function tp_sync_traffic(PDO $db, string $bin): void {
    $out = @shell_exec(escapeshellarg($bin) . ' api statsquery --server=127.0.0.1:10085 2>/dev/null');
    if (!$out) return;
    $j = json_decode($out, true); if (!is_array($j)) return;
    $tot = [];
    foreach ($j['stat'] ?? [] as $s) {
        if (preg_match('/^user>>>(.+)>>>traffic>>>(uplink|downlink)$/', $s['name'] ?? '', $m))
            $tot[$m[1]] = ($tot[$m[1]] ?? 0) + (int)($s['value'] ?? 0);
    }
    foreach ($tot as $name => $bytes) {
        $st = $db->prepare("SELECT id,last_bytes FROM users WHERE username=? AND kind='uuid'");
        $st->execute([$name]); $u = $st->fetch(); if (!$u) continue;
        $last = (int)($u['last_bytes'] ?? 0);
        $delta = $bytes >= $last ? $bytes - $last : $bytes; // reinicio de Xray: contador desde 0
        if ($delta > 0) $db->prepare("UPDATE users SET traffic_used=traffic_used+?, last_bytes=? WHERE id=?")
                             ->execute([$delta / 1e9, $bytes, $u['id']]);
        else $db->prepare("UPDATE users SET last_bytes=? WHERE id=?")->execute([$bytes, $u['id']]);
    }
}
tp_sync_traffic($db, $XRAY_BIN);

// --- Inbounds del panel -> formato users.json del script ---
$inbounds = $db->query("SELECT * FROM inbounds ORDER BY id")->fetchAll();
$panelIbs = [];
foreach ($inbounds as $ib) {
    // TUIC/Hysteria2 no son de Xray: los aplica apply-singbox.php (sing-box).
    if (in_array($ib['protocol'], ['tuic', 'hysteria2'], true)) continue;
    // Reality: generar llaves si faltan y guardarlas (la pública va en el enlace)
    if ($ib['security'] === 'reality' && empty($ib['reality_private'])) {
        $out = (string)@shell_exec(escapeshellarg($XRAY_BIN) . ' x25519 2>/dev/null');
        if (preg_match('/PrivateKey:\s*(\S+)/', $out, $a) && preg_match('/(?:Password \(PublicKey\)|PublicKey):\s*(\S+)/', $out, $b)) {
            $sid = substr(bin2hex(random_bytes(4)), 0, 8);
            $db->prepare("UPDATE inbounds SET reality_private=?,reality_public=?,reality_short=? WHERE id=?")
               ->execute([$a[1], $b[1], $sid, $ib['id']]);
            $ib['reality_private'] = $a[1]; $ib['reality_public'] = $b[1]; $ib['reality_short'] = $sid;
        }
    }
    if ($ib['protocol'] === 'shadowsocks' && empty($ib['server_password'])) {
        $ib['server_password'] = base64_encode(random_bytes(16));
        $db->prepare("UPDATE inbounds SET server_password=? WHERE id=?")->execute([$ib['server_password'], $ib['id']]);
    }
    if ($ib['security'] === 'tls') { // certificado autofirmado como el del script
        @mkdir($CERT_DIR, 0755, true);
        $crt = "$CERT_DIR/{$ib['tag']}.crt"; $key = "$CERT_DIR/{$ib['tag']}.key";
        if (!file_exists($crt) || !file_exists($key))
            @shell_exec('openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj ' .
                escapeshellarg('/CN=' . ($ib['host'] ?: 'turbopanel')) .
                ' -keyout ' . escapeshellarg($key) . ' -out ' . escapeshellarg($crt) . ' 2>/dev/null');
    }
    $clients = [];
    $st = $db->prepare("SELECT * FROM users WHERE kind='uuid' AND inbound_id=? ORDER BY id");
    $st->execute([$ib['id']]);
    foreach ($st->fetchAll() as $u) {
        $clients[] = [
            'name' => $u['username'], 'uuid' => $u['uuid'],
            'enable' => tp_user_state($u) === 'activo',
            'expiry' => $u['end_date'] ? strtotime($u['end_date'] . ' 23:59:59') : 0,
            'quotaGB' => (int)$u['gb_limit'],
            'usedBytes' => (int)round((float)$u['traffic_used'] * 1e9),
        ];
    }
    $panelIbs[] = [
        'tag' => $ib['tag'], 'protocol' => $ib['protocol'], 'port' => (int)$ib['port'],
        'network' => $ib['network'], 'security' => $ib['security'],
        'host' => $ib['host'], 'path' => $ib['path'] ?: '/', 'mode' => $ib['mode'] ?: 'packet-up',
        'padding' => $ib['padding'] ?? '', 'enable' => $ib['status'] === 'active',
        'method' => $ib['method'] ?: '2022-blake3-aes-128-gcm',
        'serverPassword' => $ib['server_password'] ?? '',
        'realityDest' => $ib['reality_dest'] ?: 'www.microsoft.com:443',
        'realityPrivateKey' => $ib['reality_private'] ?? '',
        'realityPublicKey' => $ib['reality_public'] ?? '',
        'realityShortId' => $ib['reality_short'] ?? '',
        'fingerprint' => $ib['fingerprint'] ?? 'chrome', 'alpn' => $ib['alpn'] ?? '', 'sni' => $ib['sni'] ?? '',
        'serviceName' => $ib['service_name'] ?? '', 'flow' => $ib['flow'] ?? '',
        'allowInsecure' => (int)($ib['allow_insecure'] ?? 1), 'sniffing' => (int)($ib['sniffing'] ?? 0),
        'tlsMin' => $ib['tls_min'] ?? '', 'tlsMax' => $ib['tls_max'] ?? '',
        'source' => 'turbopanel', 'clients' => $clients,
    ];
}

// --- Fusionar en users.json conservando inbounds del script ---
$data = file_exists($USERS_JSON) ? (json_decode((string)file_get_contents($USERS_JSON), true) ?: []) : [];
$data += ['checkPort' => 89, 'domain' => '', 'telegram' => new stdClass(), 'inbounds' => []];
$kept = array_values(array_filter($data['inbounds'] ?? [], fn($i) => ($i['source'] ?? '') !== 'turbopanel'));
$data['inbounds'] = array_merge($kept, $panelIbs);
@mkdir(dirname($USERS_JSON), 0755, true);
$oldUsers = file_exists($USERS_JSON) ? file_get_contents($USERS_JSON) : null;
file_put_contents($USERS_JSON, json_encode($data, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES));

// --- Generar config Xray (equivalente a gen_config del script) ---
function tp_gen_config(array $data, string $certDir): array {
    $now = time(); $inbounds = [];
    foreach ($data['inbounds'] ?? [] as $ib) {
        if (!($ib['enable'] ?? true)) continue;
        $proto = $ib['protocol']; $clients = [];
        foreach ($ib['clients'] ?? [] as $c) {
            if (!($c['enable'] ?? true)) continue;
            if (!empty($c['expiry']) && $c['expiry'] <= $now) continue;
            if (!empty($c['quotaGB']) && ($c['usedBytes'] ?? 0) >= $c['quotaGB'] * 1000000000) continue;
            $cred = $c['uuid'];
            if ($proto === 'vmess') $clients[] = ['id' => $cred, 'alterId' => 0, 'email' => $c['name']];
            elseif ($proto === 'vless') {
                $cl = ['id' => $cred, 'email' => $c['name']];
                $flow = ($ib['flow'] ?? '') ?: ((($ib['security'] ?? '') === 'reality' && ($ib['network'] ?? '') === 'tcp') ? 'xtls-rprx-vision' : ''); if ($flow !== '') $cl['flow'] = $flow;
                if (!empty($ib['encryption'])) $cl['encryption'] = $ib['encryption'];
                $clients[] = $cl;
            }
            elseif ($proto === 'trojan' || $proto === 'shadowsocks') $clients[] = ['password' => $cred, 'email' => $c['name']];
            elseif ($proto === 'socks' || $proto === 'http') $clients[] = ['user' => $c['name'], 'pass' => $cred];
        }
        if ($proto === 'vmess' || $proto === 'trojan') $settings = ['clients' => $clients];
        elseif ($proto === 'vless') $settings = ['clients' => $clients, 'decryption' => $ib['decryption'] ?? 'none'];
        elseif ($proto === 'shadowsocks') $settings = ['method' => $ib['method'] ?? '2022-blake3-aes-128-gcm',
            'password' => $ib['serverPassword'] ?? '', 'network' => 'tcp,udp', 'clients' => $clients];
        elseif ($proto === 'socks') $settings = ['auth' => 'password', 'accounts' => $clients, 'udp' => true];
        elseif ($proto === 'http') $settings = ['accounts' => $clients];
        else $settings = ['clients' => $clients];
        $entry = ['tag' => $ib['tag'], 'listen' => '0.0.0.0', 'port' => (int)$ib['port'], 'protocol' => $proto,
                  'settings' => $settings, 'sniffing' => ['enabled' => !empty($ib['sniffing']), 'destOverride' => ['http', 'tls', 'quic'], 'routeOnly' => false]];
        if (!in_array($proto, ['shadowsocks', 'socks', 'http'], true)) {
            $net = $ib['network'] ?? 'xhttp'; $sec = $ib['security'] ?? 'none';
            $stream = ['network' => $net, 'security' => $sec];
            if ($net === 'xhttp') {
                $extra = ['xmux' => ['hKeepAlivePeriod' => 15]];
                if (!empty($ib['padding']) && $ib['padding'] !== 'default') $extra['xPaddingBytes'] = $ib['padding'];
                $stream['xhttpSettings'] = ['host' => $ib['host'] ?? '', 'path' => $ib['path'] ?? '/',
                    'mode' => $ib['mode'] ?? 'packet-up', 'extra' => $extra];
            } elseif ($net === 'ws') $stream['wsSettings'] = ['host' => $ib['host'] ?? '', 'path' => $ib['path'] ?? '/'];
            elseif ($net === 'tcp') $stream['tcpSettings'] = ['header' => ['type' => 'none']];
            elseif ($net === 'grpc') $stream['grpcSettings'] = ['serviceName' => ($ib['serviceName'] ?? '') ?: (($ib['host'] ?? '') ?: 'grpc')];
            elseif ($net === 'httpupgrade') $stream['httpupgradeSettings'] = ['host' => $ib['host'] ?? '', 'path' => $ib['path'] ?? '/'];
            elseif ($net === 'mkcp') $stream['kcpSettings'] = ['header' => ['type' => 'none']];
            if ($sec === 'reality') {
                $dest = $ib['realityDest'] ?? 'www.microsoft.com:443';
                $stream['realitySettings'] = ['show' => false, 'dest' => $dest, 'xver' => 0,
                    'serverNames' => [explode(':', $dest)[0]], 'privateKey' => $ib['realityPrivateKey'] ?? '',
                    'shortIds' => [$ib['realityShortId'] ?? '']];
            } elseif ($sec === 'tls') {
                $tls = ['certificates' => [[
                    'certificateFile' => "$certDir/{$ib['tag']}.crt", 'keyFile' => "$certDir/{$ib['tag']}.key"]]];
                if (!empty($ib['alpn'])) $tls['alpn'] = array_values(array_filter(array_map('trim', explode(',', $ib['alpn']))));
                if (!empty($ib['sni'])) $tls['serverName'] = $ib['sni'];
                if (!empty($ib['tlsMin'])) $tls['minVersion'] = $ib['tlsMin'];
                if (!empty($ib['tlsMax'])) $tls['maxVersion'] = $ib['tlsMax'];
                $stream['tlsSettings'] = $tls;
            }
            $entry['streamSettings'] = $stream;
        }
        $inbounds[] = $entry;
    }
    $inbounds[] = ['tag' => 'api', 'listen' => '127.0.0.1', 'port' => 10085, 'protocol' => 'dokodemo-door',
                   'settings' => ['address' => '127.0.0.1']];
    return ['log' => ['loglevel' => 'warning'], 'stats' => new stdClass(),
        'api' => ['tag' => 'api', 'services' => ['StatsService']],
        'policy' => ['levels' => (object)['0' => ['statsUserUplink' => true, 'statsUserDownlink' => true]],
                     'system' => ['statsInboundUplink' => true, 'statsInboundDownlink' => true]],
        'inbounds' => $inbounds,
        'outbounds' => [['tag' => 'direct', 'protocol' => 'freedom', 'settings' => ['domainStrategy' => 'UseIP']],
                        ['tag' => 'block', 'protocol' => 'blackhole', 'settings' => new stdClass()]],
        'routing' => ['domainStrategy' => 'IPIfNonMatch', 'rules' => [
            ['type' => 'field', 'inboundTag' => ['api'], 'outboundTag' => 'api']]]];
}

@mkdir(dirname($XRAY_CONF), 0755, true);
$oldConf = file_exists($XRAY_CONF) ? file_get_contents($XRAY_CONF) : null;
$tmpConf = dirname($XRAY_CONF) . '/turbopanel-tmp.json';
file_put_contents($tmpConf, json_encode(tp_gen_config($data, $CERT_DIR), JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES));
$test = (string)@shell_exec(escapeshellarg($XRAY_BIN) . ' run -test -config ' . escapeshellarg($tmpConf) . ' 2>&1');
if (!str_contains($test, 'Configuration OK')) {
    @unlink($tmpConf);
    if ($oldUsers !== null) file_put_contents($USERS_JSON, $oldUsers); // reversión completa
    tp_set_setting('xray_sync', 'ERROR ' . date('Y-m-d H:i:s') . ' config inválida, revertido: ' . trim(substr($test, -300)));
    echo "ERROR config inválida, revertido\n$test\n"; exit(1);
}
rename($tmpConf, $XRAY_CONF);
if (!$NO_RESTART) @shell_exec('systemctl restart xray 2>/dev/null');
tp_set_setting('xray_sync', 'OK ' . date('Y-m-d H:i:s') . ' inbounds panel: ' . count($panelIbs));
$db->exec("UPDATE action_queue SET done=1 WHERE action='sync_xray' AND done=0");
echo "OK inbounds panel aplicados: " . count($panelIbs) . " (config válida" . ($NO_RESTART ? ', sin reiniciar' : ', Xray reiniciado') . ")\n";
