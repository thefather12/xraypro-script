<?php
// TURBO PANEL — Aplica inbounds TUIC / Hysteria2 del panel a sing-box.
// Solo CLI, cron de root cada 1 min (como apply-xray.php). Genera la config
// desde la BD (inbounds tuic/hysteria2 activos + usuarios asignados activos,
// no vencidos y con GB disponible), la valida con `sing-box check`, revierte
// si falla y reinicia xraypro-singbox SOLO si la config cambió (no corta
// conexiones cada minuto). El panel web no tiene sudo.
// Binario: /usr/local/bin/sing-box (compartido con XRAYPRO; si falta, este
// script lo descarga del release oficial de SagerNet, linux amd64/arm64).
// Config propia del panel: /etc/xraypro/singbox/panel.json (no pisa las del
// script: tuic.json / hysteria.json, servicios xraypro-tuic / xraypro-hysteria).
if (php_sapi_name() !== 'cli') { http_response_code(403); exit; }
require __DIR__ . '/lib.php';

$SINGBOX_BIN  = getenv('TP_SINGBOX_BIN') ?: '/usr/local/bin/sing-box';
$SINGBOX_CONF = getenv('TP_SINGBOX_CONF') ?: '/etc/xraypro/singbox/panel.json';
$CERT_DIR     = getenv('TP_SINGBOX_CERT_DIR') ?: '/etc/xraypro/singbox/certs';
$UNIT         = getenv('TP_SINGBOX_UNIT') ?: 'xraypro-singbox';
$NO_RESTART   = getenv('TP_NO_RESTART') === '1';
$db = tp_db();

function tp_sb_fail(string $msg): void {
    tp_set_setting('singbox_sync', 'ERROR ' . date('Y-m-d H:i:s') . ' ' . $msg);
    echo "ERROR $msg\n"; exit(1);
}

// --- Descargar sing-box oficial si falta (SagerNet, release latest) ---
function tp_sb_ensure_bin(string $bin): bool {
    if (is_executable($bin)) return true;
    $arch = trim((string)@shell_exec('uname -m'));
    $a = ['x86_64' => 'amd64', 'amd64' => 'amd64', 'aarch64' => 'arm64', 'arm64' => 'arm64'][$arch] ?? '';
    if ($a === '') return false;
    $tag = '';
    $head = (string)@shell_exec("curl -sI --max-time 20 https://github.com/SagerNet/sing-box/releases/latest 2>/dev/null");
    if (preg_match('#^location:\s*\S+/tag/(\S+)#mi', $head, $m)) $tag = trim($m[1]);
    if ($tag === '') $tag = 'v1.14.10'; // respaldo si GitHub no responde al redirect
    $ver = ltrim($tag, 'v');
    $url = "https://github.com/SagerNet/sing-box/releases/download/$tag/sing-box-$ver-linux-$a.tar.gz";
    $tmp = sys_get_temp_dir() . '/tp-singbox-' . getmypid();
    @mkdir($tmp, 0755, true);
    $cmd = 'curl -L --fail --max-time 180 -o ' . escapeshellarg("$tmp/sb.tar.gz") . ' ' . escapeshellarg($url)
         . ' && tar --no-same-owner -xzf ' . escapeshellarg("$tmp/sb.tar.gz") . ' -C ' . escapeshellarg($tmp)
         . ' && install -m 755 ' . escapeshellarg("$tmp/sing-box-$ver-linux-$a/sing-box") . ' ' . escapeshellarg($bin);
    @shell_exec($cmd . ' 2>/dev/null');
    @shell_exec('rm -rf ' . escapeshellarg($tmp));
    return is_executable($bin);
}

