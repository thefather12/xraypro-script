# TURBO GCP SEGURO v2 — fiel al original, solo cambia lo riesgoso

Paquete con los mismos archivos, menús, flujo y ajustes de
`sshws-gcp-config`, pero sin ejecutar código ajeno en tu cuenta Google.

Uso recomendado: **Cloud Shell** de Google (gcloud y docker ya vienen).
Sube el ZIP, descomprime en carpeta limpia y corre:

    bash ssh-manager.sh

Prueba sin tocar la cuenta (cada script):

    TURBO_GCP_DRY_RUN=1 bash build-service-ssh.sh

## Qué quedó igual / qué se cambió por seguridad

| Archivo | Igual que el original | Cambiado por seguridad |
|---|---|---|
| `ssh-manager.sh` | Menú Panel SSH-WS: Construir / Editar / Remover / Salir | Ejecuta copias locales del paquete; ya no descarga scripts de ChristopherAGT/rudi9999 en cada uso ni borra archivos al salir. Se agregó opción 4 Reparar 423 |
| `build-service-ssh.sh` | Cuenta/proyecto, APIs, menú repo crear/existente, lista completa de regiones, docker auth, imagen nueva/existente, nombre imagen `gcp` tag `1.0`, región Cloud Run, servicio `cloudrun-cdn`, DHOST con confirmación, despliegue y resumen | No clona `ChristopherAGT/sshws-gcp`: construye el proxy local incluido en `sshws-gcp/` (nuestro, probado). Sin `rm -rf`. Confirmación de cuenta/proyecto antes de tocar nada |
| `edit-service-ssh.sh` | Busca servicios en todas las regiones, elegir, nuevo DHOST con confirmación, timeout 3600, concurrencia 100, dominios clásico/regional | No se descarga ni se borra a sí mismo al salir; pide DPORT (defecto 22, igual que el original) |
| `remove-service-ssh.sh` | Recolecta repos/imágenes/servicios, elegir ítem, confirmar servicio/imagen/repo por separado, protecciones de imagen en uso y repo con imágenes | Todo local, sin descargas |
| `fix-423-too-many-requests.sh` | Cuenta, proyecto (con opción de cambiar), APIs, listar servicios, redeploy + verificar Ready | Confirma **servicio por servicio**; el original redesplegaba todos sin preguntar |
| `install-ssh-manager.sh` | Instala comando `manager-ssh` en `~/bin` | Copia archivos locales, no descarga; tocar `~/.bashrc` es opcional (defecto No), con respaldo y forma de desinstalar |
| `sshws-gcp/` (nuevo) | Mismas variables `DHOST`/`DPORT` que espera el flujo | Es nuestro proxy Go probado (antes repo ajeno clonado). `DPORT=22` = SSH directo puente crudo; `DPORT=8880` = WebSocket XRAYPRO. También acepta `TARGET_HOST`/`BACKEND_PORT` |

## Ajustes conservados del original

- Despliegue: público (`--allow-unauthenticated`), puerto 8080,
  timeout **3600**, concurrencia **100**, memoria **1Gi**, CPU **2**,
  min-instances **0**, max-instances **1**, `DHOST`/`DPORT=22`.
- Ahora esos ajustes se preguntan en pantalla con el valor original
  por defecto (Enter = original). Max-instances y timeout quedan
  visibles porque protegen la tarjeta.
- Diferencia con nuestra prueba manual del 2026-12-20: ahí se usó
  512Mi/1CPU y `BACKEND_PORT=8880` contra el WebSocket de XRAYPRO.
  Aquí el defecto es el del original (1Gi/2CPU, DPORT=22 SSH directo);
  si tu servidor usa WebSocket 8880, escribe `8880` en DPORT.

## Para el Gen (TURBO-VPN)

SSL/PAY, Host/IP = dominio `run.app`, puerto 443,
SNI `fonts.googleapis.com`, payload `GET /sv001` sin
`Sec-WebSocket-Key`/`Sec-WebSocket-Version`.
