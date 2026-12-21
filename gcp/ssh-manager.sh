#!/bin/bash
# 🚀 PANEL DE CONTROL SSH-WS (manager)
# Mismo menú del original. Seguridad: ejecuta las copias LOCALES
# incluidas en el paquete; ya no descarga scripts de internet en
# cada uso ni borra los archivos al salir.

GREEN="\033[1;32m"; RED="\033[1;31m"; YELLOW="\033[1;33m"
BLUE="\033[1;34m"; CYAN="\033[1;36m"; RESET="\033[0m"
SEPARADOR="${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Si se instaló con install-ssh-manager.sh, los scripts viven junto
# al manager o en ~/bin/sshws-gcp-config.
[[ -f "$SCRIPT_DIR/build-service-ssh.sh" ]] || SCRIPT_DIR="$HOME/bin/sshws-gcp-config"

pausa_menu() {
  echo; echo -e "${BLUE}🔁 Presione cualquier tecla para volver al menú...${RESET}"
  read -n 1 -s; echo
}

ejecutar_local() {
  local archivo="$1" titulo="$2"
  echo -e "$SEPARADOR"; echo -e "${YELLOW}${titulo}${RESET}"
  if [[ ! -f "$SCRIPT_DIR/$archivo" ]]; then
    echo -e "${RED}❌ No se encontró la copia local '${archivo}' en $SCRIPT_DIR.${RESET}"
    pausa_menu; return 1
  fi
  bash "$SCRIPT_DIR/$archivo"
  local rc=$?
  if [[ $rc -ne 0 ]]; then
    echo -e "${RED}❌ Error al ejecutar ${archivo}.${RESET}"; pausa_menu; return $rc
  fi
  echo -e "$SEPARADOR"; echo -e "${GREEN}✅ Terminado correctamente.${RESET}"; echo -e "$SEPARADOR"
  pausa_menu
}

mostrar_menu() {
  while true; do
    clear 2>/dev/null || true
    echo -e "$SEPARADOR"
    echo -e "${CYAN}    🚀 PANEL DE CONTROL SSH-WS${RESET}"
    echo -e "$SEPARADOR"
    echo -e "${YELLOW}1️⃣  Construir Servicio${RESET}"
    echo -e "${YELLOW}2️⃣  Editar Servicio${RESET}"
    echo -e "${YELLOW}3️⃣  Remover Servicio${RESET}"
    echo -e "${YELLOW}4️⃣  Reparar 423 (reiniciar servicios)${RESET}"
    echo -e "${YELLOW}5️⃣  Salir${RESET}"
    echo -e "$SEPARADOR"
    echo -ne "${YELLOW}👉 Seleccione una opción [1-5]: ${RESET}"
    read -r opcion
    case $opcion in
      1) ejecutar_local "build-service-ssh.sh" "⚙️ Construyendo un nuevo servicio..." ;;
      2) ejecutar_local "edit-service-ssh.sh" "✏️ Editando un servicio..." ;;
      3) ejecutar_local "remove-service-ssh.sh" "🧹 Removiendo un servicio..." ;;
      4) ejecutar_local "fix-423-too-many-requests.sh" "🔁 Reparando 423..." ;;
      5) echo -e "$SEPARADOR"; echo -e "${YELLOW}👋 Saliendo...${RESET}"; echo -e "$SEPARADOR"; exit 0 ;;
      *) echo -e "${RED}⚠️ Opción inválida. Inténtalo de nuevo.${RESET}"; sleep 1 ;;
    esac
  done
}
mostrar_menu
