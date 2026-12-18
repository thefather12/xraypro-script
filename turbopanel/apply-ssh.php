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
