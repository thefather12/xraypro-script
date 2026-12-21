#!/bin/bash
# 📦 GESTIÓN DE REPOSITORIOS EN ARTIFACT REGISTRY + CLOUD RUN (SSH-WS)
# Versión segura: mismo flujo y ajustes del paquete original, pero el
# contenedor es el proxy local incluido en ./sshws-gcp (no se clona
# ningún repo ajeno) y nada se descarga de internet.
# Prueba sin tocar la cuenta:  TURBO_GCP_DRY_RUN=1 bash build-service-ssh.sh

neutro='\033[0m'; rojo='\033[1;31m'; verde='\033[1;32m'; azul='\033[1;34m'
cyan='\033[1;36m'; amarillo='\033[1;33m'; magenta='\033[1;35m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRY_RUN="${TURBO_GCP_DRY_RUN:-0}"

# En dry-run los comandos que tocan la cuenta solo se imprimen.
run() {
  if [[ "$DRY_RUN" == "1" ]]; then echo -e "${amarillo}[dry-run] $*${neutro}"; return 0; fi
  "$@"
}

spinner() {
  local pid=$1 mensaje="$2" delay=0.1 spinstr='|/-\'
  echo -ne "${cyan}${mensaje} "
  while kill -0 "$pid" 2>/dev/null; do
    local temp=${spinstr#?}; printf " [%c]  " "$spinstr"
    spinstr=$temp${spinstr%"$temp"}; sleep $delay; printf "\b\b\b\b\b\b"
  done
  echo -e " ${verde}✔ Completado${neutro}"
}

echo -e "${cyan}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "⚙️  VERIFICANDO CUENTA ACTIVA Y PROYECTO"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${neutro}"

if [[ "$DRY_RUN" == "1" ]]; then
  ACCOUNT="cuenta@ejemplo.com"; PROJECT_ID="proyecto-ejemplo"
else
  ACCOUNT=$(gcloud config get-value account 2>/dev/null)
  PROJECT_ID=$(gcloud config get-value project 2>/dev/null)
  if [[ -z "$ACCOUNT" || -z "$PROJECT_ID" ]]; then
    echo -e "${rojo}❌ Cuenta o proyecto no configurados.${neutro}"
    echo -e "${amarillo}💡 Iniciando configuración interactiva con 'gcloud init'...${neutro}"
    gcloud init
    ACCOUNT=$(gcloud config get-value account 2>/dev/null)
    PROJECT_ID=$(gcloud config get-value project 2>/dev/null)
    [[ -z "$ACCOUNT" || -z "$PROJECT_ID" ]] && { echo -e "${rojo}❌ La configuración no se completó. Abortando.${neutro}"; exit 1; }
  fi
fi
echo -e "${verde}✅ Cuenta activa: $ACCOUNT${neutro}"
echo -e "${verde}✅ Proyecto activo: $PROJECT_ID${neutro}"
echo -ne "${azul}¿Continuar en esta cuenta/proyecto? (s/n): ${neutro}"; read -r CONF
[[ "${CONF,,}" == "s" ]] || { echo -e "${amarillo}⚠️ Cancelado.${neutro}"; exit 0; }

echo -e "${cyan}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "✅ HABILITANDO APIS NECESARIAS"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${neutro}"
run gcloud services enable artifactregistry.googleapis.com run.googleapis.com cloudbuild.googleapis.com
echo -e "${verde}✅ APIs necesarias activadas${neutro}"

REGIONS=(
  "🇿🇦 africa-south1 (Johannesburgo)" "🇨🇦 northamerica-northeast1 (Montreal)"
  "🇨🇦 northamerica-northeast2 (Toronto)" "🇲🇽 northamerica-south1 (México)"
  "🇧🇷 southamerica-east1 (São Paulo)" "🇨🇱 southamerica-west1 (Santiago)"
  "🇺🇸 us-central1 (Iowa)" "🇺🇸 us-east1 (Carolina del Sur)"
  "🇺🇸 us-east4 (Virginia del Norte)" "🇺🇸 us-east5 (Columbus)"
  "🇺🇸 us-south1 (Dallas)" "🇺🇸 us-west1 (Oregón)"
  "🇺🇸 us-west2 (Los Ángeles)" "🇺🇸 us-west3 (Salt Lake City)"
  "🇺🇸 us-west4 (Las Vegas)" "🇹🇼 asia-east1 (Taiwán)"
  "🇭🇰 asia-east2 (Hong Kong)" "🇯🇵 asia-northeast1 (Tokio)"
  "🇯🇵 asia-northeast2 (Osaka)" "🇰🇷 asia-northeast3 (Seúl)"
  "🇮🇳 asia-south1 (Bombay)" "🇮🇳 asia-south2 (Delhi)"
  "🇸🇬 asia-southeast1 (Singapur)" "🇮🇩 asia-southeast2 (Yakarta)"
  "🇦🇺 australia-southeast1 (Sídney)" "🇦🇺 australia-southeast2 (Melbourne)"
  "🇵🇱 europe-central2 (Varsovia)" "🇫🇮 europe-north1 (Finlandia)"
  "🇸🇪 europe-north2 (Estocolmo)" "🇪🇸 europe-southwest1 (Madrid)"
  "🇧🇪 europe-west1 (Bélgica)" "🇬🇧 europe-west2 (Londres)"
  "🇩🇪 europe-west3 (Fráncfort)" "🇳🇱 europe-west4 (Netherlands)"
  "🇨🇭 europe-west6 (Zúrich)" "🇮🇹 europe-west8 (Milán)"
  "🇫🇷 europe-west9 (París)" "🇩🇪 europe-west10 (Berlín)"
  "🇮🇹 europe-west12 (Turín)" "🇶🇦 me-central1 (Doha)"
  "🇸🇦 me-central2 (Dammam)" "🇮🇱 me-west1 (Tel Aviv)"
)
REGION_CODES=(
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

seleccionar_region() {
  local titulo="$1"
  echo -e "${cyan}📍 $titulo${neutro}" >&2
  for i in "${!REGIONS[@]}"; do printf "%2d) %s\n" $((i+1)) "${REGIONS[$i]}" >&2; done
  while true; do
    echo -ne "${azul}■ Seleccione una región: ${neutro}" >&2; read -r idx
    if [[ "$idx" =~ ^[0-9]+$ ]] && (( idx >= 1 && idx <= ${#REGION_CODES[@]} )); then
      echo "${REGION_CODES[$((idx-1))]}"; return
    fi
    echo -e "${rojo}❌ Selección inválida. Intenta nuevamente.${neutro}" >&2
  done
}

nombre_valido() { [[ "$1" =~ ^[a-z][a-z0-9-]*[a-z0-9]$ ]]; }

echo -e "${cyan}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "📦  GESTIÓN DE REPOSITORIO EN ARTIFACT REGISTRY"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${neutro}"
PS3=$'\033[1;33m📋 Seleccione una opción: \033[0m'
select opcion in "🛠️ Crear nuevo repositorio" "📦 Usar uno existente" "❌ Cancelar"; do
  case $REPLY in
    1)
      REGION=$(seleccionar_region "SELECCIÓN DE REGIÓN PARA EL NUEVO REPOSITORIO")
      echo -e "${verde}✔ Región seleccionada: $REGION${neutro}"
      while true; do
        echo -ne "${azul}✏️ Ingrese el nombre para el nuevo repositorio: ${neutro}"; read -r REPO_NAME
        REPO_NAME=$(echo "$REPO_NAME" | tr -d '\r\n' | xargs)
        nombre_valido "$REPO_NAME" && break
        echo -e "${rojo}❌ Nombre inválido: \"$REPO_NAME\" (minúsculas, números y guiones).${neutro}"
      done
      if [[ "$DRY_RUN" != "1" ]] && gcloud artifacts repositories describe "$REPO_NAME" --location="$REGION" &>/dev/null; then
        echo -e "${amarillo}⚠️ El repositorio '$REPO_NAME' ya existe. Omitiendo creación.${neutro}"
      else
        echo -e "${cyan}🚧 Creando repositorio \"$REPO_NAME\" en \"$REGION\"...${neutro}"
        run gcloud artifacts repositories create "$REPO_NAME" \
          --repository-format=docker --location="$REGION" \
          --description="Repositorio Docker para SSH-WS en GCP" --quiet \
          || { echo -e "${rojo}❌ Error al crear el repositorio.${neutro}"; exit 1; }
        echo -e "${verde}✅ Repositorio creado exitosamente.${neutro}"
      fi
      break ;;
    2)
      echo -e "${cyan}🔍 Buscando repositorios existentes en todas las regiones...${neutro}"
      REPO_LIST=(); REPO_REGIONS=()
      if [[ "$DRY_RUN" == "1" ]]; then
        REPO_LIST=("projects/$PROJECT_ID/locations/us-west1/repositories/gcp-repo"); REPO_REGIONS=("us-west1")
      else
        for region in "${REGION_CODES[@]}"; do
          while read -r repo; do
            [[ -n "$repo" ]] && { REPO_LIST+=("$repo"); REPO_REGIONS+=("$region"); }
          done <<< "$(gcloud artifacts repositories list --location="$region" --format="value(name)" 2>/dev/null)"
        done
      fi
      [[ ${#REPO_LIST[@]} -eq 0 ]] && { echo -e "${rojo}❌ No se encontraron repositorios.${neutro}"; exit 1; }
      PS3="🔢 Seleccione el repositorio que desea usar: "
      select repo in "${REPO_LIST[@]}" "Cancelar"; do
        if [[ "$REPLY" =~ ^[0-9]+$ ]] && (( REPLY >= 1 && REPLY <= ${#REPO_LIST[@]} )); then
          REPO_NAME=$(basename "$repo"); REGION="${REPO_REGIONS[$REPLY-1]}"
          echo -e "${verde}✔ Repositorio seleccionado: $REPO_NAME (Región: $REGION)${neutro}"; break
        elif [[ "$REPLY" == $((${#REPO_LIST[@]}+1)) ]]; then
          echo -e "${amarillo}⚠️ Cancelado por el usuario.${neutro}"; exit 0
        else echo -e "${rojo}❌ Selección inválida.${neutro}"; fi
      done
      break ;;
    3) echo -e "${amarillo}⚠️ Cancelado por el usuario.${neutro}"; exit 0 ;;
    *) echo -e "${rojo}❌ Opción inválida. Intenta nuevamente.${neutro}" ;;
  esac
done

echo -e "${cyan}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🔐 COMPROBANDO AUTENTICACIÓN DOCKER"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${neutro}"
if [[ "$DRY_RUN" == "1" ]] || ! grep -q "$REGION-docker.pkg.dev" ~/.docker/config.json 2>/dev/null; then
  run gcloud auth configure-docker "$REGION-docker.pkg.dev" --quiet
  echo -e "${verde}✅ Docker autenticado correctamente.${neutro}"
else
  echo -e "${verde}🔐 Docker ya autenticado. Omitiendo configuración.${neutro}"
fi

echo -e "${cyan}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🖼️ OPCIÓN DE IMAGEN DOCKER"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${neutro}"
imagen_opcion=""
PS3=$'\e[1;33m📋 Seleccione una opción:\e[0m '
select sel in "🛠️ Crear nueva imagen" "📦 Usar imagen existente" "❌ Cancelar"; do
  case $REPLY in
    1) imagen_opcion="Crear nueva imagen"
       echo -e "${verde}🛠️ Se procederá a crear una nueva imagen Docker...${neutro}"; break ;;
    2)
      FULL_REPO_PATH="$REGION-docker.pkg.dev/$PROJECT_ID/$REPO_NAME"
      OPCIONES=(); OPCIONES_INFO=()
      if [[ "$DRY_RUN" == "1" ]]; then
        OPCIONES=("$FULL_REPO_PATH/gcp:1.0"); OPCIONES_INFO=("gcp:1.0 (Digest: ejemplo)")
      else
        mapfile -t PAQUETES < <(gcloud artifacts docker images list "$FULL_REPO_PATH" --format="value(package)" 2>/dev/null)
        for paquete in "${PAQUETES[@]}"; do
          while IFS=$'\t' read -r tag digest; do
            [[ -z "$tag" ]] && continue
            OPCIONES+=("$FULL_REPO_PATH/$(basename "$paquete"):$(basename "$tag")")
            OPCIONES_INFO+=("$(basename "$paquete"):$(basename "$tag") (Digest: ${digest:0:12})")
          done <<< "$(gcloud artifacts docker tags list "$paquete" --format="value(tag,digest)" 2>/dev/null)"
        done
      fi
      if [[ ${#OPCIONES[@]} -eq 0 ]]; then
        echo -e "${rojo}❌ No se encontraron imágenes etiquetadas.${neutro}"
        echo -e "${amarillo}🔁 Se procederá a crear una nueva imagen.${neutro}"
        imagen_opcion="Crear nueva imagen"; break
      fi
      PS3=$'\e[33mSeleccione una imagen:\e[0m '
      select opcion in "${OPCIONES_INFO[@]}" "Cancelar"; do
        if [[ "$REPLY" =~ ^[0-9]+$ ]] && (( REPLY >= 1 && REPLY <= ${#OPCIONES[@]} )); then
          IMAGE_FULL="${OPCIONES[$REPLY-1]}"
          IMAGE_NAME=$(basename "${IMAGE_FULL%%:*}"); IMAGE_TAG="${IMAGE_FULL##*:}"
          IMAGE_PATH="${IMAGE_FULL%:*}"; imagen_opcion="Usar imagen existente"
          echo -e "${verde}✔ Imagen seleccionada: $IMAGE_NAME:$IMAGE_TAG${neutro}"; break 2
        elif [[ "$REPLY" == $((${#OPCIONES[@]}+1)) ]]; then
          echo -e "${amarillo}⚠️ Cancelado por el usuario.${neutro}"; exit 0
        else echo -e "${rojo}❌ Selección inválida.${neutro}"; fi
      done ;;
    3) echo -e "${amarillo}⚠️ Cancelado por el usuario.${neutro}"; exit 0 ;;
    *) echo -e "${rojo}❌ Opción inválida.${neutro}" ;;
  esac
done

if [[ "$imagen_opcion" == "Crear nueva imagen" ]]; then
  echo -e "${cyan}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "🏗️  CONSTRUCCIÓN DE IMAGEN DOCKER"
  echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${neutro}"
  while true; do
    echo -e "${azul}📛 Ingresa un nombre para la imagen Docker (Enter = 'gcp'):${neutro}"
    read -rp "📝 Nombre de la imagen: " input_image
    IMAGE_NAME="${input_image:-gcp}"; IMAGE_TAG="1.0"
    IMAGE_PATH="$REGION-docker.pkg.dev/$PROJECT_ID/$REPO_NAME/$IMAGE_NAME"
    IMAGE_FULL="$IMAGE_PATH:$IMAGE_TAG"
    nombre_valido "$IMAGE_NAME" || { echo -e "${rojo}❌ Nombre inválido: \"$IMAGE_NAME\".${neutro}"; continue; }
    if [[ "$DRY_RUN" != "1" ]] && gcloud artifacts docker images describe "$IMAGE_FULL" &>/dev/null; then
      echo -e "${rojo}❌ Ya existe '${IMAGE_NAME}:${IMAGE_TAG}'. Elige otro nombre.${neutro}"; continue
    fi
    echo -e "${verde}✅ Nombre válido y disponible: '${IMAGE_NAME}:${IMAGE_TAG}'${neutro}"; break
  done

  # Seguridad: en vez de clonar el repo ajeno, se usa el proxy local
  # incluido en el paquete (./sshws-gcp). Nada se borra ni se descarga.
  echo -e "${cyan}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "📥 USANDO CONTENEDOR LOCAL INCLUIDO (sshws-gcp)"
  echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${neutro}"
  [[ -f "$SCRIPT_DIR/sshws-gcp/Dockerfile" ]] || { echo -e "${rojo}❌ Falta la carpeta sshws-gcp junto a este script.${neutro}"; exit 1; }
  echo -e "${verde}📥 Contenedor local listo: $SCRIPT_DIR/sshws-gcp${neutro}"

  echo -e "${cyan}🐳 CONSTRUYENDO IMAGEN DOCKER${neutro}"
  run docker build -t "$IMAGE_PATH:$IMAGE_TAG" "$SCRIPT_DIR/sshws-gcp" \
    || { echo -e "${rojo}❌ Error al construir la imagen.${neutro}"; exit 1; }
  echo -e "${verde}🐳 Imagen '${IMAGE_PATH}:${IMAGE_TAG}' construida.${neutro}"

  echo -e "${cyan}📤 SUBIENDO IMAGEN A ARTIFACT REGISTRY${neutro}"
  run docker push "$IMAGE_PATH:$IMAGE_TAG" \
    || { echo -e "${rojo}❌ Error al subir la imagen.${neutro}"; exit 1; }
  echo -e "${verde}📦 Imagen subida exitosamente al Artifact Registry.${neutro}"
fi

echo -e "${cyan}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🌐 CONFIGURACION DE DESPLIEGUE DEL SERVICIO CLOUD RUN"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${neutro}"
CLOUD_RUN_REGION=$(seleccionar_region "SELECCIÓN DE REGIÓN PARA DESPLEGAR CLOUD RUN")
echo -e "${verde}✔ Región seleccionada para Cloud Run: $CLOUD_RUN_REGION${neutro}"

while true; do
  echo -e "${azul}📛 Nombre del servicio en Cloud Run (Enter = 'cloudrun-cdn'):${neutro}"
  read -rp "📝 Nombre del servicio: " input_service
  SERVICE_NAME="${input_service:-cloudrun-cdn}"
  nombre_valido "$SERVICE_NAME" || { echo -e "${rojo}❌ Nombre inválido: \"$SERVICE_NAME\".${neutro}"; continue; }
  if [[ "$DRY_RUN" != "1" ]] && gcloud run services describe "$SERVICE_NAME" --region="$CLOUD_RUN_REGION" --platform=managed &>/dev/null; then
    echo -e "${rojo}❌ Ya existe \"$SERVICE_NAME\" en \"$CLOUD_RUN_REGION\". Elige otro.${neutro}"; continue
  fi
  echo -e "${verde}✅ Nombre válido y disponible: \"$SERVICE_NAME\"${neutro}"; break
done

while true; do
  read -rp "🌐 Ingrese su subdominio personalizado (Cloudflare): " DHOST
  if [[ -z "$DHOST" || "$DHOST" != *.* || "$DHOST" == *" "* ]]; then
    echo -e "${rojo}❌ Debe contener al menos un punto y no tener espacios.${neutro}"; continue
  fi
  echo -e "${verde}✅ Se ingresó el subdominio: $DHOST${neutro}"
  echo -ne "${azul}¿Desea continuar con este subdominio? (s/n): ${neutro}"; read -r CONFIRMAR
  [[ "${CONFIRMAR,,}" == "s" ]] && break
done

# Ajustes del original, visibles y editables (protegen la tarjeta).
read -rp "🔌 Puerto destino DPORT (Enter = 22 SSH directo; 8880 = WebSocket XRAYPRO): " input_dport
DPORT="${input_dport:-22}"
read -rp "💾 Memoria (Enter = 1Gi): " input_mem;     MEMORY="${input_mem:-1Gi}"
read -rp "🖥️ CPU (Enter = 2): " input_cpu;           CPU="${input_cpu:-2}"
read -rp "👥 Concurrencia (Enter = 100): " input_con; CONCURRENCY="${input_con:-100}"
read -rp "⏱️ Timeout segundos (Enter = 3600): " input_to; TIMEOUT="${input_to:-3600}"
read -rp "📈 Instancias máximas (Enter = 1, protege la tarjeta): " input_max; MAX_INST="${input_max:-1}"

if [[ "$DRY_RUN" == "1" ]]; then PROJECT_NUMBER="123456789012";
else PROJECT_NUMBER=$(gcloud projects describe "$PROJECT_ID" --format="value(projectNumber)"); fi

echo -e "${cyan}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🚀 DESPLEGANDO SERVICIO EN CLOUD RUN"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${neutro}"
if [[ "$DRY_RUN" == "1" ]]; then
  run gcloud run deploy "$SERVICE_NAME" --image "$IMAGE_PATH:$IMAGE_TAG" \
    --platform managed --region "$CLOUD_RUN_REGION" --allow-unauthenticated \
    --port 8080 --timeout "$TIMEOUT" --concurrency="$CONCURRENCY" \
    --memory="$MEMORY" --cpu="$CPU" --min-instances=0 --max-instances="$MAX_INST" \
    --set-env-vars="DHOST=${DHOST},DPORT=${DPORT}" --quiet --format="value(status.url)"
  SERVICE_URL="https://${SERVICE_NAME}-ejemplo.${CLOUD_RUN_REGION}.run.app"
else
  SERVICE_URL=$(gcloud run deploy "$SERVICE_NAME" \
    --image "$IMAGE_PATH:$IMAGE_TAG" --platform managed \
    --region "$CLOUD_RUN_REGION" --allow-unauthenticated --port 8080 \
    --timeout "$TIMEOUT" --concurrency="$CONCURRENCY" --memory="$MEMORY" \
    --cpu="$CPU" --min-instances=0 --max-instances="$MAX_INST" \
    --set-env-vars="DHOST=${DHOST},DPORT=${DPORT}" --quiet \
    --format="value(status.url)")
  [[ -z "$SERVICE_URL" ]] && { echo -e "${rojo}❌ Error al desplegar el servicio.${neutro}"; exit 1; }
fi
echo -e "${verde}✅ Servicio desplegado correctamente.${neutro}"
REGIONAL_DOMAIN="https://${SERVICE_NAME}-${PROJECT_NUMBER}.${CLOUD_RUN_REGION}.run.app"
echo -e "${verde}"
echo "╔════════════════════════════════════════════════════════════╗"
echo "║ 📦 INFORMACIÓN DEL DESPLIEGUE EN CLOUD RUN                  ║"
echo "╠════════════════════════════════════════════════════════════╣"
echo "║ 🗂️ ID del Proyecto GCP  : $PROJECT_ID"
echo "║ 🔢 Número de Proyecto   : $PROJECT_NUMBER"
echo "║ 🗃️ Repositorio Docker   : $REPO_NAME"
echo "║ 📍 Región Repositorio   : $REGION"
echo "║ 🖼️ Nombre de la Imagen  : $IMAGE_NAME:$IMAGE_TAG"
echo "║ 📛 Nombre del Servicio  : $SERVICE_NAME"
echo "║ 📍 Región Cloud Run     : $CLOUD_RUN_REGION"
echo "║ 🌐 DHOST / DPORT        : $DHOST / $DPORT"
echo "║ 🌐 URL del Servicio     : $SERVICE_URL"
echo "║ 🌐 Dominio Regional     : $REGIONAL_DOMAIN"
echo "╚════════════════════════════════════════════════════════════╝"
echo -e "${neutro}"
echo -e "${azul}Para el Gen: SSL/PAY, Host/IP = dominio run.app, puerto 443,"
echo -e "SNI fonts.googleapis.com, payload GET /sv001 sin Sec-WebSocket-Key.${neutro}"
