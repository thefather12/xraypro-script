# TURBO PANEL

Panel web propio de XRAYPRO / TURBO-VPN: PHP + SQLite, sin ionCube, sin
licencia y sin llamadas externas.

- Usuarios UUID (V2Ray) y SSH con vencimiento y GB.
- CheckUser V2Ray puerto 89 integrado (`GET /?uuid=` -> `{"days":N}`).
- Export de clientes Xray y usuarios sing-box.
- SSH aplicado por cron de root cada 5 min; el panel web no tiene sudo.

## Instalación

Desde XRAYPRO: **Panel web > 1) Panel principal TURBO PANEL > 1) Instalar /
actualizar**. El script baja estos archivos de esta carpeta del repo
(con copia local de respaldo), crea su bloque nginx propio, deja permisos
correctos, el cron SSH y el CheckUser 89, y prueba `/login` en local
antes de darlo por bueno.

Manual (root, Ubuntu/Debian): `bash install.sh [puerto]` (defecto 8081).
Primera entrada: crear el administrador en la web.
