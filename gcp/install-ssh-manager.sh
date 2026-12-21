#!/bin/bash
# 📦 Instalador del panel SSH-WS: misma función del original
# (comando manager-ssh en ~/bin), pero copia los archivos LOCALES
# del paquete en vez de descargar de internet, y tocar ~/.bashrc
# es opcional (por defecto No) y reversible.
# Desinstalar: rm -rf ~/bin/sshws-gcp-config ~/bin/manager-ssh
#   y borrar la línea del PATH en ~/.bashrc si se agregó.

GREEN="\033[1;32m"; RED="\033[1;31m"; YELLOW="\033[1;33m"
BLUE="\033[1;34m"; CYAN="\033[1;36m"; RESET="\033[0m"
SEPARADOR="${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
INSTALL_PATH="$HOME/bin"
SCRIPT_NAME="manager-ssh"
PACKAGE_DIR="$INSTALL_PATH/sshws-gcp-config"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRY_RUN="${TURBO_GCP_DRY_RUN:-0}"

echo -e "$SEPARADOR"
echo -e "${YELLOW}📦 Instalador del panel SSH-WS${RESET}"
echo -e "${BLUE}📁 Origen local:${RESET} $SCRIPT_DIR"
echo -e "$SEPARADOR"

for f in ssh-manager.sh build-service-ssh.sh edit-service-ssh.sh \
         remove-service-ssh.sh fix-423-too-many-requests.sh \
         sshws-gcp/Dockerfile sshws-gcp/main.go sshws-gcp/go.mod; do
  [[ -f "$SCRIPT_DIR/$f" ]] || { echo -e "${RED}❌ Falta $f junto al instalador.${RESET}"; exit 1; }
done

echo -e "${CYAN}📂 Verificando directorio ${INSTALL_PATH}...${RESET}"
if [[ "$DRY_RUN" == "1" ]]; then
  echo -e "${YELLOW}[dry-run] mkdir -p $PACKAGE_DIR/sshws-gcp${RESET}"
  echo -e "${YELLOW}[dry-run] copiar scripts locales + sshws-gcp a $PACKAGE_DIR${RESET}"
  echo -e "${YELLOW}[dry-run] crear lanzador $INSTALL_PATH/$SCRIPT_NAME${RESET}"
else
  mkdir -p "$PACKAGE_DIR/sshws-gcp"
  cp "$SCRIPT_DIR"/ssh-manager.sh "$SCRIPT_DIR"/build-service-ssh.sh \
     "$SCRIPT_DIR"/edit-service-ssh.sh "$SCRIPT_DIR"/remove-service-ssh.sh \
     "$SCRIPT_DIR"/fix-423-too-many-requests.sh "$PACKAGE_DIR/"
  cp "$SCRIPT_DIR"/sshws-gcp/Dockerfile "$SCRIPT_DIR"/sshws-gcp/main.go \
     "$SCRIPT_DIR"/sshws-gcp/go.mod "$PACKAGE_DIR/sshws-gcp/"
  cat > "$INSTALL_PATH/$SCRIPT_NAME" <<'EOF'
#!/bin/bash
exec bash "$HOME/bin/sshws-gcp-config/ssh-manager.sh" "$@"
EOF
  chmod +x "$INSTALL_PATH/$SCRIPT_NAME" "$PACKAGE_DIR"/*.sh
fi
echo -e "${GREEN}✅ Panel copiado localmente y permisos otorgados.${RESET}"

if [[ ":$PATH:" != *":$INSTALL_PATH:"* ]]; then
  read -rp "➕ ¿Agregar $INSTALL_PATH al PATH en .bashrc? (s/N): " RESP
  if [[ "$RESP" =~ ^[sS]$ ]]; then
    if [[ "$DRY_RUN" == "1" ]]; then
      echo -e "${YELLOW}[dry-run] agregar PATH a ~/.bashrc (con respaldo .bashrc.turbo-bak)${RESET}"
    else
      cp "$HOME/.bashrc" "$HOME/.bashrc.turbo-bak" 2>/dev/null || true
      echo "export PATH=\"\$HOME/bin:\$PATH\" # TURBO-GCP" >> "$HOME/.bashrc"
      echo -e "${GREEN}✅ PATH agregado (respaldo en ~/.bashrc.turbo-bak).${RESET}"
    fi
  else
    echo -e "${BLUE}Sin tocar .bashrc: ejecútalo con ~/bin/manager-ssh${RESET}"
  fi
fi

echo -e "$SEPARADOR"
echo -e "${GREEN}✅ Instalación completada correctamente.${RESET}"
echo -e "${BLUE}🚀 Puedes iniciar el panel ejecutando:${RESET} ${YELLOW}manager-ssh${RESET}"
echo -e "${BLUE}↩️ Desinstalar:${RESET} rm -rf ~/bin/sshws-gcp-config ~/bin/manager-ssh"
echo -e "$SEPARADOR"