// --- Unidad systemd si falta (solo en servidor real, no en pruebas) ---
function tp_sb_ensure_unit(string $bin, string $conf, string $unit): void {
    $path = "/etc/systemd/system/$unit.service";
    if (file_exists($path)) return;
    $u = "[Unit]\nDescription=TURBO PANEL sing-box (TUIC/Hysteria2)\nAfter=network.target\n\n"
       . "[Service]\nUser=root\nExecStart=$bin run -c $conf\nRestart=on-failure\nRestartSec=3\n\n"
       . "[Install]\nWantedBy=multi-user.target\n";
    if (@file_put_contents($path, $u) !== false) {
        @shell_exec('systemctl daemon-reload 2>/dev/null');
        @shell_exec('systemctl enable ' . escapeshellarg($unit) . ' >/dev/null 2>&1');
    }
}

function tp_sb_cert(string $dir, string $tag, string $cn): array {
    @mkdir($dir, 0755, true);
    $crt = "$dir/$tag.crt"; $key = "$dir/$tag.key";
    if (!file_exists($crt) || !file_exists($key)) {
        $san = filter_var($cn, FILTER_VALIDATE_IP) ? "IP:$cn" : "DNS:$cn";
        $base = 'openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj ' . escapeshellarg('/CN=' . $cn)
              . ' -keyout ' . escapeshellarg($key) . ' -out ' . escapeshellarg($crt);
        @shell_exec($base . ' -addext ' . escapeshellarg("subjectAltName=$san") . ' 2>/dev/null');
        if (!file_exists($crt)) @shell_exec($base . ' 2>/dev/null'); // openssl viejo sin -addext
        @chmod($key, 0600);
    }
    return [$crt, $key];
}

// --- Inbounds TUIC/Hysteria2 del panel -> config sing-box ---
$inbounds = $db->query("SELECT * FROM inbounds WHERE protocol IN ('tuic','hysteria2') ORDER BY id")->fetchAll();
$sbInbounds = []; $ports = []; $skipped = [];
foreach ($inbounds as $ib) {
    if (($ib['status'] ?? 'active') !== 'active') continue;
    $port = (int)$ib['port'];
    if (isset($ports[$port])) tp_sb_fail("puerto UDP $port repetido entre inbounds del panel ({$ports[$port]} y {$ib['tag']}); no apliqué nada");
    $ports[$port] = $ib['tag'];
    $users = [];
    $st = $db->prepare("SELECT * FROM users WHERE kind='uuid' AND inbound_id=? ORDER BY id");
    $st->execute([$ib['id']]);
    foreach ($st->fetchAll() as $u) {
        if (tp_user_state($u) !== 'activo') continue; // vencido/desactivado/GB agotado: cortado
        if (empty($u['password'])) { // contraseña por usuario (TUIC/Hysteria2), se genera una vez y queda guardada
            $u['password'] = bin2hex(random_bytes(8));
            $db->prepare("UPDATE users SET password=? WHERE id=?")->execute([$u['password'], $u['id']]);
        }
        $users[] = $ib['protocol'] === 'tuic'
            ? ['name' => $u['username'], 'uuid' => $u['uuid'], 'password' => $u['password']]
            : ['name' => $u['username'], 'password' => $u['password']];
    }
    if (!$users) { $skipped[] = $ib['tag'] . ' (sin usuarios activos)'; continue; }
    $sni = ($ib['sni'] ?? '') ?: (($ib['host'] ?? '') ?: $ib['tag']);
    [$crt, $key] = tp_sb_cert($CERT_DIR, preg_replace('/[^A-Za-z0-9_-]/', '-', $ib['tag']), $sni);
    $entry = [
        'type' => $ib['protocol'], 'tag' => 'panel-' . $ib['tag'],
        'listen' => '::', 'listen_port' => $port, 'users' => $users,
        'tls' => ['enabled' => true, 'alpn' => ['h3'],
                  'certificate_path' => $crt, 'key_path' => $key],
    ];
    if ($ib['protocol'] === 'tuic') {
        $entry['congestion_control'] = 'bbr';
        $entry['zero_rtt_handshake'] = false;
    } else {
        $entry['masquerade'] = 'https://www.bing.com';
    }
    $sbInbounds[] = $entry;
}

