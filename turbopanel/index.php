<?php
// TURBO PANEL v6 — mismas pantallas/menús que XPanel, código propio, diseño oscuro/dorado, en español.
require __DIR__ . '/lib.php';

function tp_ib_field($label,$inner,$cond=''){ echo '<label class="ibfield"'.($cond!==''?' data-cond="'.tp_e($cond).'"':'').'><span>'.tp_e($label).'</span>'.$inner.'</label>'; }
function tp_ib_select($name,$opts,$cur){ $h='<select name="'.$name.'">'; foreach($opts as $k=>$v){ $h.='<option value="'.tp_e($k).'"'.((string)$cur===(string)$k?' selected':'').'>'.tp_e($v).'</option>'; } return $h.'</select>'; }
function tp_ib_form($csrf,$ib=null){
 $v=function($k,$d='')use($ib){ return $ib[$k]??$d; };
 $edit=$ib!==null;
 echo '<form class="ibform" method="post"><input type="hidden" name="csrf" value="'.tp_e($csrf).'"><input type="hidden" name="action" value="'.($edit?'ib_edit':'ib_create').'">';
 if($edit) echo '<input type="hidden" name="id" value="'.(int)$ib['id'].'">';
 echo '<section class="ibsec"><h3>Básico</h3>';
 tp_ib_field('Activado',tp_ib_select('status',['active'=>'sí','disabled'=>'no'],$v('status','active')));
 tp_ib_field('Nombre (Remark)','<input name="tag" placeholder="nombre (ej. CLR-SV)" value="'.tp_e($v('tag')).'"'.($edit?'':' required').'>');
 tp_ib_field('Protocolo',tp_ib_select('protocol',['vless'=>'VLESS','vmess'=>'VMess','trojan'=>'Trojan','shadowsocks'=>'Shadowsocks','tuic'=>'TUIC (UDP, sing-box)','hysteria2'=>'Hysteria2 (UDP, sing-box)'],$v('protocol','vless')));
 tp_ib_field('Dirección de escucha (Address)','<input name="listen" placeholder="vacío = todas las IP" value="'.tp_e($v('listen')).'">');
 tp_ib_field('Dirección compartida (enlace)','<input name="share_addr" placeholder="vacío = dominio del panel" value="'.tp_e($v('share_addr')).'">');
 tp_ib_field('Puerto','<input name="port" type="number" placeholder="puerto" value="'.tp_e($v('port')).'"'.($edit?'':' required').'>');
 tp_ib_field('Tráfico total GB (0 = sin límite)','<input name="total_gb" type="number" value="'.tp_e($v('total_gb',0)).'">');
 tp_ib_field('Reinicio de tráfico',tp_ib_select('traffic_reset',['never'=>'nunca','daily'=>'diario','weekly'=>'semanal','monthly'=>'mensual'],$v('traffic_reset','never')));
 echo '</section><section class="ibsec" data-cond="xrayonly"><h3>Stream</h3>';
 tp_ib_field('Transporte',tp_ib_select('network',['xhttp'=>'XHTTP','ws'=>'WebSocket','tcp'=>'TCP','grpc'=>'gRPC','httpupgrade'=>'HTTPUpgrade'],$v('network','ws')));
 tp_ib_field('Host','<input name="host" placeholder="host / dominio (ej. tu dominio)" value="'.tp_e($v('host')).'">','hostpath');
 tp_ib_field('Path','<input name="path" placeholder="path" value="'.tp_e($v('path','/')).'">','hostpath');
 tp_ib_field('Heartbeat WS (seg, 0 = no)','<input name="ws_heartbeat" type="number" value="'.tp_e($v('ws_heartbeat',0)).'">','wsonly');
 tp_ib_field('Headers WS (JSON)','<input name="ws_headers" placeholder=&quot;{}&quot; value="'.tp_e($v('ws_headers')).'">','wsonly');
 tp_ib_field('Proxy Protocol',tp_ib_select('accept_proxy',['0'=>'apagado','1'=>'encendido'],(string)(int)$v('accept_proxy',0)));
 tp_ib_field('Mode XHTTP',tp_ib_select('mode',array_combine(['packet-up','stream-up','stream-one','auto'],['packet-up','stream-up','stream-one','auto']),$v('mode','packet-up')),'xhttponly');
 tp_ib_field('serviceName gRPC','<input name="service_name" placeholder="serviceName gRPC" value="'.tp_e($v('service_name')).'">','grpconly');
 echo '</section><section class="ibsec" data-cond="xrayonly"><h3>Seguridad</h3>';
 tp_ib_field('Seguridad',tp_ib_select('security',['none'=>'Sin TLS','tls'=>'TLS','reality'=>'Reality'],$v('security','tls')));
 tp_ib_field('SNI','<input name="sni" placeholder="SNI (vacío = host)" value="'.tp_e($v('sni')).'">','tlsreality');
 tp_ib_field('Certificado',tp_ib_select('cert_source',['self'=>'Autofirmado (con SAN)','letsencrypt'=>"Let's Encrypt (ruta automática)",'file'=>'Ruta de archivo manual'],$v('cert_source','self')),'tlsonly');
 tp_ib_field('Ruta certificado (Public Key)','<input name="cert_file" placeholder="/etc/letsencrypt/live/dominio/fullchain.pem" value="'.tp_e($v('cert_file')).'">','certfile');
 tp_ib_field('Ruta llave (Private Key)','<input name="key_file" placeholder="/etc/letsencrypt/live/dominio/privkey.pem" value="'.tp_e($v('key_file')).'">','certfile');
 tp_ib_field('Cipher Suites','<input name="cipher_suites" placeholder="vacío = Auto" value="'.tp_e($v('cipher_suites')).'">','tlsonly');
 tp_ib_field('TLS mín',tp_ib_select('tls_min',[''=>'automático','1.2'=>'1.2','1.3'=>'1.3'],$v('tls_min','1.2')),'tlsonly');
 tp_ib_field('TLS máx',tp_ib_select('tls_max',[''=>'automático','1.2'=>'1.2','1.3'=>'1.3'],$v('tls_max','1.3')),'tlsonly');
 tp_ib_field('uTLS Fingerprint',tp_ib_select('fingerprint',array_combine(['chrome','firefox','safari','ios','android','edge','randomized','none'],['chrome','firefox','safari','ios','android','edge','randomized','none']),$v('fingerprint','chrome')),'tlsreality');
 tp_ib_field('ALPN',tp_ib_select('alpn',[''=>'automático','h2,http/1.1'=>'h2 + http/1.1','h2'=>'h2','http/1.1'=>'http/1.1'],$v('alpn','h2,http/1.1')),'tlsreality');
 tp_ib_field('Curve Preferences','<input name="curve_prefs" placeholder="vacío = automático" value="'.tp_e($v('curve_prefs')).'">','tlsonly');
 tp_ib_field('Rechazar SNI desconocido',tp_ib_select('reject_unknown_sni',['0'=>'apagado','1'=>'encendido'],(string)(int)$v('reject_unknown_sni',0)),'tlsonly');
 tp_ib_field('OCSP Stapling (seg, 0 = no)','<input name="ocsp_stapling" type="number" value="'.tp_e($v('ocsp_stapling',0)).'">','tlsonly');
 tp_ib_field('allowInsecure (enlace)',tp_ib_select('allow_insecure',['1'=>'sí (autofirmado)','0'=>'no (certificado válido)'],(string)(int)$v('allow_insecure',1)),'tlsonly');
 tp_ib_field('Destino Reality','<input name="reality_dest" placeholder="destino Reality" value="'.tp_e($v('reality_dest','www.microsoft.com:443')).'">','realityonly');
 tp_ib_field('Flow',tp_ib_select('flow',[''=>'sin flow / automático','xtls-rprx-vision'=>'xtls-rprx-vision'],$v('flow','')),'flowonly');
 echo '</section><section class="ibsec" data-cond="xrayonly"><h3>Sniffing</h3>';
 tp_ib_field('Sniffing',tp_ib_select('sniffing',['1'=>'encendido','0'=>'apagado'],(string)(int)$v('sniffing',1)));
 tp_ib_field('DestOverride','<input name="sniff_dest" placeholder="http,tls,quic" value="'.tp_e($v('sniff_dest','http,tls,quic')).'">','sniffon');
 tp_ib_field('Metadata only',tp_ib_select('sniff_metadata',['0'=>'apagado','1'=>'encendido'],(string)(int)$v('sniff_metadata',0)),'sniffon');
 tp_ib_field('Route only',tp_ib_select('sniff_route',['0'=>'apagado','1'=>'encendido'],(string)(int)$v('sniff_route',0)),'sniffon');
 tp_ib_field('IP excluidas','<input name="sniff_excluded_ip" placeholder="geoip:private" value="'.tp_e($v('sniff_excluded_ip')).'">','sniffon');
 tp_ib_field('Dominios excluidos','<input name="sniff_excluded_domain" placeholder="domain:ejemplo.com" value="'.tp_e($v('sniff_excluded_domain')).'">','sniffon');
 echo '</section><p><small>Con TLS y certificado válido (Let\'s Encrypt) pon allowInsecure en «no». Con autofirmado déjalo en «sí». En WebSocket el ALPN siempre incluye http/1.1 (si no, no conecta). TUIC/Hysteria2 van por UDP con sing-box; Transporte/Seguridad no aplican.</small></p><button class="ibsubmit">'.($edit?'Guardar':'Crear inbound').'</button></form>';
echo '<script>(function(){var f=document.currentScript.previousElementSibling;if(!f)return;function v(n){var e=f.querySelector("[name="+n+"]");return e?e.value:"";}function show(c){var proto=v("protocol"),net=v("network"),sec=v("security"),sniff=v("sniffing"),cert=v("cert_source");var udp=(proto==="tuic"||proto==="hysteria2");switch(c){case "xrayonly":return !udp;case "hostpath":return ["ws","xhttp","httpupgrade"].indexOf(net)>=0;case "wsonly":return net==="ws";case "xhttponly":return net==="xhttp";case "grpconly":return net==="grpc";case "tlsonly":return sec==="tls";case "tlsreality":return sec==="tls"||sec==="reality";case "realityonly":return sec==="reality";case "certfile":return sec==="tls"&&cert==="file";case "flowonly":return proto==="vless"&&net==="tcp"&&(sec==="tls"||sec==="reality");case "sniffon":return sniff==="1";default:return true;}}function apply(){f.querySelectorAll("[data-cond]").forEach(function(el){var on=show(el.getAttribute("data-cond"));el.style.display=on?"":"none";el.querySelectorAll("input,select,textarea").forEach(function(i){i.disabled=!on;});});}["protocol","network","security","sniffing","cert_source"].forEach(function(n){var e=f.querySelector("[name="+n+"]");if(e)e.addEventListener("change",apply);});apply();})();</script>';
}
function tp_user_form($csrf,$kind,$u=null){
 $edit=$u!==null; $v=function($k,$d='')use($u){ return $u[$k]??$d; };
 echo '<form class="ibform" method="post"><input type="hidden" name="csrf" value="'.tp_e($csrf).'">';
 if($edit){ echo '<input type="hidden" name="action" value="edit"><input type="hidden" name="id" value="'.(int)$u['id'].'"><input type="hidden" name="kind" value="'.tp_e($kind).'">'; }
 else echo '<input type="hidden" name="action" value="create"><input type="hidden" name="kind" value="'.tp_e($kind).'">';
 echo '<section class="ibsec"><h3>Básico</h3>';
 if(!$edit) tp_ib_field('Usuario','<input name="username" placeholder="usuario" required>');
 if($kind==='ssh') tp_ib_field($edit?'Nueva contraseña':'Contraseña','<input name="password" placeholder="'.($edit?'nueva clave (opcional)':'contraseña').'">');
 else {
   $uuidVal = $edit ? $v('uuid') : tp_uuid(); // prellenado aleatorio visible, editable/borrable
   tp_ib_field('UUID (de la app o generado)','<span class="uuidrow"><input id="tp-uuid" name="uuid" placeholder="pega el UUID de TURBO-VPN" value="'.tp_e($uuidVal).'" autocomplete="off" autocapitalize="none" spellcheck="false">'
     .'<button type="button" onclick="tpNewUuid()">🎲 Generar otro</button>'
     .'<button type="button" onclick="tpPasteUuid()">📋 Pegar</button></span>'
     .'<script>function tpNewUuid(){var b=new Uint8Array(16);crypto.getRandomValues(b);b[6]=(b[6]&15)|64;b[8]=(b[8]&63)|128;var h=[...b].map(x=>x.toString(16).padStart(2,"0")).join("");document.getElementById("tp-uuid").value=h.slice(0,8)+"-"+h.slice(8,12)+"-"+h.slice(12,16)+"-"+h.slice(16,20)+"-"+h.slice(20);}'
     .'async function tpPasteUuid(){try{var t=await navigator.clipboard.readText();if(t)document.getElementById("tp-uuid").value=t.trim();}catch(e){document.getElementById("tp-uuid").focus();}}</script>');
   echo '<p><small>'.($edit?'Este es el UUID que establece la aplicación: bórralo y pega el de TURBO-VPN para activarlo aquí, o genera otro. Días, GB y estado se conservan.':'Viene uno aleatorio ya puesto: déjalo así, genera otro, o bórralo y pega el UUID que muestra TURBO-VPN para activar ese equipo.').'</small></p>';
   tp_ib_field('Protocolo',tp_ib_select('protocol',['vless'=>'VLESS','vmess'=>'VMess','trojan'=>'Trojan','shadowsocks'=>'Shadowsocks','tuic'=>'TUIC','hysteria2'=>'Hysteria2'],$v('protocol','vless')));
   tp_ib_field('Puerto','<input name="port" type="number" placeholder="puerto" value="'.tp_e($v('port')).'">');
   { $opts=['0'=>'— sin inbound —']; foreach(tp_inbounds() as $ib) $opts[(string)$ib['id']]=$ib['tag'].' '.strtoupper($ib['protocol']).' :'.$ib['port'].(in_array($ib['protocol'],['tuic','hysteria2'],true)?' UDP':'');
     tp_ib_field('Inbound',tp_ib_select('inbound_id',$opts,(string)($u['inbound_id']??0))); }
 }
 if($edit) tp_ib_field('Estado',tp_ib_select('status',['active'=>'Activo','disabled'=>'Desactivado'],($u['status']==='active'?'active':'disabled')));
 echo '</section><section class="ibsec"><h3>Contacto</h3>';
 tp_ib_field('Correo','<input name="email" placeholder="correo" value="'.tp_e($v('email')).'">');
 tp_ib_field('Teléfono','<input name="phone" placeholder="teléfono" value="'.tp_e($v('phone')).'">');
 tp_ib_field('Descripción','<input name="description" placeholder="descripción" value="'.tp_e($v('description')).'">');
 echo '</section><section class="ibsec"><h3>Límites y vencimiento</h3>';
 tp_ib_field('Conexiones simultáneas','<input name="limit_conn" type="number" value="'.tp_e($v('limit_conn',1)).'"'.($edit?'':' min="1"').'>');
 if(!$edit){
   tp_ib_field('Días','<input name="days" type="number" value="30" min="0">');
   echo '<label class="ibcheck"><input type="checkbox" name="start_on_connect" value="1"> vence desde la primera conexión</label>';
 }
 tp_ib_field('Fecha de vencimiento','<input name="end_date" type="date" value="'.tp_e($v('end_date')).'">');
 tp_ib_field('GB (0 = sin límite)','<input name="gb" type="number" value="'.tp_e($v('gb_limit',0)).'"'.($edit?'':' min="0"').'>');
 echo '</section><button class="ibsubmit">'.($edit?'Guardar':'Agregar').'</button></form>';
}


