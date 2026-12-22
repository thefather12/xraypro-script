# TURBO PANEL

## v6.2 (local, sin publicar)
Editar/Renovar cliente en teléfono: secciones apiladas en una columna,
UUID ancho completo con Generar/Pegar debajo y botones Guardar/Renovar
normales. (El formulario heredaba el flex de la fila de botones y las
secciones salían como columnas aplastadas con botones gigantes.)
CheckUser devuelve found/status además de days.

## v6.1 (local, sin publicar)
Bloquea inbounds en puertos ya usados por servicios del script/sistema
(ej. WebSocket SSH en el 80): Xray no podría escuchar y el cliente
caía en el otro servicio (connected sin ping, closed pipe). Sugiere
puerto libre. apply-xray avisa el choque en sincronización.
Formulario inbound condicional: Sin TLS oculta campos TLS/Reality,
sniffing apagado oculta su detalle, y Transporte/Protocolo muestran
solo lo que aplica (TUIC/Hysteria2 sin Stream/Seguridad/Sniffing).

## v6 (local, sin publicar)
Formulario de inbound completo estilo 3x-ui en diseño A: Básico (activado,
remark, address/listen, dirección compartida, puerto, tráfico total,
reinicio), Stream (transporte, host, path, heartbeat, headers, proxy
protocol, mode, serviceName), Seguridad (TLS/Reality, SNI, certificado
autofirmado con SAN / Let's Encrypt / ruta manual, cipher suites, TLS
mín/máx, uTLS, ALPN, curve, rechazar SNI desconocido, OCSP, allowInsecure)
y Sniffing (destOverride, metadata/route only, excluidos). Correcciones de
conexión: certificado autofirmado con SAN y regeneración al cambiar
host/SNI, ALPN de WS siempre incluye http/1.1, SNI del enlace = host,
Reality acepta el SNI propio, enlace gRPC con serviceName y XHTTP con mode,
sniffing encendido por defecto y aviso de puerto TCP duplicado.

Panel web propio de XRAYPRO / TURBO-VPN: PHP + SQLite, sin ionCube, sin
licencia y sin llamadas externas.

- Usuarios UUID (V2Ray) y SSH con vencimiento y GB.
- CheckUser V2Ray puerto 89 integrado (`GET /?uuid=` -> `{"days":N}`).
- Export de clientes Xray y usuarios sing-box.
- SSH aplicado por cron de root cada 5 min; el panel web no tiene sudo.
- Inbounds VLESS/VMess/Trojan/Shadowsocks por Xray (`apply-xray.php`) y
  TUIC/Hysteria2 por sing-box (`apply-singbox.php`, servicio
  `xraypro-singbox`, config `/etc/xraypro/singbox/panel.json`), ambos por
  cron de root cada 1 min con validación y reversión si la config falla.
  TUIC/Hysteria2 van por UDP (443 UDP no choca con 443 TCP; abrir el UDP en
  el firewall del proveedor, ej. OVH), certificado autofirmado, contraseña
  por usuario y enlace `tuic://` / `hysteria2://` listo para copiar.
  El binario sing-box (oficial SagerNet, `/usr/local/bin/sing-box`, compartido
  con XRAYPRO) lo descarga `install.sh` y, si falta, el propio
  `apply-singbox.php` lo reintenta por cron.

## Instalación

Desde XRAYPRO: **Panel web > 1) Panel principal TURBO PANEL > 1) Instalar /
actualizar**. El script baja estos archivos de esta carpeta del repo
(con copia local de respaldo), crea su bloque nginx propio, deja permisos
correctos, el cron SSH y el CheckUser 89, y prueba `/login` en local
antes de darlo por bueno.

Manual (root, Ubuntu/Debian): `bash install.sh [puerto]` (defecto 8081).
Primera entrada: crear el administrador en la web.

## v4
- Botón «Copiar link» VLESS/VMess/Trojan/SS/TUIC/Hysteria2 por usuario (con
  fallback para navegador en HTTP) y «Copiar UUID».
- Campo «UUID de la app (pegar)» al crear/editar usuario V2Ray: pega el UUID
  que establece TURBO-VPN (validado, sin duplicados) o vacío = generar uno.
- Menús adaptados a teléfono: secciones Principal/Usuarios/Servidor/Sistema,
  chips horizontales con la pantalla actual marcada, submenús por sección y
  botones grandes tocables.

## v5
- Copiar link corregido en teléfono/HTTP: el enlace va en `data-copy` (antes
  las comillas del JSON rompían el `onclick` y el botón quedaba muerto),
  con aviso «¡Copiado!» y plan B visible «Cópialo de aquí» con el enlace
  seleccionado si el portapapeles automático falla.
- Menú izquierdo oculto en teléfono: hamburguesa ☰ abre cajón, se cierra al
  elegir sección o tocar fuera. En escritorio lateral normal.
- Usuarios SSH/V2Ray en tarjetas (sin tabla aplastada) y acciones en lote
  en tarjeta ordenada con botones grandes.
