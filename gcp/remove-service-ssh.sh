#!/bin/bash
# 🗑️ GESTOR COMPLETO DE CLOUD RUN Y ARTIFACT REGISTRY (remover)
# Mismo flujo del original: recolectar repos/imágenes/servicios,
# elegir ítem y confirmar cada borrado por separado.
# Seguridad: nada se descarga; cada borrado pide confirmación y se
# respeta si otro servicio usa la imagen o el repo tiene imágenes.
# Prueba sin tocar la cuenta: TURBO_GCP_DRY_RUN=1 bash remove-service-ssh.sh

RED="\e[1;31m"; GREEN="\e[1;32m"; CYAN="\e[1;36m"; YELLOW="\e[1;33m"; RESET="\e[0m"; BOLD="\e[1m"
DRY_RUN="${TURBO_GCP_DRY_RUN:-0}"
run() { if [[ "$DRY_RUN" == "1" ]]; then echo -e "${YELLOW}[dry-run] $*${RESET}"; return 0; fi; "$@"; }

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

if [[ "$DRY_RUN" == "1" ]]; then PROJECT_ID="proyecto-ejemplo";
else PROJECT_ID=$(gcloud config get-value project 2>/dev/null); fi
[[ -z "$PROJECT_ID" ]] && { echo -e "${RED}❌ No se pudo obtener el ID del proyecto.${RESET}"; exit 1; }

echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🔍 RECOLECTANDO SERVICIOS CLOUD RUN, IMAGENES Y REPOSITORIOS EXISTENTES"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"

# ITEMS: servicio|region|imagen:tag|repo|region_repo
ITEMS=()
if [[ "$DRY_RUN" == "1" ]]; then
  ITEMS=("cloudrun-cdn|us-west1|gcp:1.0|gcp-repo|us-west1")
else
  command -v jq >/dev/null || { echo -e "${RED}❌ Falta jq (en Cloud Shell ya viene).${RESET}"; exit 1; }
  REPOS_JSON=$(gcloud artifacts repositories list --format=json 2>/dev/null)
  mapfile -t REPO_NAMES < <(echo "$REPOS_JSON" | jq -r '.[].name')
  declare -A SERVICE_MAP
  for REGION in "${REGIONS[@]}"; do
    SERVICES=$(gcloud run services list --platform managed --region "$REGION" --format=json 2>/dev/null)
    [[ "$SERVICES" == "[]" || -z "$SERVICES" ]] && continue
    while read -r row; do
      SERVICE_NAME=$(echo "$row" | jq -r '.metadata.name')
      IMAGE=$(gcloud run services describe "$SERVICE_NAME" --platform managed \
        --region "$REGION" --format="value(spec.template.spec.containers[0].image)" 2>/dev/null)
      if [[ "$IMAGE" =~ ^([a-z0-9-]+)-docker\.pkg\.dev/([^/]+)/([^/]+)/([^@:/]+)([@:][^ ]+)?$ ]]; then
        KEY="${BASH_REMATCH[1]}|${BASH_REMATCH[3]}"
        SUFFIX="${BASH_REMATCH[5]}"
        [[ "$SUFFIX" == @* ]] && TAG_OR_DIGEST="${BASH_REMATCH[4]}${SUFFIX}" \
          || TAG_OR_DIGEST="${BASH_REMATCH[4]}:${SUFFIX#:}"
      else
        KEY="$REGION|?"; TAG_OR_DIGEST=$(basename "$IMAGE")
      fi
      SERVICE_MAP["$KEY"]+="$SERVICE_NAME|$REGION|$TAG_OR_DIGEST;"
    done < <(echo "$SERVICES" | jq -c '.[]')
  done
  for repo in "${REPO_NAMES[@]}"; do
    REPO_REGION=$(echo "$repo" | cut -d/ -f4); REPO_NAME=$(echo "$repo" | cut -d/ -f6)
    INFO="${SERVICE_MAP[$REPO_REGION|$REPO_NAME]}"
    if [[ -n "$INFO" ]]; then
      IFS=';' read -ra ENTRIES <<< "$INFO"
      for entry in "${ENTRIES[@]}"; do
        [[ -z "$entry" ]] && continue
        IFS='|' read -r S R IMG <<< "$entry"
        ITEMS+=("$S|$R|$IMG|$REPO_NAME|$REPO_REGION")
      done
    else
      ITEMS+=("|||$REPO_NAME|$REPO_REGION")
    fi
  done
