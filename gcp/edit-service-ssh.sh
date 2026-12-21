#!/bin/bash
# ✏️ Editar servicio Cloud Run SSH-WS: mismo flujo del original
# (buscar en todas las regiones, elegir, nuevo DHOST, aplicar).
# Seguridad: no se descarga nada y este script NO se borra a sí mismo.
# Prueba sin tocar la cuenta: TURBO_GCP_DRY_RUN=1 bash edit-service-ssh.sh

CYAN="\e[1;36m"; GREEN="\e[1;32m"; YELLOW="\e[1;33m"; RED="\e[1;31m"; NC="\e[0m"
DRY_RUN="${TURBO_GCP_DRY_RUN:-0}"
run() { if [[ "$DRY_RUN" == "1" ]]; then echo -e "${YELLOW}[dry-run] $*${NC}"; return 0; fi; "$@"; }

REGIONS=(
  africa-south1 northamerica-northeast1 northamerica-northeast2
  northamerica-south1 southamerica-east1 southamerica-west1 us-central1
  us-east1 us-east4 us-east5 us-south1 us-west1 us-west2 us-west3 us-west4
  asia-east1 asia-east2 asia-northeast1 asia-northeast2 asia-northeast3
  asia-south1 asia-south2 asia-southeast1 asia-southeast2
  australia-southeast1 australia-southeast2 europe-central2 europe-north1
  europe-north2 europe-southwest1 europe-west1 europe-west2 europe-west3
  europe-west4 europe-west6 europe-west8 europe-west9 europe-west10
  europe-west12 me-central1 me-central2 me-west1
)

echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🔎 BUSCANDO SERVICIOS CLOUD RUN EN TODAS LAS REGIONES"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

INFO_SERVICIOS=()
if [[ "$DRY_RUN" == "1" ]]; then
  INFO_SERVICIOS=("cloudrun-cdn|us-west1")
else
  for region in "${REGIONS[@]}"; do
    while read -r service; do
      [[ -n "$service" ]] && INFO_SERVICIOS+=("$service|$region")
    done <<< "$(gcloud run services list --platform=managed --region="$region" --format="value(metadata.name)" 2>/dev/null)"
  done
fi
echo "✅️ ¡Listo!"
[[ ${#INFO_SERVICIOS[@]} -eq 0 ]] && { echo -e "${RED}❌ No se encontraron servicios en Cloud Run.${NC}"; exit 1; }

echo -e "${YELLOW}Servicios disponibles:${NC}"
for i in "${!INFO_SERVICIOS[@]}"; do
  echo -e "  [$((i+1))] ${GREEN}${INFO_SERVICIOS[$i]%%|*}${NC} (${CYAN}${INFO_SERVICIOS[$i]##*|}${NC})"
done
while true; do
  read -rp "👉 Seleccione el servicio que desea editar: " seleccion
  if [[ "$seleccion" =~ ^[0-9]+$ ]] && (( seleccion >= 1 && seleccion <= ${#INFO_SERVICIOS[@]} )); then
    seleccion=$((seleccion-1)); break
  fi
  echo -e "${RED}❌ Selección inválida. Intente nuevamente.${NC}"
done
SERVICIO_SELECCIONADO="${INFO_SERVICIOS[$seleccion]%%|*}"
REGION_SELECCIONADA="${INFO_SERVICIOS[$seleccion]##*|}"

while true; do
  read -rp "🌐 Ingrese su nuevo subdominio personalizado (cloudflare): " DHOST_VALOR
  [[ -z "$DHOST_VALOR" ]] && { echo -e "${RED}⚠️ Escriba un subdominio.${NC}"; continue; }
  [[ "$DHOST_VALOR" =~ ^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]] || { echo -e "${RED}❌ Subdominio inválido. Ej: ejemplo.com${NC}"; continue; }
  echo -e "\n❓ ¿Está seguro de usar el siguiente subdominio?\n   👉 ${CYAN}${DHOST_VALOR}${NC}"
  read -rp "   Confirmar (s/n): " confirm
  [[ "$confirm" =~ ^[sS]$ ]] && break
  echo -e "${YELLOW}↩️ Volvamos a intentarlo...${NC}"
done
read -rp "🔌 Puerto destino DPORT (Enter = 22 SSH directo; 8880 = WebSocket XRAYPRO): " input_dport
DPORT="${input_dport:-22}"

echo -e "\n🔧 Editando: ${GREEN}$SERVICIO_SELECCIONADO${NC} en ${CYAN}$REGION_SELECCIONADA${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🚀 APLICANDO CAMBIOS AL SERVICIO"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

run gcloud run services update "$SERVICIO_SELECCIONADO" \
  --region="$REGION_SELECCIONADA" --platform=managed \
  --timeout=3600s --concurrency=100 \
  --update-env-vars="DHOST=${DHOST_VALOR},DPORT=${DPORT}"
if [[ $? -eq 0 ]]; then
  echo -e "\n✅ ${GREEN}Todos los cambios se aplicaron correctamente.${NC}"
  if [[ "$DRY_RUN" == "1" ]]; then
    SERVICE_URL="https://${SERVICIO_SELECCIONADO}-ejemplo.${REGION_SELECCIONADA}.run.app"
    PROJECT_NUMBER="123456789012"
  else
    SERVICE_URL=$(gcloud run services describe "$SERVICIO_SELECCIONADO" \
      --region="$REGION_SELECCIONADA" --platform=managed --format="value(status.url)")
    PROJECT_ID=$(gcloud config get-value project 2>/dev/null)
    PROJECT_NUMBER=$(gcloud projects describe "$PROJECT_ID" --format="value(projectNumber)")
  fi
  REGIONAL_DOMAIN="https://${SERVICIO_SELECCIONADO}-${PROJECT_NUMBER}.${REGION_SELECCIONADA}.run.app"
  echo -e "🌐 Dominio Clásico    : ${CYAN}${SERVICE_URL}${NC}"
  echo -e "🌐 Dominio Regional   : ${CYAN}${REGIONAL_DOMAIN}${NC}"
else
  echo -e "\n❌ ${RED}Hubo un error al aplicar los cambios.${NC}"; exit 1
fi
