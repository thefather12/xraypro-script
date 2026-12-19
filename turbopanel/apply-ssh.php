<?php
// TURBO PANEL — Aplica usuarios SSH del panel al sistema. Solo CLI, pensado para cron de root cada 5 min.
// El panel web (www-data) NO tiene sudo: esta separación evita los sudoers amplios de otros paneles.
if (php_sapi_name() !== 'cli') { http_response_code(403); exit; }
require __DIR__ . '/lib.php';
$rows = tp_db()->query("SELECT * FROM users WHERE kind='ssh'")->fetchAll();
foreach ($rows as $u) {
    $name = $u['username'];
    if (!preg_match('/^[a-z][a-z0-9_-]{2,31}$/', $name)) continue;
    $exists = trim((string)shell_exec('id -u ' . escapeshellarg($name) . ' 2>/dev/null')) !== '';
    $active = tp_days_left($u['end_date'] ?: null, $u['status']) > 0;
    if (!$exists && $active) {
        shell_exec('useradd -m -s /usr/sbin/nologin ' . escapeshellarg($name) . ' 2>/dev/null');
        $exists = true;
    }
    if (!$exists) continue;
    if ($active) {
        if ($u['password'] !== '') {
            $p = proc_open(['chpasswd'], [['pipe','r'],['pipe','w'],['pipe','w']], $pipes);
            if ($p) { fwrite($pipes[0], $name . ':' . $u['password'] . "\n"); fclose($pipes[0]); fclose($pipes[1]); fclose($pipes[2]); proc_close($p); }
        }
        shell_exec('usermod -U ' . escapeshellarg($name) . ' 2>/dev/null');
        $exp = $u['end_date'] ? escapeshellarg($u['end_date']) : '""';
        shell_exec("chage -E $exp " . escapeshellarg($name) . ' 2>/dev/null');
    } else {
        shell_exec('usermod -L ' . escapeshellarg($name) . ' 2>/dev/null');
        shell_exec('chage -E 0 ' . escapeshellarg($name) . ' 2>/dev/null');
    }
}
echo "OK " . count($rows) . " usuarios SSH revisados\n";

// Acciones encoladas desde el panel (desconectar, bloquear IP, reiniciar)
try {
    $q = tp_db()->query("SELECT * FROM action_queue WHERE done=0 ORDER BY id")->fetchAll();
    foreach ($q as $a) {
        if ($a['action'] === 'kill_user' && preg_match('/^[a-z][a-z0-9_-]{2,31}$/', $a['param']))
            shell_exec('pkill -KILL -u ' . escapeshellarg($a['param']) . ' 2>/dev/null');
        if ($a['action'] === 'kill_pid' && (int)$a['param'] > 1)
            shell_exec('kill -9 ' . (int)$a['param'] . ' 2>/dev/null');
        if ($a['action'] === 'block_ips') {
            shell_exec('iptables -N TURBOPANEL 2>/dev/null; iptables -F TURBOPANEL 2>/dev/null');
            foreach (tp_db()->query("SELECT ip FROM blocked_ips") as $b)
                if (filter_var(trim($b['ip']), FILTER_VALIDATE_IP))
                    shell_exec('iptables -A TURBOPANEL -s ' . escapeshellarg(trim($b['ip'])) . ' -j DROP 2>/dev/null');
            shell_exec('iptables -C INPUT -j TURBOPANEL 2>/dev/null || iptables -I INPUT -j TURBOPANEL 2>/dev/null');
        }
        if ($a['action'] === 'reboot') shell_exec('systemctl reboot 2>/dev/null || reboot 2>/dev/null');
        tp_db()->prepare("UPDATE action_queue SET done=1 WHERE id=?")->execute([$a['id']]);
    }
} catch (Throwable $e) { echo "cola: " . $e->getMessage() . "\n"; }