fi
echo "✅️ Servicios recolectados exitosamente."
[[ ${#ITEMS[@]} -eq 0 ]] && { echo -e "${RED}❌ No se encontraron servicios ni repositorios.${RESET}"; exit 0; }

INDEX=1
for item in "${ITEMS[@]}"; do
  IFS='|' read -r S R IMG REPO REPO_R <<< "$item"
  echo -e "${YELLOW}$INDEX)${RESET} 📦 ${BOLD}Repositorio:${RESET} ${CYAN}${REPO}${RESET} (${REPO_R})"
  echo -e "  └─ 📸 ${BOLD}Imagen:${RESET} ${GREEN}${IMG:-(ninguna)}${RESET}"
  echo -e "     └─ 🚀 ${BOLD}Servicio:${RESET} ${S:-(ninguno)} ${R:+($R)}"
  ((INDEX++))
done

while true; do
  echo -e "\n${BOLD}0) Salir sin hacer cambios${RESET}"
  read -rp "Seleccione el ítem a gestionar: " SELECCION
  [[ "$SELECCION" =~ ^[0-9]+$ ]] || { echo -e "${RED}❌ Entrada no válida.${RESET}"; continue; }
  [[ "$SELECCION" == "0" ]] && { echo -e "${YELLOW}🚪 Saliendo...${RESET}"; exit 0; }
  IDX=$((SELECCION-1))
  (( IDX >= 0 && IDX < ${#ITEMS[@]} )) && break
  echo -e "${RED}❌ Selección no válida.${RESET}"
done
IFS='|' read -r SERVICE REGION IMAGE_TAG REPO REPO_REGION <<< "${ITEMS[$IDX]}"
if [[ "$IMAGE_TAG" == *@sha256:* ]]; then IMAGE_NAME="${IMAGE_TAG%%@*}"; DIGEST="${IMAGE_TAG##*@}"; TAG=""
elif [[ "$IMAGE_TAG" == *:* ]]; then IMAGE_NAME="${IMAGE_TAG%%:*}"; TAG="${IMAGE_TAG##*:}"; DIGEST=""
else IMAGE_NAME="$IMAGE_TAG"; TAG=""; DIGEST=""; fi

echo -e "\n🛠️ ${BOLD}Opciones para:${RESET}"
echo -e "   🚀 Servicio: ${BOLD}${SERVICE:-(ninguno)}${RESET} ${REGION:+($REGION)}"
echo -e "   📸 Imagen: ${GREEN}${IMAGE_NAME:-(ninguna)}${RESET} ${TAG:+($TAG)}"
echo -e "   📦 Repositorio: ${CYAN}${REPO}${RESET} (${REPO_REGION})"

confirmar() {
  local respuesta
  while true; do
    read -rp "$1 (s/n): " respuesta; respuesta="${respuesta,,}"
    [[ -z "$respuesta" ]] && { echo -e "${YELLOW}❎ Se tomará como NO.${RESET}"; return 1; }
    [[ "$respuesta" == "s" ]] && return 0
    [[ "$respuesta" == "n" ]] && return 1
    echo -e "${RED}⚠️ Escriba s para sí o n para no.${RESET}"
  done
}
DEL_SERVICE=""; DEL_IMAGE=""; DEL_REPO=""
[[ -n "$SERVICE" ]] && confirmar "⛔️ ¿Desea eliminar el servicio de Cloud Run?" && DEL_SERVICE="s"
[[ -n "$IMAGE_NAME" ]] && confirmar "⛔️ ¿Desea eliminar la Imagen Docker del Repositorio?" && DEL_IMAGE="s"
confirmar "⛔️ ¿Desea eliminar el repositorio del Artifact Registry?" && DEL_REPO="s"

IMAGE_PATH="${REPO_REGION}-docker.pkg.dev/$PROJECT_ID/$REPO/$IMAGE_NAME"
if [[ "$DEL_SERVICE" == "s" ]]; then
  echo -e "${CYAN}🗑️ Eliminando servicio ${SERVICE}...${RESET}"
  run gcloud run services delete "$SERVICE" --platform managed --region "$REGION" --quiet
fi
if [[ "$DEL_IMAGE" == "s" && -n "$IMAGE_NAME" ]]; then
  # Protección original: no borrar imagen usada por otro servicio.
  OTHER=0
  if [[ "$DRY_RUN" != "1" ]]; then
    for item in "${ITEMS[@]}"; do
      IFS='|' read -r S R IMG _ _ <<< "$item"
      if [[ "$IMG" == "$IMAGE_TAG" && ( "$S" != "$SERVICE" || "$R" != "$REGION" ) ]]; then OTHER=1; fi
    done
  fi
  if (( OTHER == 1 )); then
    echo -e "${RED}❌ No se puede borrar: otro servicio usa esta imagen.${RESET}"; exit 1
  fi
  if [[ -n "$DIGEST" ]]; then
    echo -e "${CYAN}🗑️ Eliminando imagen por digest...${RESET}"
    run gcloud artifacts docker images delete "$IMAGE_PATH@$DIGEST" --quiet
  elif [[ -n "$TAG" ]]; then
    echo -e "${CYAN}🗑️ Eliminando imagen con tag ${TAG}...${RESET}"
    run gcloud artifacts docker images delete "$IMAGE_PATH:$TAG" --quiet
  else
    echo -e "${RED}❌ No se pudo determinar tag o digest.${RESET}"
  fi
fi
if [[ "$DEL_REPO" == "s" ]]; then
  if [[ "$DRY_RUN" == "1" ]]; then IMAGES_COUNT=0;
  else IMAGES_COUNT=$(gcloud artifacts docker images list \
    "$REPO_REGION-docker.pkg.dev/$PROJECT_ID/$REPO" --format="value(NAME)" 2>/dev/null | wc -l); fi
  if (( IMAGES_COUNT == 0 )); then
    echo -e "${CYAN}🗑️ Eliminando repositorio ${REPO}...${RESET}"
    run gcloud artifacts repositories delete "$REPO" --location="$REPO_REGION" --quiet
  else
    echo -e "${RED}❌ No se puede eliminar: el repositorio contiene imágenes.${RESET}"
  fi
fi
echo -e "${GREEN}✅️ Operación completada.${RESET}"
