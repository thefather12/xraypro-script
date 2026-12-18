<?php
// CheckUser V2Ray puerto 89 — compatible con el chip de TURBO-VPN: GET /?uuid=... -> {"days":N}
require __DIR__ . '/lib.php';
header('Content-Type: application/json');
echo json_encode(tp_checkuser($_GET['uuid'] ?? ''));
