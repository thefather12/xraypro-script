<?php
require __DIR__ . '/lib.php';
session_start();
$db = tp_db();
$uri = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);

// CheckUser también dentro del panel (además del puerto 89)
if ($uri === '/checkuser' || isset($_GET['uuid'])) {
    header('Content-Type: application/json');
    echo json_encode(tp_checkuser($_GET['uuid'] ?? '')); exit;
}
if (empty($_SESSION['csrf'])) $_SESSION['csrf'] = bin2hex(random_bytes(16));
$csrf = $_SESSION['csrf'];
function csrf_ok(): bool { return hash_equals($_SESSION['csrf'] ?? '', $_POST['csrf'] ?? ''); }
$hasAdmin = (int)$db->query("SELECT COUNT(*) c FROM admins")->fetch()['c'] > 0;
$msg = '';

if ($_SERVER['REQUEST_METHOD'] === 'POST' && csrf_ok()) {
    $act = $_POST['action'] ?? '';
    if ($act === 'setup' && !$hasAdmin) {
        $u = trim($_POST['username'] ?? 'admin'); $p = $_POST['password'] ?? '';
        if (strlen($p) >= 8) {
            $db->prepare("INSERT INTO admins(username,pass_hash) VALUES(?,?)")->execute([$u, password_hash($p, PASSWORD_DEFAULT)]);
            $_SESSION['admin'] = $u; header('Location: /'); exit;
        } $msg = 'La contraseña debe tener 8+ caracteres.';
    } elseif ($act === 'login') {
        $st = $db->prepare("SELECT * FROM admins WHERE username=?"); $st->execute([trim($_POST['username'] ?? '')]);
        $a = $st->fetch();
        if ($a && password_verify($_POST['password'] ?? '', $a['pass_hash'])) { $_SESSION['admin'] = $a['username']; header('Location: /'); exit; }
        $msg = 'Usuario o contraseña incorrectos.';
    } elseif (!empty($_SESSION['admin'])) {
        if ($act === 'logout') { session_destroy(); header('Location: /'); exit; }
        if ($act === 'create') {
            $kind = ($_POST['kind'] ?? 'uuid') === 'ssh' ? 'ssh' : 'uuid';
            $name = strtolower(trim($_POST['username'] ?? ''));
            $days = max(0, (int)($_POST['days'] ?? 30));
            $end = $days > 0 ? date('Y-m-d', strtotime("+$days days")) : '';
            if (!preg_match('/^[a-z][a-z0-9_-]{2,31}$/', $name)) $msg = 'Nombre inválido (minúsculas, 3-32).';
            else {
                try {
                    $db->prepare("INSERT INTO users(kind,username,password,uuid,end_date,gb_limit) VALUES(?,?,?,?,?,?)")
                       ->execute([$kind, $name, $_POST['password'] ?? '', $kind === 'uuid' ? tp_uuid() : '', $end, max(0,(int)($_POST['gb'] ?? 0))]);
                    $msg = "Usuario $name creado.";
                } catch (Throwable $e) { $msg = 'Ese nombre ya existe.'; }
            }
        }
        if ($act === 'renew') {
            $days = max(1, (int)($_POST['days'] ?? 30));
            $st = $db->prepare("SELECT end_date FROM users WHERE id=?"); $st->execute([(int)$_POST['id']]);
            $cur = $st->fetch()['end_date'] ?? '';
            $base = ($cur && $cur >= date('Y-m-d')) ? $cur : date('Y-m-d');
            $db->prepare("UPDATE users SET end_date=?, status='active' WHERE id=?")
               ->execute([date('Y-m-d', strtotime("$base +$days days")), (int)$_POST['id']]);
            $msg = 'Renovado.';
        }
        if ($act === 'toggle') {
            $db->prepare("UPDATE users SET status=CASE status WHEN 'active' THEN 'disabled' ELSE 'active' END WHERE id=?")->execute([(int)$_POST['id']]);
        }
        if ($act === 'delete') $db->prepare("DELETE FROM users WHERE id=?")->execute([(int)$_POST['id']]);
        if ($act === 'newuuid') $db->prepare("UPDATE users SET uuid=? WHERE id=? AND kind='uuid'")->execute([tp_uuid(), (int)$_POST['id']]);
    }
}