session_start();
$db = tp_db();
$uri = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);
$page = $_GET['page'] ?? 'dashboard';
$sub = $_GET['sub'] ?? 'general';

if ($uri === '/checkuser' || isset($_GET['uuid'])) {
    header('Content-Type: application/json');
    echo json_encode(tp_checkuser($_GET['uuid'] ?? '')); exit;
}
// API con token (equivalente a /api/{token}/... de XPanel)
if (preg_match('#^/api/([A-Za-z0-9_-]+)/(listuser|online|backup)(?:/(active|deactive|expired|all))?$#', $uri, $m)) {
    header('Content-Type: application/json');
    $st = $db->prepare("SELECT * FROM api_tokens WHERE token=?"); $st->execute([$m[1]]);
    $tok = $st->fetch();
    if (!$tok) { http_response_code(401); echo json_encode(['error'=>'token inválido']); exit; }
    if ($tok['allowed_ips'] && !in_array($_SERVER['REMOTE_ADDR'] ?? '', array_map('trim', explode(',', $tok['allowed_ips'])), true)) {
        http_response_code(403); echo json_encode(['error'=>'IP no permitida']); exit;
    }
    if ($m[2] === 'online') { echo json_encode(['online'=>tp_online_ssh()]); exit; }
    if ($m[2] === 'backup') { echo json_encode(['ok'=>true,'nota'=>'Usa Ajustes > Respaldo para descargar el respaldo']); exit; }
    $rows = $db->query("SELECT username,kind,protocol,end_date,gb_limit,traffic_used,status,email,phone,limit_conn FROM users ORDER BY id DESC")->fetchAll();
    foreach ($rows as &$r) $r['estado'] = tp_user_state($r);
    if (!empty($m[3]) && $m[3] !== 'all') {
        $want = ['active'=>'activo','deactive'=>'desactivado','expired'=>'vencido'][$m[3]];
        $rows = array_values(array_filter($rows, fn($r) => $r['estado'] === $want));
    }
    echo json_encode(['users'=>$rows], JSON_PRETTY_PRINT); exit;
}

if (empty($_SESSION['csrf'])) $_SESSION['csrf'] = bin2hex(random_bytes(16));
$csrf = $_SESSION['csrf'];
function csrf_ok(): bool { return hash_equals($_SESSION['csrf'] ?? '', $_POST['csrf'] ?? ''); }
$hasAdmin = (int)$db->query("SELECT COUNT(*) c FROM admins")->fetch()['c'] > 0;
$msg = $_SESSION['flash'] ?? ''; unset($_SESSION['flash']);
function flash(string $m): void { $_SESSION['flash'] = $m; }
function back(string $page, string $sub = ''): void {
    header('Location: /?page=' . urlencode($page) . ($sub ? '&sub=' . urlencode($sub) : '')); exit;
}
function valid_name(string $n): bool { return (bool)preg_match('/^[a-z][a-z0-9_-]{2,31}$/', $n); }