$config = ['log' => ['level' => 'warning'], 'inbounds' => $sbInbounds,
           'outbounds' => [['type' => 'direct', 'tag' => 'direct']]];
$json = json_encode($config, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES) . "\n";

if (!tp_sb_ensure_bin($SINGBOX_BIN))
    tp_sb_fail('sing-box no está instalado y no pude descargarlo (revisa internet/arquitectura); TUIC/Hysteria2 sin motor');

@mkdir(dirname($SINGBOX_CONF), 0755, true);
$old = file_exists($SINGBOX_CONF) ? file_get_contents($SINGBOX_CONF) : null;
if ($old === $json) { // sin cambios: no reiniciar ni cortar a nadie
    tp_set_setting('singbox_sync', 'OK ' . date('Y-m-d H:i:s') . ' sin cambios, inbounds sing-box: ' . count($sbInbounds)
        . ($skipped ? ' · omitidos: ' . implode(', ', $skipped) : ''));
    $db->exec("UPDATE action_queue SET done=1 WHERE action='sync_singbox' AND done=0");
    echo "OK sin cambios, inbounds sing-box: " . count($sbInbounds) . "\n"; exit(0);
}

$tmpConf = dirname($SINGBOX_CONF) . '/panel-tmp.json';
file_put_contents($tmpConf, $json); @chmod($tmpConf, 0600);
$test = (string)@shell_exec(escapeshellarg($SINGBOX_BIN) . ' check -c ' . escapeshellarg($tmpConf) . ' 2>&1');
$rc = 0; @exec(escapeshellarg($SINGBOX_BIN) . ' check -c ' . escapeshellarg($tmpConf) . ' >/dev/null 2>&1', $o, $rc);
if ($rc !== 0) {
    @unlink($tmpConf); // la config anterior queda intacta (reversión)
    tp_sb_fail('config sing-box inválida, revertido: ' . trim(substr($test, -300)));
}
rename($tmpConf, $SINGBOX_CONF); @chmod($SINGBOX_CONF, 0600);

if (!$NO_RESTART) {
    tp_sb_ensure_unit($SINGBOX_BIN, $SINGBOX_CONF, $UNIT);
    // Abrir UDP en ufw si está activo (el firewall del proveedor, ej. OVH, se abre aparte)
    foreach (array_keys($ports) as $p)
        @shell_exec('command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active" && ufw allow '
            . (int)$p . '/udp >/dev/null 2>&1');
    @shell_exec('systemctl restart ' . escapeshellarg($UNIT) . ' 2>/dev/null');
    sleep(1);
    $active = trim((string)@shell_exec('systemctl is-active ' . escapeshellarg($UNIT) . ' 2>/dev/null'));
    if ($active !== 'active') {
        // Choque real de puerto UDP u otro fallo: volver a la config anterior
        if ($old !== null) { file_put_contents($SINGBOX_CONF, $old); @chmod($SINGBOX_CONF, 0600);
            @shell_exec('systemctl restart ' . escapeshellarg($UNIT) . ' 2>/dev/null'); }
        tp_sb_fail("el servicio $UNIT no arrancó (¿puerto UDP ocupado por otro protocolo? revisa journalctl -u $UNIT); revertido");
    }
}
tp_set_setting('singbox_sync', 'OK ' . date('Y-m-d H:i:s') . ' inbounds sing-box: ' . count($sbInbounds)
    . ($skipped ? ' · omitidos: ' . implode(', ', $skipped) : ''));
$db->exec("UPDATE action_queue SET done=1 WHERE action='sync_singbox' AND done=0");
echo "OK inbounds sing-box aplicados: " . count($sbInbounds)
   . ($skipped ? ' (omitidos: ' . implode(', ', $skipped) . ')' : '')
   . " (config válida" . ($NO_RESTART ? ', sin reiniciar' : ", $UNIT reiniciado") . ")\n";