if (!empty($_SESSION['admin']) && ($uri === '/export/xray' || $uri === '/export/singbox')) {
    header('Content-Type: application/json');
    $rows = $db->query("SELECT * FROM users WHERE kind='uuid' AND status='active'")->fetchAll();
    $out = [];
    foreach ($rows as $r) {
        if (tp_days_left($r['end_date'] ?: null, $r['status']) <= 0) continue;
        $out[] = $uri === '/export/xray'
            ? ['id' => $r['uuid'], 'email' => $r['username']]
            : ['name' => $r['username'], 'uuid' => $r['uuid']];
    }
    echo json_encode($uri === '/export/xray' ? ['clients' => $out] : ['users' => $out], JSON_PRETTY_PRINT); exit;
}
?>
<!doctype html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>TURBO PANEL</title><style>
body{font-family:system-ui;background:#0b0f17;color:#e8edf5;margin:0;padding:20px}
.card{max-width:980px;margin:auto;background:rgba(255,255,255,.05);border:1px solid rgba(255,255,255,.12);border-radius:18px;padding:22px}
h1{color:#f5c542;margin:0 0 4px} .sub{color:#9fb0c3;margin-bottom:16px}
input,select,button{padding:10px 12px;border-radius:10px;border:1px solid #33415c;background:#121a29;color:#e8edf5;margin:3px}
button{background:#f5c542;color:#111;font-weight:700;cursor:pointer;border:0}
table{width:100%;border-collapse:collapse;margin-top:14px}td,th{padding:9px;border-bottom:1px solid #26334a;text-align:left;font-size:14px;word-break:break-all}
.msg{background:#17351f;padding:10px;border-radius:10px;margin:10px 0}.off{color:#ff7b7b}.on{color:#7be495}
form.inline{display:inline}code{color:#ffd97a}
</style></head><body><div class="card">
<h1>⚡ TURBO PANEL</h1><div class="sub">Panel propio XRAYPRO / TURBO-VPN · CheckUser puerto 89 integrado</div>
<?php if ($msg): ?><div class="msg"><?=tp_e($msg)?></div><?php endif; ?>
<?php if (!$hasAdmin): ?>
<h3>Crear administrador</h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="setup">
<input name="username" value="admin" required><input name="password" type="password" placeholder="Contraseña 8+" required><button>Crear y entrar</button></form>
<?php elseif (empty($_SESSION['admin'])): ?>
<h3>Entrar</h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="login">
<input name="username" placeholder="Usuario" required><input name="password" type="password" placeholder="Contraseña" required><button>Entrar</button></form>
<?php else: $users = $db->query("SELECT * FROM users ORDER BY id DESC")->fetchAll(); ?>
<form method="post" style="float:right"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="logout"><button>Salir</button></form>
<h3>Nuevo usuario</h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="create">
<select name="kind"><option value="uuid">UUID (V2Ray)</option><option value="ssh">SSH</option></select>
<input name="username" placeholder="nombre" required>
<input name="password" placeholder="clave (solo SSH)">
<input name="days" type="number" value="30" min="0" title="días, 0 = sin vencimiento">
<input name="gb" type="number" value="0" min="0" title="GB, 0 = sin límite">
<button>Crear</button></form>
<p><a href="/export/xray" style="color:#f5c542">Exportar clientes Xray (JSON)</a> ·
<a href="/export/singbox" style="color:#f5c542">Exportar usuarios sing-box (JSON)</a></p>
<table><tr><th>Usuario</th><th>Tipo</th><th>UUID / clave</th><th>Vence</th><th>Días</th><th>GB</th><th>Estado</th><th>Acciones</th></tr>
<?php foreach ($users as $u): $d = tp_days_left($u['end_date'] ?: null, $u['status']); ?>
<tr><td><?=tp_e($u['username'])?></td><td><?=tp_e($u['kind'])?></td>
<td><code><?=tp_e($u['kind']==='uuid' ? $u['uuid'] : '••••••')?></code></td>
<td><?=tp_e($u['end_date'] ?: 'sin vencimiento')?></td><td><?=$d >= 3650 ? '∞' : $d?></td><td><?=$u['gb_limit'] ?: '∞'?></td>
<td class="<?=$u['status']==='active' && $d>0 ? 'on':'off'?>"><?=$u['status']==='active' ? ($d>0?'activo':'vencido') : 'apagado'?></td>
<td>
<form class="inline" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="renew"><input type="hidden" name="id" value="<?=$u['id']?>"><input name="days" type="number" value="30" style="width:58px"><button>Renovar</button></form>
<form class="inline" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="toggle"><input type="hidden" name="id" value="<?=$u['id']?>"><button>On/Off</button></form>
<?php if ($u['kind']==='uuid'): ?><form class="inline" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="newuuid"><input type="hidden" name="id" value="<?=$u['id']?>"><button>Nuevo UUID</button></form><?php endif; ?>
<form class="inline" method="post" onsubmit="return confirm('¿Borrar?')"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="delete"><input type="hidden" name="id" value="<?=$u['id']?>"><button>Borrar</button></form>
</td></tr><?php endforeach; ?></table>
<?php endif; ?>
</div></body></html>