if ($_SERVER['REQUEST_METHOD'] === 'POST' && csrf_ok()) {
    $act = $_POST['action'] ?? '';
    if ($act === 'setup' && !$hasAdmin) {
        $u = trim($_POST['username'] ?? 'admin'); $p = $_POST['password'] ?? '';
        if (strlen($p) >= 8 && valid_name(strtolower($u))) {
            $db->prepare("INSERT INTO admins(username,pass_hash) VALUES(?,?)")->execute([strtolower($u), password_hash($p, PASSWORD_DEFAULT)]);
            $_SESSION['admin'] = strtolower($u); back('dashboard');
        } $msg = 'Usuario inválido o contraseña menor de 8 caracteres.';
    } elseif ($act === 'login') {
        $st = $db->prepare("SELECT * FROM admins WHERE username=?"); $st->execute([strtolower(trim($_POST['username'] ?? ''))]);
        $a = $st->fetch();
        if ($a && ($a['status'] ?? 'active') === 'active' && password_verify($_POST['password'] ?? '', $a['pass_hash'])) {
            $_SESSION['admin'] = $a['username']; back('dashboard');
        } $msg = 'Usuario o contraseña incorrectos, o cuenta desactivada.';
    } elseif (!empty($_SESSION['admin'])) {
        $id = (int)($_POST['id'] ?? 0);
        switch ($act) {
            case 'logout': session_destroy(); header('Location: /'); exit;
            case 'reboot': tp_queue('reboot'); flash('Reinicio encolado: lo ejecuta el cron de root en ≤5 min.'); back('dashboard');
            case 'create': case 'bulk': {
                $kind = ($_POST['kind'] ?? 'ssh') === 'uuid' ? 'uuid' : 'ssh';
                $days = max(0, (int)($_POST['days'] ?? 30));
                $startOn = !empty($_POST['start_on_connect']) ? 1 : 0;
                $end = ($days > 0 && !$startOn) ? date('Y-m-d', strtotime("+$days days")) : '';
                if (!empty($_POST['end_date'])) $end = $_POST['end_date'];
                $made = 0; $names = [];
                if ($act === 'bulk') {
                    $count = min(200, max(1, (int)($_POST['count'] ?? 1)));
                    $prefix = strtolower(trim($_POST['prefix'] ?? 'user'));
                    $start = max(1, (int)($_POST['start'] ?? 1));
                    for ($i = 0; $i < $count; $i++) $names[] = $prefix . ($start + $i);
                } else $names[] = strtolower(trim($_POST['username'] ?? ''));
                $pastedUuid = strtolower(trim($_POST['uuid'] ?? ''));
                if ($act === 'create' && $kind === 'uuid' && $pastedUuid !== '') {
                    if (!tp_valid_uuid($pastedUuid)) { flash('UUID inválido: pega el UUID completo de la app, genera uno con el botón o déjalo vacío.'); back('singbox'); }
                    if (tp_uuid_taken($pastedUuid)) { flash('Ese UUID ya está en otro usuario: no se creó. Edita ese usuario o pega otro UUID.'); back('singbox'); }
                }
                foreach ($names as $name) {
                    if (!valid_name($name)) continue;
                    $pass = $_POST['password'] ?? '';
                    if ($pass === '') $pass = substr(bin2hex(random_bytes(6)), 0, (int)($_POST['pass_len'] ?? 8));
                    try {
                        $db->prepare("INSERT INTO users(kind,username,password,uuid,end_date,gb_limit,email,phone,description,limit_conn,protocol,port,start_on_connect,valid_days,inbound_id) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)")
                           ->execute([$kind, $name, $pass, $kind === 'uuid' ? (($act === 'create' && $pastedUuid !== '') ? $pastedUuid : tp_uuid()) : '', $end,
                               max(0,(int)($_POST['gb'] ?? 0)), trim($_POST['email'] ?? ''), trim($_POST['phone'] ?? ''),
                               trim($_POST['description'] ?? ''), max(1,(int)($_POST['limit_conn'] ?? 1)),
                               $_POST['protocol'] ?? 'vless', (int)($_POST['port'] ?? 0), $startOn, $days, (int)($_POST['inbound_id'] ?? 0)]);
                        $made++;
                    } catch (Throwable $e) {}
                }
                if ($kind==='uuid') tp_sync_queue(); flash($made ? "Creados: $made usuario(s). Se aplica a Xray en ≤1 min." : 'No se creó ninguno (nombre inválido o repetido).');
                back($kind === 'uuid' ? 'singbox' : 'users');
            }
            case 'edit': {
                $st = $db->prepare("SELECT * FROM users WHERE id=?"); $st->execute([$id]); $u = $st->fetch();
                if ($u) {
                    $newUuid = $u['uuid'];
                    if (($u['kind'] ?? '') === 'uuid' && isset($_POST['uuid'])) {
                        $cand = strtolower(trim($_POST['uuid']));
                        if ($cand === '') { flash('El UUID no puede quedar vacío: pega el UUID de la app o usa «Nuevo UUID».'); back('singbox'); }
                        if (!tp_valid_uuid($cand)) { flash('UUID de la app inválido: no se guardó nada. Pega el UUID completo de TURBO-VPN.'); back('singbox'); }
                        if (tp_uuid_taken($cand, $id)) { flash('Ese UUID ya está en otro usuario: no se guardó nada.'); back('singbox'); }
                        $newUuid = $cand;
                    }
                    $pass = ($_POST['password'] ?? '') !== '' ? $_POST['password'] : $u['password'];
                    $db->prepare("UPDATE users SET password=?,uuid=?,email=?,phone=?,description=?,limit_conn=?,gb_limit=?,end_date=?,protocol=?,port=?,status=?,inbound_id=? WHERE id=?")
                       ->execute([$pass, $newUuid, trim($_POST['email'] ?? ''), trim($_POST['phone'] ?? ''), trim($_POST['description'] ?? ''),
                           max(1,(int)($_POST['limit_conn'] ?? 1)), max(0,(int)($_POST['gb'] ?? 0)), $_POST['end_date'] ?? '',
                           $_POST['protocol'] ?? $u['protocol'], (int)($_POST['port'] ?? 0),
                           ($_POST['status'] ?? 'active') === 'active' ? 'active' : 'disabled', (int)($_POST['inbound_id'] ?? $u['inbound_id'] ?? 0), $id]);
                    flash('Usuario actualizado. Se aplica a Xray en ≤1 min.'); tp_sync_queue();
                }
                back(($_POST['kind'] ?? 'ssh') === 'uuid' ? 'singbox' : 'users');
            }
            case 'renew': case 'renew_bulk': {
                $days = max(1, (int)($_POST['days'] ?? 30));
                $ids = $act === 'renew' ? [$id] : array_map('intval', $_POST['ids'] ?? []);
                foreach ($ids as $uid) {
                    $st = $db->prepare("SELECT end_date FROM users WHERE id=?"); $st->execute([$uid]);
                    $cur = $st->fetch()['end_date'] ?? '';
                    $base = (!empty($_POST['from_today']) || !$cur || $cur < date('Y-m-d')) ? date('Y-m-d') : $cur;
                    $db->prepare("UPDATE users SET end_date=?, status='active' WHERE id=?")
                       ->execute([date('Y-m-d', strtotime("$base +$days days")), $uid]);
                    if (!empty($_POST['reset_traffic'])) $db->prepare("UPDATE users SET traffic_used=0 WHERE id=?")->execute([$uid]);
                }
                flash('Renovado(s) +' . $days . ' días.'); tp_sync_queue();
                back(($_POST['kind'] ?? 'ssh') === 'uuid' ? 'singbox' : 'users');
            }
            case 'toggle':
                tp_sync_queue();
                $db->prepare("UPDATE users SET status=CASE status WHEN 'active' THEN 'disabled' ELSE 'active' END WHERE id=?")->execute([$id]);
                back(($_POST['kind'] ?? 'ssh') === 'uuid' ? 'singbox' : 'users');
            case 'reset_traffic':
                $db->prepare("UPDATE users SET traffic_used=0 WHERE id=?")->execute([$id]); flash('Tráfico reiniciado.');
                back(($_POST['kind'] ?? 'ssh') === 'uuid' ? 'singbox' : 'users');
            case 'delete': case 'delete_bulk': case 'delete_all': {
                if ($act === 'delete') $db->prepare("DELETE FROM users WHERE id=?")->execute([$id]);
                elseif ($act === 'delete_all') $db->prepare("DELETE FROM users WHERE kind=?")->execute([($_POST['kind'] ?? 'ssh') === 'uuid' ? 'uuid' : 'ssh']);
                else foreach (array_map('intval', $_POST['ids'] ?? []) as $uid) $db->prepare("DELETE FROM users WHERE id=?")->execute([$uid]);
                flash('Borrado(s).'); tp_sync_queue();
                back(($_POST['kind'] ?? 'ssh') === 'uuid' ? 'singbox' : 'users');
            }
            case 'newuuid':
                $db->prepare("UPDATE users SET uuid=? WHERE id=? AND kind='uuid'")->execute([tp_uuid(), $id]);
                flash('Nuevo UUID generado.'); tp_sync_queue(); back('singbox');
            case 'ib_create': case 'ib_edit': {
                $tag = preg_replace('/[^A-Za-z0-9_-]/', '-', trim($_POST['tag'] ?? ''));
                $port = (int)($_POST['port'] ?? 0);
                $ibProto = in_array($_POST['protocol'] ?? 'vless', ['vless','vmess','trojan','shadowsocks','tuic','hysteria2'], true) ? $_POST['protocol'] : 'vless';
                $vals = [$tag, $ibProto, $port,
                    in_array($ibProto, ['tuic','hysteria2'], true) ? 'udp' : ($_POST['network'] ?? 'xhttp'),
                    in_array($ibProto, ['tuic','hysteria2'], true) ? 'tls' : ($_POST['security'] ?? 'none'), trim($_POST['host'] ?? ''), '/' . ltrim(trim($_POST['path'] ?? '/'), '/'),
                    $_POST['mode'] ?? 'packet-up', trim($_POST['reality_dest'] ?? 'www.microsoft.com:443'),
                    in_array($_POST['fingerprint'] ?? 'chrome', ['chrome','firefox','safari','ios','android','edge','randomized','none'], true) ? $_POST['fingerprint'] : 'chrome',
                    in_array($_POST['alpn'] ?? '', ['','h2','http/1.1','h2,http/1.1'], true) ? $_POST['alpn'] : '',
                    trim($_POST['sni'] ?? ''), trim($_POST['service_name'] ?? ''),
                    in_array($_POST['flow'] ?? '', ['','xtls-rprx-vision'], true) ? $_POST['flow'] : '',
                    (int)($_POST['allow_insecure'] ?? 1), (int)($_POST['sniffing'] ?? 0),
                    in_array($_POST['tls_min'] ?? '', ['','1.2','1.3'], true) ? $_POST['tls_min'] : '',
                    in_array($_POST['tls_max'] ?? '', ['','1.2','1.3'], true) ? $_POST['tls_max'] : '',
                    trim($_POST['listen'] ?? ''), trim($_POST['share_addr'] ?? ''), max(0,(int)($_POST['total_gb'] ?? 0)),
                    in_array($_POST['traffic_reset'] ?? 'never', ['never','daily','weekly','monthly'], true) ? $_POST['traffic_reset'] : 'never',
                    max(0,(int)($_POST['ws_heartbeat'] ?? 0)), trim($_POST['ws_headers'] ?? ''), (int)($_POST['accept_proxy'] ?? 0),
                    in_array($_POST['cert_source'] ?? 'self', ['self','letsencrypt','file'], true) ? $_POST['cert_source'] : 'self',
                    trim($_POST['cert_file'] ?? ''), trim($_POST['key_file'] ?? ''),
                    trim($_POST['cipher_suites'] ?? ''), trim($_POST['curve_prefs'] ?? ''),
                    (int)($_POST['reject_unknown_sni'] ?? 0), max(0,(int)($_POST['ocsp_stapling'] ?? 0)),
                    trim($_POST['sniff_dest'] ?? 'http,tls,quic') ?: 'http,tls,quic',
                    (int)($_POST['sniff_metadata'] ?? 0), (int)($_POST['sniff_route'] ?? 0),
                    trim($_POST['sniff_excluded_ip'] ?? ''), trim($_POST['sniff_excluded_domain'] ?? ''),
                    (($_POST['status'] ?? 'active') === 'active' ? 'active' : 'disabled')];
                if ($tag === '' || $port < 1 || $port > 65535) { flash('Inbound: nombre o puerto inválido.'); back('inbounds'); }
                $dup = $db->prepare("SELECT COUNT(*) c FROM inbounds WHERE port=? AND id<>? AND protocol NOT IN ('tuic','hysteria2')");
                $dup->execute([$port, $act === 'ib_edit' ? $id : 0]);
                if (!in_array($ibProto, ['tuic','hysteria2'], true) && (int)$dup->fetch()['c'] > 0) { flash('Ese puerto TCP ya lo usa otro inbound del panel. Elige otro.'); back('inbounds'); }
                if (!in_array($ibProto, ['tuic','hysteria2'], true)) {
                    $conf = tp_port_conflict($port, $act === 'ib_edit' ? $id : 0);
                    if ($conf !== '') { flash('No se guardó: ' . $conf . '. Xray no podría escuchar ahí y el usuario no conectaría. Usa un puerto libre, ej. ' . tp_free_port_hint() . ', o apaga ese servicio en XRAYPRO.'); back('inbounds'); }
                }
                try {
                    if ($act === 'ib_create')
                        $db->prepare("INSERT INTO inbounds(tag,protocol,port,network,security,host,path,mode,reality_dest,fingerprint,alpn,sni,service_name,flow,allow_insecure,sniffing,tls_min,tls_max,listen,share_addr,total_gb,traffic_reset,ws_heartbeat,ws_headers,accept_proxy,cert_source,cert_file,key_file,cipher_suites,curve_prefs,reject_unknown_sni,ocsp_stapling,sniff_dest,sniff_metadata,sniff_route,sniff_excluded_ip,sniff_excluded_domain,status) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)")->execute($vals);
                    else { $vals[] = $id;
                        $db->prepare("UPDATE inbounds SET tag=?,protocol=?,port=?,network=?,security=?,host=?,path=?,mode=?,reality_dest=?,fingerprint=?,alpn=?,sni=?,service_name=?,flow=?,allow_insecure=?,sniffing=?,tls_min=?,tls_max=?,listen=?,share_addr=?,total_gb=?,traffic_reset=?,ws_heartbeat=?,ws_headers=?,accept_proxy=?,cert_source=?,cert_file=?,key_file=?,cipher_suites=?,curve_prefs=?,reject_unknown_sni=?,ocsp_stapling=?,sniff_dest=?,sniff_metadata=?,sniff_route=?,sniff_excluded_ip=?,sniff_excluded_domain=?,status=? WHERE id=?")->execute($vals); }
                    tp_sync_queue(); flash('Inbound guardado. Se aplica en ≤1 min (Xray o sing-box según el protocolo).');
                } catch (Throwable $e) { flash('No se guardó: nombre repetido o puerto en uso.'); }
                back('inbounds');
            }
            case 'ib_toggle':
                $db->prepare("UPDATE inbounds SET status=CASE status WHEN 'active' THEN 'disabled' ELSE 'active' END WHERE id=?")->execute([$id]);
                tp_sync_queue(); back('inbounds');
            case 'ib_delete':
                $db->prepare("UPDATE users SET inbound_id=0 WHERE inbound_id=?")->execute([$id]);
                $db->prepare("DELETE FROM inbounds WHERE id=?")->execute([$id]);
                tp_sync_queue(); flash('Inbound borrado. Se aplica en ≤1 min.'); back('inbounds');
            case 'kill_user': tp_queue('kill_user', preg_replace('/[^a-z0-9_-]/', '', strtolower($_POST['username'] ?? '')));
                flash('Desconexión encolada (cron de root ≤5 min).'); back('online');
            case 'kill_pid': tp_queue('kill_pid', (string)(int)($_POST['pid'] ?? 0));
                flash('Cierre de sesión encolado (cron de root ≤5 min).'); back('online');
            case 'manager_create': {
                $n = strtolower(trim($_POST['username'] ?? ''));
                if (valid_name($n) && strlen($_POST['password'] ?? '') >= 8) {
                    try { $db->prepare("INSERT INTO admins(username,pass_hash) VALUES(?,?)")->execute([$n, password_hash($_POST['password'], PASSWORD_DEFAULT)]); flash('Administrador creado.'); }
                    catch (Throwable $e) { flash('Ese administrador ya existe.'); }
                } else flash('Nombre inválido o contraseña menor de 8.');
                back('managers');
            }
            case 'manager_toggle':
                $db->prepare("UPDATE admins SET status=CASE status WHEN 'active' THEN 'disabled' ELSE 'active' END WHERE id=? AND username<>?")->execute([$id, $_SESSION['admin']]);
                back('managers');
            case 'manager_delete':
                $db->prepare("DELETE FROM admins WHERE id=? AND username<>?")->execute([$id, $_SESSION['admin']]);
                flash('Administrador borrado.'); back('managers');
            case 'manager_edit': {
                if (strlen($_POST['password'] ?? '') >= 8)
                    $db->prepare("UPDATE admins SET pass_hash=? WHERE id=?")->execute([password_hash($_POST['password'], PASSWORD_DEFAULT), $id]);
                flash('Contraseña actualizada.'); back('managers');
            }
            case 'settings_save': {
                foreach ($_POST as $k => $v) if (str_starts_with($k, 'set_')) tp_set_setting(substr($k, 4), trim((string)$v));
                flash('Ajustes guardados.'); back('settings', $_POST['sub'] ?? 'general');
            }
            case 'api_create':
                $db->prepare("INSERT INTO api_tokens(token,description,allowed_ips) VALUES(?,?,?)")
                   ->execute([bin2hex(random_bytes(20)), trim($_POST['description'] ?? ''), trim($_POST['allowed_ips'] ?? '')]);
                flash('Token API creado.'); back('settings', 'api');
            case 'api_renew':
                $db->prepare("UPDATE api_tokens SET token=? WHERE id=?")->execute([bin2hex(random_bytes(20)), $id]);
                flash('Token renovado.'); back('settings', 'api');
            case 'api_delete':
                $db->prepare("DELETE FROM api_tokens WHERE id=?")->execute([$id]); flash('Token borrado.'); back('settings', 'api');
            case 'block_add':
                try { $db->prepare("INSERT INTO blocked_ips(ip,note) VALUES(?,?)")->execute([trim($_POST['ip'] ?? ''), trim($_POST['note'] ?? '')]); } catch (Throwable $e) {}
                flash('IP registrada para bloqueo (lo aplica el cron de root).'); tp_queue('block_ips'); back('settings', 'block');
            case 'block_delete':
                $db->prepare("DELETE FROM blocked_ips WHERE id=?")->execute([$id]); tp_queue('block_ips'); back('settings', 'block');
            case 'ipadapter_add':
                $db->prepare("INSERT INTO ip_adapters(domain,ip,note) VALUES(?,?,?)")->execute([trim($_POST['domain'] ?? ''), trim($_POST['ip'] ?? ''), trim($_POST['note'] ?? '')]);
                flash('IP/dominio agregado.'); back('settings', 'ipadapter');
            case 'ipadapter_toggle':
                $db->prepare("UPDATE ip_adapters SET status=CASE status WHEN 'active' THEN 'disabled' ELSE 'active' END WHERE id=?")->execute([$id]);
                back('settings', 'ipadapter');
            case 'ipadapter_delete':
                $db->prepare("DELETE FROM ip_adapters WHERE id=?")->execute([$id]); back('settings', 'ipadapter');
            case 'backup_make': {
                $dir = __DIR__ . '/data/backups'; @mkdir($dir, 0775, true);
                $name = 'turbopanel-' . date('Ymd-His') . '.sqlite';
                $db->exec("VACUUM INTO " . $db->quote($dir . '/' . $name));
                flash('Respaldo creado: ' . $name); back('settings', 'backup');
            }
            case 'backup_delete': {
                $f = __DIR__ . '/data/backups/' . basename($_POST['name'] ?? '');
                if (is_file($f)) unlink($f);
                flash('Respaldo borrado.'); back('settings', 'backup');
            }
            case 'backup_restore': {
                $f = __DIR__ . '/data/backups/' . basename($_POST['name'] ?? '');
                $target = getenv('TURBOPANEL_DB') ?: __DIR__ . '/data/turbopanel.sqlite';
                if (is_file($f)) { copy($target, $target . '.antes-restaurar'); copy($f, $target); flash('Respaldo restaurado.'); }
                back('settings', 'backup');
            }
        }
    }
}

