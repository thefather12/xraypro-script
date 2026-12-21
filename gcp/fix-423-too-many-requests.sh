#!/bin/bash
# 🔁 REINICIAR SERVICIOS CLOUD RUN (fix 423): mismo flujo del original
# (cuenta, proyecto, APIs, listar servicios, redeploy + Ready).
# Seguridad: confirma servicio por servicio antes de redesplegar.
# Prueba sin tocar la cuenta: TURBO_GCP_DRY_RUN=1 bash fix-423-too-many-requests.sh

GREEN="\e[32m"; RED="\e[31m"; CYAN="\e[36m"; YELLOW="\e[33m"; NC="\e[0m"
DRY_RUN="${TURBO_GCP_DRY_RUN:-0}"
run() { if [[ "$DRY_RUN" == "1" ]]; then echo -e "${YELLOW}[dry-run] $*${NC}"; return 0; fi; "$@"; }
REQUIRED_APIS=(run.googleapis.com artifactregistry.googleapis.com cloudbuild.googleapis.com)

echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🔐 VERIFICANDO AUTENTICACIÓN EN GOOGLE CLOUD"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
if [[ "$DRY_RUN" == "1" ]]; then ACCOUNT="cuenta@ejemplo.com";
else ACCOUNT=$(gcloud auth list --filter=status:ACTIVE --format="value(account)"); fi
[[ -z "$ACCOUNT" ]] && { echo -e "${RED}❌ No hay cuentas autenticadas. Usa: gcloud auth login${NC}"; exit 1; }
echo -e "${GREEN}✔ Cuenta activa: $ACCOUNT${NC}"

echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "📌 SELECCIÓN DEL PROYECTO ACTIVO"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
if [[ "$DRY_RUN" == "1" ]]; then CURRENT_PROJECT="proyecto-ejemplo";
else CURRENT_PROJECT=$(gcloud config get-value project 2>/dev/null); fi
echo -e "${YELLOW}📍 Proyecto actual: ${NC}${CURRENT_PROJECT}"
read -rp "¿Quieres cambiar el proyecto? (s/N): " CAMBIO
if [[ "$CAMBIO" =~ ^[sS]$ ]]; then
  if [[ "$DRY_RUN" == "1" ]]; then echo "[dry-run] gcloud projects list"; else gcloud projects list --format="value(projectId)"; fi
  read -rp "Introduce el ID del nuevo proyecto: " NUEVO_PROYECTO
  run gcloud config set project "$NUEVO_PROYECTO"
  CURRENT_PROJECT="$NUEVO_PROYECTO"
fi

echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🔧 VERIFICANDO Y HABILITANDO APIS NECESARIAS"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
for API in "${REQUIRED_APIS[@]}"; do
  echo -ne "${YELLOW}🔎 Verificando API: ${API}...${NC}"
  if [[ "$DRY_RUN" == "1" ]]; then echo -e " ${GREEN}Habilitada${NC} (dry-run)"; continue; fi
  if gcloud services list --enabled --project="$CURRENT_PROJECT" --format="value(config.name)" | grep -q "$API"; then
    echo -e " ${GREEN}Habilitada${NC}"
  else
    echo -e " ${RED}Deshabilitada ➡ Habilitando...${NC}"
    gcloud services enable "$API" --project="$CURRENT_PROJECT" --quiet \
      && echo -e "${GREEN}✔ API habilitada: $API${NC}" \
      || { echo -e "${RED}❌ Error al habilitar la API: $API${NC}"; exit 1; }
  fi
done

echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "📋 OBTENIENDO SERVICIOS ACTIVOS DE CLOUD RUN"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
if [[ "$DRY_RUN" == "1" ]]; then SERVICIOS="cloudrun-cdn";
else SERVICIOS=$(gcloud run services list --platform=managed --format="value(metadata.name)" --project="$CURRENT_PROJECT"); fi
[[ -z "$SERVICIOS" ]] && { echo -e "${RED}❌ No se encontraron servicios activos.${NC}"; exit 1; }
echo -e "${YELLOW}🧩 Servicios detectados:${NC}"
echo "$SERVICIOS" | nl -w2 -s'. '

echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🔁 REINICIANDO SERVICIOS (REDEPLOY)"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
for SERVICIO in $SERVICIOS; do
  if [[ "$DRY_RUN" == "1" ]]; then REGION="us-west1"; IMAGE="us-west1-docker.pkg.dev/$CURRENT_PROJECT/gcp-repo/gcp:1.0";
  else
    REGION=$(gcloud run services describe "$SERVICIO" --platform=managed --project="$CURRENT_PROJECT" --format="value(metadata.annotations.run.googleapis.com/region)")
    IMAGE=$(gcloud run services describe "$SERVICIO" --platform=managed --region="$REGION" --project="$CURRENT_PROJECT" --format="value(spec.template.spec.containers[0].image)")
  fi
  [[ -z "$REGION" || -z "$IMAGE" ]] && { echo -e "${RED}❌ Sin información para '${SERVICIO}'. Saltando...${NC}"; continue; }
  # Seguridad: el original redesplegaba TODOS sin preguntar.
  read -rp "🔄 ¿Reiniciar '${SERVICIO}' en ${REGION}? (s/n): " CONF
  [[ "$CONF" =~ ^[sS]$ ]] || { echo -e "${YELLOW}⏭️ Saltado: ${SERVICIO}${NC}"; continue; }
  echo -e "${CYAN}🔄 Reiniciando '${SERVICIO}' en ${REGION}...${NC}"
  if run gcloud run deploy "$SERVICIO" --image="$IMAGE" --region="$REGION" \
       --platform=managed --project="$CURRENT_PROJECT" --quiet; then
    echo -e "${GREEN}✔ Redeploy completado para '${SERVICIO}'${NC}"
    if [[ "$DRY_RUN" == "1" ]]; then STATUS="True";
    else STATUS=$(gcloud run services describe "$SERVICIO" --region="$REGION" --platform=managed \
      --project="$CURRENT_PROJECT" --format="value(status.conditions[?type='Ready'].status)"); fi
    [[ "$STATUS" == "True" ]] && echo -e "${GREEN}   ✔ Servicio Ready.${NC}" \
      || echo -e "${RED}   ⚠ Servicio no Ready tras el redeploy.${NC}"
  else
    echo -e "${RED}❌ Error al reiniciar '${SERVICIO}'.${NC}"
  fi
done
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "✅ TODOS LOS SERVICIOS HAN SIDO PROCESADOS"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
