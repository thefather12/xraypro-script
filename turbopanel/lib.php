<?php
// TURBO PANEL — panel propio para XRAYPRO / TURBO-VPN. Sin ionCube, sin llamadas externas.
declare(strict_types=1);

function tp_db(): PDO {
    static $pdo = null;
    if ($pdo) return $pdo;
    $path = getenv('TURBOPANEL_DB') ?: __DIR__ . '/data/turbopanel.sqlite';
    @mkdir(dirname($path), 0775, true);
    $pdo = new PDO('sqlite:' . $path);
    $pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
    $pdo->setAttribute(PDO::ATTR_DEFAULT_FETCH_MODE, PDO::FETCH_ASSOC);
    $pdo->exec("CREATE TABLE IF NOT EXISTS admins(id INTEGER PRIMARY KEY AUTOINCREMENT, username TEXT UNIQUE NOT NULL, pass_hash TEXT NOT NULL)");
    $pdo->exec("CREATE TABLE IF NOT EXISTS users(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL DEFAULT 'uuid', username TEXT UNIQUE NOT NULL, password TEXT DEFAULT '', uuid TEXT DEFAULT '', end_date TEXT DEFAULT '', gb_limit INTEGER DEFAULT 0, status TEXT NOT NULL DEFAULT 'active', created_at TEXT DEFAULT CURRENT_TIMESTAMP)");
    return $pdo;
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
function tp_checkuser(string $uuid): array {
    $uuid = trim(strtolower($uuid));
    if ($uuid === '') return ['days' => 0];
    $st = tp_db()->prepare("SELECT end_date,status FROM users WHERE lower(uuid)=? LIMIT 1");
    $st->execute([$uuid]);
    $row = $st->fetch();
    if (!$row) return ['days' => 0];
    return ['days' => tp_days_left($row['end_date'] ?: null, $row['status'])];
}
function tp_e($v): string { return htmlspecialchars((string)$v, ENT_QUOTES, 'UTF-8'); }
function tp_uuid(): string {
    $d = random_bytes(16); $d[6] = chr((ord($d[6]) & 0x0f) | 0x40); $d[8] = chr((ord($d[8]) & 0x3f) | 0x80);
    return vsprintf('%s%s-%s-%s-%s-%s%s%s', str_split(bin2hex($d), 4));
}