if (!empty($_SESSION['admin']) && in_array($uri, ['/export/xray','/export/singbox'], true)) {
    header('Content-Type: application/json');
    $rows = $db->query("SELECT * FROM users WHERE kind='uuid'")->fetchAll();
    $out = [];
    foreach ($rows as $r) {
        if (tp_user_state($r) !== 'activo') continue;
        $out[] = $uri === '/export/xray'
            ? ['id' => $r['uuid'], 'email' => $r['username']]
            : ['name' => $r['username'], 'uuid' => $r['uuid'], 'protocol' => $r['protocol']];
    }
    echo json_encode($uri === '/export/xray' ? ['clients' => $out] : ['users' => $out], JSON_PRETTY_PRINT); exit;
}
if (!empty($_SESSION['admin']) && $uri === '/backup/dl') {
    $f = __DIR__ . '/data/backups/' . basename($_GET['name'] ?? '');
    if (is_file($f)) {
        header('Content-Type: application/octet-stream');
        header('Content-Disposition: attachment; filename="' . basename($f) . '"');
        readfile($f); exit;
    }
    http_response_code(404); exit('No existe');
}
?>
<!doctype html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>TURBO PANEL</title><style>
*{box-sizing:border-box}body{font-family:system-ui;background:#0b0f17;color:#e8edf5;margin:0}
body.light{background:#f2f4f8;color:#17202e}body.light .side,body.light .card{background:#fff;color:#17202e}
.layout{display:flex;min-height:100vh}.side{width:230px;background:#101827;border-right:1px solid #26334a;padding:18px;position:sticky;top:0;height:100vh}
.logo{color:#f5c542;font-size:22px;font-weight:800}.side a{display:block;color:inherit;text-decoration:none;padding:10px 12px;border-radius:10px;margin:4px 0}
.side a.on,.side a:hover{background:rgba(245,197,66,.15);color:#f5c542}.side .grp{color:#8fa3bd;font-size:12px;margin:14px 6px 4px;text-transform:uppercase}
main{flex:1;padding:20px;min-width:0}.top{display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap}
.card{background:rgba(255,255,255,.05);border:1px solid rgba(255,255,255,.12);border-radius:18px;padding:20px;margin:14px 0}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:12px}.stat{font-size:28px;font-weight:800;color:#f5c542}
input,select,button,textarea{padding:9px 11px;border-radius:10px;border:1px solid #33415c;background:#121a29;color:#e8edf5;margin:3px}
body.light input,body.light select,body.light textarea{background:#fff;color:#17202e}
button{background:#f5c542;color:#111;font-weight:700;cursor:pointer;border:0}button.ghost{background:#26334a;color:#e8edf5}
table{width:100%;border-collapse:collapse;margin-top:12px}td,th{padding:8px;border-bottom:1px solid #26334a;text-align:left;font-size:14px;word-break:break-all}
.msg{background:#17351f;color:#c9f5d2;padding:10px;border-radius:10px;margin:10px 0}.off{color:#ff7b7b}.on{color:#7be495}.warn{color:#ffd97a}
form.inline{display:inline}code{color:#ffd97a}.tabs a{display:inline-block;padding:8px 12px;border:1px solid #33415c;border-radius:999px;margin:3px;color:inherit;text-decoration:none}
.tabs a.on{background:#f5c542;color:#111;font-weight:700}details{margin:10px 0}summary{cursor:pointer;color:#f5c542;font-weight:700}
.bar{height:10px;background:#26334a;border-radius:99px;overflow:hidden}.bar i{display:block;height:100%;background:#f5c542}
.ibform{max-width:560px;margin:8px auto}
.ibsec{background:#101827;border:1px solid #2b3a55;border-radius:20px;padding:18px;margin:14px 0}
body.light .ibsec{background:#fff}
.ibsec h3{color:#f5c542;margin:0 0 6px;font-size:20px}
.ibfield{display:block;margin:12px 0 0}
.ibfield>span{display:block;color:#9fb0c7;font-size:12px;font-weight:800;letter-spacing:.06em;text-transform:uppercase;margin:0 0 6px}
.ibfield input,.ibfield select{width:100%;margin:0;padding:13px 14px;border-radius:13px;font-size:16px;background:#161f31}
body.light .ibfield input,body.light .ibfield select{background:#fff}
.ibfield>span.uuidrow{display:flex;gap:8px;text-transform:none;letter-spacing:0}
.uuidrow input{flex:1;min-width:0}
.uuidrow button{flex:0 0 auto;padding:0 14px;border-radius:13px;font-weight:700}
.ibcheck{display:flex;gap:10px;align-items:center;margin:14px 0 0;font-size:15px}.ibcheck input{width:20px;height:20px;margin:0}
.ibsubmit{width:100%;padding:15px;border-radius:15px;font-size:17px;margin-top:4px}
.syncpill{display:block;background:#123524;border:1px solid #1f6b45;color:#5eeaa0;border-radius:12px;padding:11px 14px;font-weight:700;margin:10px 0}
td .ibform{width:min(520px,86vw)}
.ibwrap{overflow-x:auto}
button,input,select,summary{min-height:44px}.copybtn{font-size:15px;padding:11px 16px;border-radius:12px;margin:6px 4px 2px 0}
.side a{min-height:48px;display:flex;align-items:center;font-size:16px}.side a.on{background:#f5c542;color:#111;font-weight:800}
.tabs{display:flex;flex-wrap:wrap;gap:6px;margin:10px 0}.tabs a{min-height:44px;display:inline-flex;align-items:center;font-size:15px}
.submenu a{background:rgba(245,197,66,.10);border-color:rgba(245,197,66,.45);color:#ffd97a;font-weight:700}
.card{overflow-x:auto}details summary{padding:10px 4px;font-size:17px}
/* v5: usuarios en tarjetas, acciones en lote ordenadas, copiar con plan B */
.bulkbar{display:flex;flex-wrap:wrap;gap:8px;align-items:center}
.bulkbar .bulkdays{display:flex;align-items:center;gap:6px;font-weight:700}
.bulkbar input[name=days]{width:76px;margin:0}
.bulkbar button{flex:1 1 150px;padding:12px 14px;border-radius:12px;white-space:normal}
.usergrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(300px,1fr));gap:12px;margin-top:12px}
.ucard{background:#101827;border:1px solid #2b3a55;border-radius:18px;padding:16px;min-width:0}
body.light .ucard{background:#fff}
.ucard .uhead{display:flex;align-items:center;gap:10px}
.ucard .uhead input[type=checkbox]{width:24px;height:24px;margin:0;flex:0 0 auto}
.ucard .uname{font-size:19px;font-weight:800;overflow-wrap:anywhere}
.ucard .udesc{color:#8fa3bd;font-size:13px;overflow-wrap:anywhere}
.pill{margin-left:auto;flex:0 0 auto;padding:5px 11px;border-radius:999px;font-size:13px;font-weight:800;background:rgba(123,228,149,.15);color:#7be495}
.pill.off{background:rgba(255,123,123,.15);color:#ff7b7b}
.umeta{display:grid;grid-template-columns:1fr 1fr;gap:8px 12px;margin:12px 0}
.umeta div{min-width:0}.umeta span{display:block;color:#8fa3bd;font-size:11px;font-weight:800;text-transform:uppercase;letter-spacing:.05em}
.umeta b{font-size:15px;overflow-wrap:anywhere}.umeta code{font-size:13px;overflow-wrap:anywhere}
.ubtns{display:flex;flex-wrap:wrap;gap:8px;margin-top:10px}
.ubtns button{flex:1 1 130px;padding:12px 10px;border-radius:12px;font-size:15px;white-space:normal;margin:0}
.ubtns form{flex:1 1 130px;display:flex}.ubtns form button{flex:1}
.ubtns details{flex:1 1 100%;margin:0;min-width:0}.ubtns details summary{padding:12px 4px}
/* v6.2: editar/renovar dentro de la tarjeta no hereda el flex de botones */
.ubtns details form.ibform{display:block;flex:none;width:100%;max-width:100%;margin:8px 0}
.ubtns details .ibsec{display:block;width:100%}
.ubtns details .ibsubmit{display:block;width:100%;height:auto;min-height:52px;padding:15px}
@media(max-width:640px){
.ibform{max-width:100%}
.ibsec{padding:16px 14px}
.ibfield>span.uuidrow{flex-wrap:wrap}
.uuidrow input{flex:1 1 100%;width:100%}
.uuidrow button{flex:1 1 45%;min-height:48px;padding:12px 8px}
.umeta{grid-template-columns:1fr 1fr}
}
.copybtn{min-height:48px}
#tpToast{position:fixed;left:50%;bottom:22px;transform:translateX(-50%) translateY(20px);background:#17351f;color:#c9f5d2;border:1px solid #1f6b45;padding:13px 20px;border-radius:14px;font-weight:800;font-size:16px;opacity:0;pointer-events:none;transition:.25s;z-index:200;max-width:92vw;text-align:center}
#tpToast.show{opacity:1;transform:translateX(-50%)}
#tpCopyBox{position:fixed;inset:0;background:rgba(4,8,15,.72);z-index:190;display:none;align-items:flex-end;justify-content:center}
#tpCopyBox.show{display:flex}
#tpCopyBox .sheet{background:#101827;border:1px solid #2b3a55;border-radius:20px 20px 0 0;padding:18px;width:min(560px,100vw)}
#tpCopyBox h3{color:#f5c542;margin:0 0 6px}#tpCopyBox p{margin:0 0 10px;color:#c7d3e6}
#tpCopyText{width:100%;min-height:92px;margin:0;font-size:15px;overflow-wrap:anywhere}
#tpCopyBox .row{display:flex;gap:8px;margin-top:12px}#tpCopyBox .row button{flex:1;padding:13px;border-radius:12px;margin:0}
.topbar{display:none}
#navOverlay{display:none}
@media(max-width:1024px){
.layout{display:block}
.topbar{display:flex;align-items:center;gap:12px;position:sticky;top:0;z-index:60;background:#101827;border-bottom:1px solid #26334a;padding:10px 14px}
body.light .topbar{background:#fff}
.topbar .logo{font-size:19px}
#navBtn{width:48px;height:48px;border-radius:12px;font-size:22px;padding:0;margin:0;flex:0 0 auto}
.side{position:fixed;top:0;left:0;bottom:0;width:min(300px,84vw);height:100dvh;z-index:100;transform:translateX(-105%);transition:transform .25s ease;overflow-y:auto;box-shadow:0 0 40px rgba(0,0,0,.55)}
body.nav-open .side{transform:translateX(0)}
#navOverlay{display:block;position:fixed;inset:0;background:rgba(4,8,15,.6);z-index:90;opacity:0;pointer-events:none;transition:opacity .25s}
body.nav-open #navOverlay{opacity:1;pointer-events:auto}
main{padding:14px}.card{padding:14px;border-radius:16px;overflow-x:visible}
.usergrid{grid-template-columns:1fr}
table{min-width:640px}td,th{font-size:15px;padding:10px 8px}.top h2{font-size:22px}
.bulkbar button{flex:1 1 100%}
}
</style></head><body>
<?php if (!$hasAdmin || empty($_SESSION['admin'])): ?>
<div style="max-width:440px;margin:8vh auto" class="card">
<div class="logo">⚡ TURBO PANEL</div><p>Panel propio XRAYPRO / TURBO-VPN</p>
<?php if ($msg): ?><div class="msg"><?=tp_e($msg)?></div><?php endif; ?>
<?php if (!$hasAdmin): ?><h3>Crear administrador</h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="setup">
<input name="username" value="admin" required style="width:100%"><input name="password" type="password" placeholder="Contraseña 8+" required style="width:100%"><button style="width:100%">Crear y entrar</button></form>
<?php else: ?><h3>Entrar</h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="login">
<input name="username" placeholder="Usuario" required style="width:100%"><input name="password" type="password" placeholder="Contraseña" required style="width:100%"><button style="width:100%">Entrar</button></form>
<?php endif; ?></div>
<?php else:
$menu = ['dashboard'=>'📊 Panel','users'=>'👤 Usuarios SSH','singbox'=>'🧩 Usuarios V2Ray / UUID','inbounds'=>'🔌 Inbounds','online'=>'🟢 En línea','filtering'=>'🛡️ Estado de filtrado','managers'=>'👑 Administradores','settings'=>'⚙️ Ajustes','documents'=>'📄 Documentos'];
$menuGroups = ['Principal'=>['dashboard'],'Usuarios'=>['users','singbox','inbounds'],'Servidor'=>['online','filtering'],'Sistema'=>['managers','settings','documents']];
?>
<div class="topbar"><button type="button" id="navBtn" aria-label="Abrir menú">☰</button><div class="logo">⚡ TURBO PANEL</div></div>
<div id="navOverlay"></div>
<div class="layout"><aside class="side" id="sideNav"><div class="logo">⚡ TURBO PANEL</div><p style="color:#8fa3bd"><?=tp_e($_SESSION['admin'])?></p>
<nav class="mainnav"><?php foreach ($menuGroups as $grp=>$keys): ?><div class="grp"><?=$grp?></div><?php foreach ($keys as $k): ?><a class="<?=$page===$k?'on':''?>" <?=$page===$k?'aria-current="page"':''?> href="/?page=<?=$k?>"><?=$menu[$k]?></a><?php endforeach; endforeach; ?></nav>
<div class="grp">Exportar</div><a href="/export/xray">Clientes Xray JSON</a><a href="/export/singbox">Usuarios sing-box JSON</a>
<form method="post" onsubmit="return confirm('¿Reiniciar el servidor?')"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="reboot"><button class="ghost">↻ Reiniciar servidor</button></form>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="logout"><button>Salir</button></form>
</aside><main>
<div class="top"><h2 style="margin:0"><?=$menu[$page] ?? 'Panel'?></h2>
<button class="ghost" onclick="document.body.classList.toggle('light')">🌙/☀️ Tema</button></div>
<?php if ($msg): ?><div class="msg"><?=tp_e($msg)?></div><?php endif; ?>

<?php if ($page === 'dashboard'):
$s = tp_server_stats(); $all = $db->query("SELECT * FROM users")->fetchAll();
$count = fn($f) => count(array_filter($all, $f));
$memPct = $s['mem']['total'] ? round(100*$s['mem']['used']/$s['mem']['total']) : 0;
$diskPct = $s['disk_total'] ? round(100*$s['disk_used']/$s['disk_total']) : 0;
$traffic = array_sum(array_map(fn($u)=>(float)$u['traffic_used'], $all));
?>
<div class="grid">
<div class="card">CPU<div class="stat"><?=$s['cpu']?>%</div><div class="bar"><i style="width:<?=min(100,$s['cpu'])?>%"></i></div>Carga <?=implode(' · ', array_map(fn($v)=>round($v,2), $s['load']))?></div>
<div class="card">RAM<div class="stat"><?=$memPct?>%</div><div class="bar"><i style="width:<?=$memPct?>%"></i></div><?=round($s['mem']['used']/1048576,2)?> / <?=round($s['mem']['total']/1048576,2)?> GB</div>
<div class="card">Disco<div class="stat"><?=$diskPct?>%</div><div class="bar"><i style="width:<?=$diskPct?>%"></i></div><?=round($s['disk_used']/1073741824,1)?> / <?=round($s['disk_total']/1073741824,1)?> GB</div>
<div class="card">Servidor<div class="stat" style="font-size:18px"><?=tp_e($s['hostname'])?></div>PHP <?=tp_e($s['php'])?> · activo <?=floor($s['uptime']/86400)?>d <?=floor($s['uptime']%86400/3600)?>h</div>
<div class="card">Usuarios<div class="stat"><?=count($all)?></div>SSH <?=$count(fn($u)=>$u['kind']==='ssh')?> · sing-box/V2Ray <?=$count(fn($u)=>$u['kind']==='uuid')?></div>
<div class="card">Activos<div class="stat"><?=$count(fn($u)=>tp_user_state($u)==='activo')?></div>Desactivados <?=$count(fn($u)=>tp_user_state($u)==='desactivado')?> · Vencidos <?=$count(fn($u)=>tp_user_state($u)==='vencido')?></div>
<div class="card">En línea<div class="stat"><?=count(tp_online_ssh())?></div>sesiones SSH</div>
<div class="card">Tráfico registrado<div class="stat"><?=round($traffic,2)?> GB</div>CheckUser puerto 89 activo</div>
</div>
<div class="card"><h3>15 usuarios de mayor uso</h3><table><tr><th>Usuario</th><th>Tipo</th><th>Tráfico</th><th>Límite</th><th>Vence</th><th>Estado</th></tr>
<?php foreach ($db->query("SELECT * FROM users ORDER BY traffic_used DESC LIMIT 15") as $u): ?>
<tr><td><?=tp_e($u['username'])?></td><td><?=tp_e($u['kind'])?></td><td><?=round((float)$u['traffic_used'],2)?> GB</td><td><?=$u['gb_limit']?:'∞'?> GB</td><td><?=tp_e($u['end_date']?:'sin vencimiento')?></td><td><?=tp_user_state($u)?></td></tr>
<?php endforeach; ?></table></div>

<?php elseif ($page === 'users' || $page === 'singbox'):
$kind = $page === 'singbox' ? 'uuid' : 'ssh';
$q = trim($_GET['q'] ?? ''); $sort = $_GET['sort'] ?? 'all';
$st = $db->prepare("SELECT * FROM users WHERE kind=? AND (username LIKE ? OR email LIKE ?) ORDER BY id DESC");
$st->execute([$kind, "%$q%", "%$q%"]); $users = $st->fetchAll();
if ($sort !== 'all') $users = array_values(array_filter($users, fn($u)=>tp_user_state($u)===$sort));
$host = tp_setting('domain', $_SERVER['HTTP_HOST'] ?? 'servidor');
?>
<div class="card"><form method="get"><input type="hidden" name="page" value="<?=$page?>">
<input name="q" value="<?=tp_e($q)?>" placeholder="Buscar usuario o correo">
<select name="sort"><?php foreach (['all'=>'Todos','activo'=>'Activos','desactivado'=>'Desactivados','vencido'=>'Vencidos','tráfico agotado'=>'Tráfico agotado'] as $k=>$v): ?>
<option value="<?=$k?>" <?=$sort===$k?'selected':''?>><?=$v?></option><?php endforeach; ?></select><button>Buscar</button></form>

<div class="tabs submenu"><a href="#nuevo">➕ Nuevo usuario</a><a href="#lote">👥 Crear en lote</a><a href="#lista">📋 Lista<?=$kind==='uuid'?' · Copiar link / UUID':''?></a></div>
<details open id="nuevo"><summary>➕ Nuevo usuario <?=$kind==='uuid'?'V2Ray / UUID':'SSH'?></summary><?php tp_user_form($csrf,$kind); ?></details>

<details id="lote"><summary>👥 Crear en lote</summary>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="bulk"><input type="hidden" name="kind" value="<?=$kind?>">
<input name="count" type="number" value="10" min="1" max="200" title="cantidad">
<input name="prefix" placeholder="prefijo" value="user"><input name="start" type="number" value="1" title="número inicial">
<input name="password" placeholder="clave (vacío=aleatoria)"><input name="pass_len" type="number" value="8" title="largo clave">
<input name="limit_conn" type="number" value="1"><input name="days" type="number" value="30">
<input name="gb" type="number" value="0"><button>Crear lote</button></form></details>
</div>

<div class="card" id="lista">
<form class="bulkbar" id="bulkForm" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="kind" value="<?=$kind?>">
<span class="bulkdays">Acciones en lote · Días <input name="days" type="number" value="30"></span>
<button name="action" value="renew_bulk">Renovar seleccionados</button>
<button class="ghost" name="action" value="delete_bulk" onclick="return confirm('¿Borrar seleccionados?')">Borrar seleccionados</button>
<button class="ghost" name="action" value="delete_all" onclick="return confirm('¿Borrar TODOS estos usuarios?')">Borrar todos</button>
</form>
<div class="usergrid">
<?php foreach ($users as $u): $d = tp_days_left($u['end_date'] ?: null, 'active'); $state = tp_user_state($u);
$ibRow = null; if (!empty($u['inbound_id'])) { $q2 = $db->prepare("SELECT * FROM inbounds WHERE id=?"); $q2->execute([$u['inbound_id']]); $ibRow = $q2->fetch() ?: null; }
$protoLbl = strtoupper($ibRow['protocol'] ?? $u['protocol']);
$link = $kind==='uuid' ? tp_user_link($u, $ibRow, explode(':', $host)[0])
                       : ('ssh://' . $u['username'] . '@' . $host . ':' . tp_setting('ssh_port','22')); ?>
<article class="ucard">
<div class="uhead"><input type="checkbox" form="bulkForm" name="ids[]" value="<?=$u['id']?>" aria-label="Seleccionar <?=tp_e($u['username'])?>">
<div><div class="uname"><?=tp_e($u['username'])?></div><?php if (!empty($u['description'])): ?><div class="udesc"><?=tp_e($u['description'])?></div><?php endif; ?></div>
<span class="pill<?=$state==='activo'?'':' off'?>"><?=$state?></span></div>
<div class="umeta">
<?php if ($kind==='uuid'): ?>
<div><span>Protocolo</span><b><?=tp_e($protoLbl)?> · puerto <?=($ibRow['port'] ?? $u['port'])?:'-'?></b></div>
<div><span>UUID</span><code><?=tp_e(substr((string)$u['uuid'],0,8))?>…<?=tp_e(substr((string)$u['uuid'],-4))?></code></div>
<?php else: ?>
<div><span>Contraseña</span><code><?=tp_e($u['password'])?></code></div>
<div><span>Puerto SSH</span><b><?=tp_e(tp_setting('ssh_port','22'))?></b></div>
<?php endif; ?>
<div><span>Tráfico</span><b><?=round((float)$u['traffic_used'],2)?> / <?=$u['gb_limit']?:'∞'?> GB</b></div>
<div><span>Conexiones</span><b><?=$u['limit_conn']?></b></div>
<div><span>Días</span><b><?=$u['end_date']?$d:'∞'?></b></div>
<div><span>Vence</span><b><?=tp_e($u['end_date']?:'sin vencimiento')?></b></div>
<div><span>Registro</span><b><?=tp_e(substr((string)$u['created_at'],0,10))?></b></div>
<?php if (!empty($u['email']) || !empty($u['phone'])): ?><div><span>Contacto</span><b><?=tp_e(trim(($u['email']??'').' '.($u['phone']??'')))?></b></div><?php endif; ?>
</div>
<div class="ubtns">
<button type="button" class="copybtn" data-copy="<?=tp_e($link)?>" data-copy-label="link <?=$kind==='uuid'?tp_e($protoLbl):'SSH'?>">📋 Copiar link<?=$kind==='uuid'?' '.tp_e($protoLbl):''?></button>
<?php if ($kind==='uuid'): ?><button type="button" class="ghost copybtn" data-copy="<?=tp_e($u['uuid'])?>" data-copy-label="UUID">Copiar UUID</button><?php endif; ?>
<details><summary>✏️ Editar / Renovar</summary><?php tp_user_form($csrf,$kind,$u); ?><form class="ibform" method="post"><section class="ibsec"><h3>Renovar</h3><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="renew"><input type="hidden" name="id" value="<?=$u['id']?>"><input type="hidden" name="kind" value="<?=$kind?>"><?php tp_ib_field('Días','<input name="days" type="number" value="30">'); ?><label class="ibcheck"><input type="checkbox" name="from_today" value="1"> desde hoy</label><label class="ibcheck"><input type="checkbox" name="reset_traffic" value="1"> reiniciar tráfico</label></section><button class="ibsubmit">Renovar</button></form></details>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="toggle"><input type="hidden" name="id" value="<?=$u['id']?>"><input type="hidden" name="kind" value="<?=$kind?>"><button class="ghost"><?=$u['status']==='active'?'Desactivar':'Activar'?></button></form>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="reset_traffic"><input type="hidden" name="id" value="<?=$u['id']?>"><input type="hidden" name="kind" value="<?=$kind?>"><button class="ghost">Reiniciar tráfico</button></form>
<?php if ($kind==='uuid'): ?><form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="newuuid"><input type="hidden" name="id" value="<?=$u['id']?>"><button class="ghost">Nuevo UUID</button></form><?php endif; ?>
<form method="post" onsubmit="return confirm('¿Borrar usuario?')"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="delete"><input type="hidden" name="id" value="<?=$u['id']?>"><input type="hidden" name="kind" value="<?=$kind?>"><button>Borrar</button></form>
</div>
</article>
<?php endforeach; ?>
<?php if (!$users): ?><p>Sin usuarios todavía.</p><?php endif; ?>
</div></div>



<?php elseif ($page === 'inbounds'): $ibs = tp_inbounds(); $addr = tp_setting('domain', $_SERVER['HTTP_HOST'] ?? 'servidor'); $addr = explode(':', $addr)[0]; ?>
<div class="card"><p class="syncpill">✓ Sincronización con Xray: <b><?=tp_e(tp_setting('xray_sync','pendiente: el cron de root aplica en ≤1 min'))?></b><br>✓ TUIC/Hysteria2 (sing-box): <b><?=tp_e(tp_setting('singbox_sync','pendiente: el cron de root aplica en ≤1 min'))?></b></p>
<div class="tabs submenu"><a href="#nuevo-ib">➕ Nuevo inbound</a><a href="#lista-ib">📋 Lista de inbounds</a><a href="/?page=singbox">🧩 Usuarios V2Ray / UUID</a></div>
<details open id="nuevo-ib"><summary>➕ Nuevo inbound</summary><?php tp_ib_form($csrf); ?></details><div id="lista-ib"></div>
<table><tr><th>Nombre</th><th>Protocolo</th><th>Puerto</th><th>Red / Seguridad</th><th>Host / Path</th><th>Usuarios</th><th>Estado</th><th>Acciones</th></tr>
<?php foreach ($ibs as $ib): $n = $db->prepare("SELECT COUNT(*) c FROM users WHERE inbound_id=?"); $n->execute([$ib['id']]); ?>
<tr><td><b><?=tp_e($ib['tag'])?></b></td><td><?=strtoupper(tp_e($ib['protocol']))?></td><td><?=$ib['port']?><?=in_array($ib['protocol'],['tuic','hysteria2'],true)?' UDP':''?></td>
<td><?=tp_e($ib['network'])?> / <?=tp_e($ib['security'])?><br><small>fp <?=tp_e($ib['fingerprint']??'chrome')?> · alpn <?=tp_e(($ib['alpn']??'')?:'auto')?></small></td><td><?=tp_e($ib['host'])?><?=tp_e($ib['path'])?></td>
<td><?=$n->fetch()['c']?></td><td class="<?=$ib['status']==='active'?'on':'off'?>"><?=$ib['status']==='active'?'activo':'desactivado'?></td>
<td><details><summary>Editar</summary><?php tp_ib_form($csrf,$ib); ?></details>
<form class="inline" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="ib_toggle"><input type="hidden" name="id" value="<?=$ib['id']?>"><button class="ghost"><?=$ib['status']==='active'?'Desactivar':'Activar'?></button></form>
<form class="inline" method="post" onsubmit="return confirm('¿Borrar inbound? Sus usuarios quedan sin inbound.')"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="ib_delete"><input type="hidden" name="id" value="<?=$ib['id']?>"><button>Borrar</button></form>
</td></tr><?php endforeach; ?></table>
<p><small>Los usuarios se asignan a un inbound en Usuarios sing-box / V2Ray. El enlace de cada usuario sale listo para pegar en el Gen (Convertir enlace) o en TURBO-VPN. Vencidos y tráfico agotado se cortan solos al sincronizar.</small></p></div>

<?php elseif ($page === 'online'): $online = tp_online_ssh(); ?>
<div class="card"><h3>Usuarios en línea (SSH)</h3>
<?php if (!$online): ?><p>Sin sesiones SSH detectadas ahora.</p><?php endif; ?>
<table><tr><th>Usuario</th><th>Terminal</th><th>Desde</th><th>IP</th><th>Acción</th></tr>
<?php foreach ($online as $o): ?><tr><td><?=tp_e($o['username'])?></td><td><?=tp_e($o['tty'])?></td><td><?=tp_e($o['since'])?></td><td><?=tp_e($o['ip'])?></td>
<td><form class="inline" method="post" onsubmit="return confirm('¿Desconectar?')"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="kill_user"><input type="hidden" name="username" value="<?=tp_e($o['username'])?>"><button>Desconectar usuario</button></form></td></tr>
<?php endforeach; ?></table>
<p class="warn">La desconexión la aplica el cron de root en ≤5 min (el panel web no tiene sudo, por seguridad).</p></div>

<?php elseif ($page === 'filtering'):
$ip = trim(@shell_exec('hostname -I 2>/dev/null') ?: '');
$ports = @shell_exec("ss -tln 2>/dev/null | awk 'NR>1{print \$4}' | head -30") ?: ''; ?>
<div class="card"><h3>Comprobar IP / filtrado</h3>
<p>IP(s) del servidor: <code><?=tp_e($ip ?: 'no detectada')?></code></p>
<p>Dominio configurado: <code><?=tp_e(tp_setting('domain','(sin dominio)'))?></code></p>
<p>Puertos en escucha:</p><pre><?=tp_e($ports ?: 'sin datos (ss no disponible)')?></pre>
<p>Equivalente propio: aquí ves si el servidor responde y qué puertos escucha. El «anti-filtro» de XPanel dependía de un servicio pago del autor; en TURBO PANEL no hay dependencia externa: si una IP se filtra, cambia el dominio/IP en Ajustes &gt; IP / dominio.</p></div>

<?php elseif ($page === 'managers'): ?>
<div class="card"><details open><summary>➕ Nuevo administrador</summary>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="manager_create">
<input name="username" placeholder="usuario" required><input name="password" type="password" placeholder="contraseña 8+" required><button>Crear</button></form></details>
<table><tr><th>Administrador</th><th>Estado</th><th>Creado</th><th>Acciones</th></tr>
<?php foreach ($db->query("SELECT * FROM admins ORDER BY id") as $a): ?>
<tr><td><?=tp_e($a['username'])?></td><td class="<?=($a['status']??'active')==='active'?'on':'off'?>"><?=($a['status']??'active')==='active'?'activo':'desactivado'?></td>
<td><?=tp_e(substr((string)($a['created_at']??''),0,10))?></td><td>
<form class="inline" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="manager_edit"><input type="hidden" name="id" value="<?=$a['id']?>">
<input name="password" type="password" placeholder="nueva contraseña"><button class="ghost">Cambiar clave</button></form>
<?php if ($a['username'] !== $_SESSION['admin']): ?>
<form class="inline" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="manager_toggle"><input type="hidden" name="id" value="<?=$a['id']?>"><button class="ghost">Activar/Desactivar</button></form>
<form class="inline" method="post" onsubmit="return confirm('¿Borrar administrador?')"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="manager_delete"><input type="hidden" name="id" value="<?=$a['id']?>"><button>Borrar</button></form>
<?php endif; ?></td></tr><?php endforeach; ?></table></div>

<?php elseif ($page === 'documents'): ?>
<div class="card"><h3>Documentos / ayuda</h3>
<p><b>TURBO PANEL v6</b> — mismas pantallas que XPanel, código propio.</p>
<ul>
<li><b>Panel:</b> CPU, RAM, disco, usuarios activos/vencidos, en línea y mayor uso.</li>
<li><b>Usuarios SSH:</b> crear, lote, editar, renovar, activar/desactivar, reiniciar tráfico, borrar, buscar y filtrar.</li>
<li><b>sing-box / V2Ray:</b> igual, con protocolo, puerto, UUID y enlace copiable. Exporta JSON para Xray/sing-box.</li>
<li><b>CheckUser 89:</b> <code>GET /?uuid=...</code> → <code>{"days":N}</code> para el chip de TURBO-VPN.</li>
<li><b>En línea:</b> sesiones SSH y desconexión encolada al cron de root.</li>
<li><b>Ajustes:</b> general, respaldo, API, bloqueo IP, dirección falsa, WordPress, IP/dominio, correo, Telegram, licencia y cron.</li>
<li>Sin licencia: usuarios sing-box ilimitados (XPanel sin licencia limitaba a 4).</li>
</ul></div>

<?php elseif ($page === 'settings'):
$tabs = ['general'=>'General','backup'=>'Respaldo','api'=>'API','block'=>'Bloquear IP','fake'=>'Dirección falsa','wordpress'=>'WordPress','ipadapter'=>'IP / dominio','mail'=>'Correo','telegram'=>'Telegram','license'=>'Licencia','cronjob'=>'Cron'];
?>
<div class="tabs"><?php foreach ($tabs as $k=>$v): ?><a class="<?=$sub===$k?'on':''?>" href="/?page=settings&sub=<?=$k?>"><?=$v?></a><?php endforeach; ?></div>

<?php if ($sub === 'general'): ?>
<div class="card"><h3>Ajustes generales</h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="settings_save"><input type="hidden" name="sub" value="general">
<label>Dominio del servidor <input name="set_domain" value="<?=tp_e(tp_setting('domain'))?>" placeholder="ovhxray.tudominio.com"></label><br>
<label>Puerto SSH <input name="set_ssh_port" type="number" value="<?=tp_e(tp_setting('ssh_port','22'))?>"></label>
<label>Puerto SSH TLS <input name="set_ssh_tls_port" type="number" value="<?=tp_e(tp_setting('ssh_tls_port','443'))?>"></label><br>
<label>Base de cálculo de tráfico (GB) <input name="set_traffic_base" type="number" value="<?=tp_e(tp_setting('traffic_base','1'))?>"></label><br>
<label><input type="checkbox" name="set_multiuser" value="1" <?=tp_setting('multiuser')?'checked':''?>> Multiusuario (límite de conexiones)</label><br>
<label><input type="checkbox" name="set_traffic_cron" value="1" <?=tp_setting('traffic_cron','1')?'checked':''?>> Calcular tráfico en cron</label><br>
<label><input type="checkbox" name="set_show_log" value="1" <?=tp_setting('show_log')?'checked':''?>> Mostrar registro de conexiones</label><br>
<label>Idioma <select name="set_lang"><option>Español</option></select></label>
<label>Tema <select name="set_theme"><option value="dark">Oscuro</option><option value="light">Claro</option></select></label><br>
<button>Guardar</button></form>
<p class="warn">Cambiar puertos SSH se aplica desde XRAYPRO (menú del script); aquí quedan registrados para los enlaces del panel.</p></div>

<?php elseif ($sub === 'backup'):
$dir = __DIR__ . '/data/backups'; @mkdir($dir, 0775, true);
$files = array_values(array_filter(scandir($dir) ?: [], fn($f)=>str_ends_with($f, '.sqlite'))); ?>
<div class="card"><h3>Respaldo</h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="backup_make"><button>Crear respaldo</button></form>
<table><tr><th>Nombre</th><th>Acción</th></tr>
<?php foreach ($files as $f): ?><tr><td><?=tp_e($f)?></td><td>
<a href="/backup/dl?name=<?=urlencode($f)?>" style="color:#f5c542">Descargar</a>
<form class="inline" method="post" onsubmit="return confirm('¿Restaurar este respaldo?')"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="backup_restore"><input type="hidden" name="name" value="<?=tp_e($f)?>"><button class="ghost">Restaurar</button></form>
<form class="inline" method="post" onsubmit="return confirm('¿Borrar respaldo?')"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="backup_delete"><input type="hidden" name="name" value="<?=tp_e($f)?>"><button>Borrar</button></form>
</td></tr><?php endforeach; ?></table></div>

<?php elseif ($sub === 'api'): ?>
<div class="card"><h3>API</h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="api_create">
<input name="description" placeholder="descripción"><input name="allowed_ips" placeholder="IPs permitidas (coma)"><button>Agregar token</button></form>
<table><tr><th>Token</th><th>Descripción</th><th>IPs permitidas</th><th>Acción</th></tr>
<?php foreach ($db->query("SELECT * FROM api_tokens ORDER BY id DESC") as $t): ?>
<tr><td><code><?=tp_e($t['token'])?></code></td><td><?=tp_e($t['description'])?></td><td><?=tp_e($t['allowed_ips'])?></td><td>
<form class="inline" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="api_renew"><input type="hidden" name="id" value="<?=$t['id']?>"><button class="ghost">Renovar</button></form>
<form class="inline" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="api_delete"><input type="hidden" name="id" value="<?=$t['id']?>"><button>Borrar</button></form>
</td></tr><?php endforeach; ?></table>
<p>Uso: <code>/api/{token}/listuser</code> · <code>/api/{token}/listuser/active</code> · <code>/api/{token}/online</code></p></div>

<?php elseif ($sub === 'block'): ?>
<div class="card"><h3>Bloquear IP</h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="block_add">
<input name="ip" placeholder="IP o rango" required><input name="note" placeholder="nota"><button>Bloquear</button></form>
<table><tr><th>IP</th><th>Nota</th><th>Acción</th></tr>
<?php foreach ($db->query("SELECT * FROM blocked_ips ORDER BY id DESC") as $b): ?>
<tr><td><?=tp_e($b['ip'])?></td><td><?=tp_e($b['note'])?></td><td>
<form class="inline" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="block_delete"><input type="hidden" name="id" value="<?=$b['id']?>"><button>Quitar</button></form>
</td></tr><?php endforeach; ?></table>
<p class="warn">El bloqueo lo aplica el cron de root (iptables) en ≤5 min.</p></div>

<?php elseif ($sub === 'fake' || $sub === 'wordpress'): ?>
<div class="card"><h3><?=$sub==='fake'?'Dirección falsa':'WordPress'?></h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="settings_save"><input type="hidden" name="sub" value="<?=$sub?>">
<label>Dirección del sitio <input name="set_fake_url" value="<?=tp_e(tp_setting('fake_url'))?>" placeholder="https://ejemplo.com"></label><br>
<label><input type="checkbox" name="set_fake_enabled" value="1" <?=tp_setting('fake_enabled')?'checked':''?>> Activar página de fachada en la raíz</label><br>
<button>Guardar</button></form>
<p>Equivalente propio: la fachada se sirve desde el bloque nginx del panel (XRAYPRO). Instalar WordPress completo se hace aparte para no mezclarlo con el panel; aquí queda registrada la dirección.</p></div>

<?php elseif ($sub === 'ipadapter'): ?>
<div class="card"><h3>IP / dominio (rotación)</h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="ipadapter_add">
<input name="domain" placeholder="subdominio"><input name="ip" placeholder="IP"><input name="note" placeholder="nota"><button>Agregar</button></form>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="settings_save"><input type="hidden" name="sub" value="ipadapter">
<label>Correo Cloudflare <input name="set_cf_email" value="<?=tp_e(tp_setting('cf_email'))?>"></label>
<label>Cambio por tráfico (GB) <input name="set_ip_change_gb" type="number" value="<?=tp_e(tp_setting('ip_change_gb','0'))?>"></label>
<label><input type="checkbox" name="set_ip_change_filter" value="1" <?=tp_setting('ip_change_filter')?'checked':''?>> Cambiar si se filtra (revisión cada 15 min)</label>
<button>Guardar</button></form>
<table><tr><th>Dominio</th><th>IP</th><th>Estado</th><th>Nota</th><th>Acción</th></tr>
<?php foreach ($db->query("SELECT * FROM ip_adapters ORDER BY id DESC") as $r): ?>
<tr><td><?=tp_e($r['domain'])?></td><td><?=tp_e($r['ip'])?></td><td><?=$r['status']==='active'?'activo':'desactivado'?></td><td><?=tp_e($r['note'])?></td><td>
<form class="inline" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="ipadapter_toggle"><input type="hidden" name="id" value="<?=$r['id']?>"><button class="ghost">Activar/Desactivar</button></form>
<form class="inline" method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="ipadapter_delete"><input type="hidden" name="id" value="<?=$r['id']?>"><button>Borrar</button></form>
</td></tr><?php endforeach; ?></table></div>

<?php elseif ($sub === 'mail' || $sub === 'telegram'): ?>
<div class="card"><h3><?=$sub==='mail'?'Correo (SMTP)':'Telegram'?></h3>
<form method="post"><input type="hidden" name="csrf" value="<?=$csrf?>"><input type="hidden" name="action" value="settings_save"><input type="hidden" name="sub" value="<?=$sub?>">
<?php if ($sub==='mail'): ?>
<label>Servidor SMTP <input name="set_smtp_host" value="<?=tp_e(tp_setting('smtp_host'))?>"></label>
<label>Puerto <input name="set_smtp_port" type="number" value="<?=tp_e(tp_setting('smtp_port','587'))?>"></label><br>
<label>Usuario <input name="set_smtp_user" value="<?=tp_e(tp_setting('smtp_user'))?>"></label>
<label>Contraseña <input name="set_smtp_pass" type="password" value="<?=tp_e(tp_setting('smtp_pass'))?>"></label><br>
<label>Correo remitente <input name="set_smtp_email" value="<?=tp_e(tp_setting('smtp_email'))?>"></label>
<label>Nombre remitente <input name="set_smtp_name" value="<?=tp_e(tp_setting('smtp_name','TURBO PANEL'))?>"></label>
<?php else: ?>
<label>Token del bot <input name="set_tg_token" value="<?=tp_e(tp_setting('tg_token'))?>" style="width:340px"></label><br>
<label>Chat ID <input name="set_tg_chat" value="<?=tp_e(tp_setting('tg_chat'))?>"></label>
<label><input type="checkbox" name="set_tg_backup" value="1" <?=tp_setting('tg_backup')?'checked':''?>> Respaldo y avisos de vencimiento cada 12 h</label>
<?php endif; ?><br><button>Guardar</button></form>
<p>Queda guardado para los avisos del cron; no se envía nada sin tu configuración.</p></div>

<?php elseif ($sub === 'license'): ?>
<div class="card"><h3>Licencia</h3>
<p class="on"><b>TURBO PANEL es tuyo: sin licencia, sin límite de usuarios sing-box y sin validar contra ningún servidor externo.</b></p>
<p>En XPanel la licencia Pro desbloqueaba sing-box ilimitado, rotación de IP y multi-servidor. Aquí todo eso es propio o equivalente sin pago.</p></div>

<?php elseif ($sub === 'cronjob'): ?>
<div class="card"><h3>Cron</h3>
<p>Tareas del panel (las instala XRAYPRO):</p>
<ul><li><code>*/5 * * * * root php apply-ssh.php</code> — aplica usuarios SSH, vencimientos, desconexiones y bloqueos.</li>
<li>CheckUser 89 como servicio permanente.</li></ul>
<p>Si algo no se aplica en 5 minutos, revisa en XRAYPRO: Panel web &gt; TURBO PANEL &gt; Ver logs.</p></div>
<?php endif; ?>

<?php endif; ?>
</main></div>
<?php endif; ?>
<div id="tpToast" role="status"></div>
<div id="tpCopyBox"><div class="sheet"><h3 id="tpCopyTitle">Cópialo de aquí</h3>
<p id="tpCopyMsg">Toca y mantén presionado el texto y elige Copiar.</p>
<textarea id="tpCopyText" readonly></textarea>
<div class="row"><button type="button" id="tpCopyAgain">📋 Copiar</button><button type="button" class="ghost" id="tpCopyClose">Cerrar</button></div>
</div></div>
<script>
(function(){
  var toast=document.getElementById('tpToast'),toastTimer=null;
  function showToast(msg){toast.textContent=msg;toast.classList.add('show');
    clearTimeout(toastTimer);toastTimer=setTimeout(function(){toast.classList.remove('show');},2200);}
  var box=document.getElementById('tpCopyBox'),ta=document.getElementById('tpCopyText'),
      title=document.getElementById('tpCopyTitle'),msg=document.getElementById('tpCopyMsg');
  function showBox(text,label){
    title.textContent='Cópialo de aquí'+(label?' · '+label:'');
    msg.textContent='El portapapeles automático no respondió. El texto ya está seleccionado: toca y mantén presionado y elige Copiar.';
    ta.value=text;box.classList.add('show');
    setTimeout(function(){ta.focus();ta.select();try{ta.setSelectionRange(0,text.length);}catch(e){}},60);
  }
  function hideBox(){box.classList.remove('show');}
  document.getElementById('tpCopyClose').addEventListener('click',hideBox);
  box.addEventListener('click',function(e){if(e.target===box)hideBox();});
  function execFallback(text){
    var t=document.createElement('textarea');t.value=text;t.setAttribute('readonly','');
    t.style.position='fixed';t.style.top='0';t.style.left='0';t.style.width='2em';t.style.height='2em';
    t.style.fontSize='16px';t.style.opacity='0.01';
    document.body.appendChild(t);t.focus();t.select();
    try{t.setSelectionRange(0,text.length);}catch(e){}
    var ok=false;try{ok=document.execCommand('copy');}catch(e){ok=false;}
    document.body.removeChild(t);return ok;
  }
  function doCopy(text,label,btn){
    var old=btn?btn.textContent:'';
    function success(){hideBox();showToast('¡Copiado!'+(label?' '+label:'')); 
      if(btn){btn.textContent='¡Copiado!';setTimeout(function(){btn.textContent=old;},1800);}}
    function fail(){showBox(text,label);}
    if(navigator.clipboard&&window.isSecureContext&&navigator.clipboard.writeText){
      navigator.clipboard.writeText(text).then(success,function(){execFallback(text)?success():fail();});
    }else{
      execFallback(text)?success():fail();
    }
  }
  document.addEventListener('click',function(e){
    var btn=e.target.closest?e.target.closest('[data-copy]'):null;
    if(!btn)return;
    e.preventDefault();
    doCopy(btn.getAttribute('data-copy')||'',btn.getAttribute('data-copy-label')||'',btn);
  });
  document.getElementById('tpCopyAgain').addEventListener('click',function(){
    ta.focus();ta.select();try{ta.setSelectionRange(0,ta.value.length);}catch(e){}
    var ok=false;try{ok=document.execCommand('copy');}catch(e){}
    if(ok){hideBox();showToast('¡Copiado!');}
    else{msg.textContent='Mantén presionado el texto seleccionado y elige Copiar.';}
  });
  // Menú cajón en teléfono: cerrado por defecto, hamburguesa abre, fuera o enlace cierra
  var navBtn=document.getElementById('navBtn'),overlay=document.getElementById('navOverlay');
  function closeNav(){document.body.classList.remove('nav-open');}
  if(navBtn)navBtn.addEventListener('click',function(){document.body.classList.toggle('nav-open');});
  if(overlay)overlay.addEventListener('click',closeNav);
  document.querySelectorAll('#sideNav a').forEach(function(a){a.addEventListener('click',closeNav);});
  var cur=document.querySelector('.mainnav a.on');
  if(cur&&window.innerWidth>1024&&cur.scrollIntoView)cur.scrollIntoView({block:'nearest'});
})();
</script>
</body></html>
