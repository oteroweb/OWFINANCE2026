#!/usr/bin/env bash
# =============================================================================
# build-apk.sh — Genera APK Android de OWFINANCE (debug o release firmado)
# =============================================================================
# Uso:
#   ./build-apk.sh debug
#   ./build-apk.sh debug install
#   ./build-apk.sh release
#   ./build-apk.sh release --flavor prod
#   ./build-apk.sh release --prepare-downloads
#
# Release usa el flavor prod por defecto (assembleProdRelease), lee la version
# desde OWFinanceFrontend2025/package.json, exige firma release (no debug) y
# escribe el SHA-256. No publica nada en /downloads/ ni toca produccion.
#
# Variables de firma (solo entorno, nunca git):
#   OWF_KEYSTORE_PATH
#   OWF_KEYSTORE_PASSWORD
#   OWF_KEY_ALIAS
#   OWF_KEY_PASSWORD
# =============================================================================
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=apk-release-lib.sh
source "$ROOT_DIR/apk-release-lib.sh"

BUILD_TYPE="debug"
INSTALL=""
FLAVOR="prod"
PREPARE_DOWNLOADS=0
SKIP_QUASAR=0

usage() {
  cat <<'EOF'
Uso: ./build-apk.sh [debug|release] [install] [--flavor prod|dev] [--prepare-downloads] [--skip-quasar]

  debug                 assembleProdDebug (o assembleDevDebug con --flavor dev)
  release               assembleProdRelease, firma y checksum SHA-256
  install               instala el APK resultante via adb
  --prepare-downloads   copia el APK release firmado a releases/downloads/ (local)
  --skip-quasar         reutiliza el ultimo build Capacitor/www
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    debug|release)
      BUILD_TYPE="$1"
      ;;
    install)
      INSTALL="install"
      ;;
    --flavor)
      FLAVOR="${2:-}"
      shift
      ;;
    --prepare-downloads)
      PREPARE_DOWNLOADS=1
      ;;
    --skip-quasar)
      SKIP_QUASAR=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Argumento no reconocido: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
  shift
done

if [ "$FLAVOR" != "prod" ] && [ "$FLAVOR" != "dev" ]; then
  echo "Flavor invalido: $FLAVOR (usa prod o dev)" >&2
  exit 1
fi

if [ "$BUILD_TYPE" = "release" ] && [ "$FLAVOR" != "prod" ]; then
  echo "El APK publicable de produccion debe usar --flavor prod." >&2
  exit 1
fi

FRONTEND_DIR="$ROOT_DIR/OWFinanceFrontend2025"
ANDROID_DIR="$FRONTEND_DIR/src-capacitor/android"
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

echo "Generando APK de OWFINANCE"
echo "=================================================="

if [ ! -d "$FRONTEND_DIR" ]; then
  echo -e "${RED}No se encuentra el directorio $FRONTEND_DIR${NC}"
  exit 1
fi

CURRENT_VERSION="$(owf_apk_read_version "$FRONTEND_DIR/package.json")"
GRADLE_TASK="$(owf_apk_gradle_task "$FLAVOR" "$BUILD_TYPE")"

echo "Version (package.json): $CURRENT_VERSION"
echo "Tipo de build: $BUILD_TYPE"
echo "Flavor: $FLAVOR"
echo "Tarea Gradle: $GRADLE_TASK"
echo "=================================================="

if [ ! -d "$FRONTEND_DIR/src-capacitor" ]; then
  echo -e "${RED}No existe src-capacitor${NC}"
  echo "Ejecuta primero: quasar mode add capacitor"
  exit 1
fi

if [ ! -d "$ANDROID_DIR" ]; then
  echo -e "${YELLOW}Android no esta inicializado. Inicializando...${NC}"
  (
    cd "$FRONTEND_DIR/src-capacitor"
    npx cap add android
  )
fi

if [ "$BUILD_TYPE" = "release" ]; then
  echo -e "${BLUE}Configurando entorno de PRODUCCION...${NC}"
  if [ -f "$FRONTEND_DIR/.env.production" ]; then
    cp "$FRONTEND_DIR/.env.production" "$FRONTEND_DIR/.env"
  else
    echo -e "${YELLOW}No existe .env.production, usando .env actual${NC}"
  fi
  owf_apk_require_signing_env
else
  echo -e "${BLUE}Configurando entorno MOVIL/DEBUG...${NC}"
  if [ -f "$FRONTEND_DIR/.env.mobile" ]; then
    cp "$FRONTEND_DIR/.env.mobile" "$FRONTEND_DIR/.env"
  elif [ -f "$FRONTEND_DIR/.env.development" ]; then
    cp "$FRONTEND_DIR/.env.development" "$FRONTEND_DIR/.env"
  fi
fi

if [ "$SKIP_QUASAR" -eq 0 ]; then
  echo ""
  echo -e "${BLUE}Compilando aplicacion Quasar (Capacitor/Android)...${NC}"
  (
    cd "$FRONTEND_DIR"
    if command -v quasar >/dev/null 2>&1; then
      quasar build -m capacitor -T android
    else
      npx quasar build -m capacitor -T android
    fi
  )
  echo -e "${GREEN}Build de Quasar completado${NC}"

  echo ""
  echo -e "${BLUE}Sincronizando Capacitor...${NC}"
  (
    cd "$FRONTEND_DIR/src-capacitor"
    npx cap sync android
  )
  echo -e "${GREEN}Sync completado${NC}"
fi

echo ""
echo -e "${BLUE}Compilando APK con Gradle (${GRADLE_TASK})...${NC}"
(
  cd "$ANDROID_DIR"
  ./gradlew "$GRADLE_TASK" --no-daemon
)

RAW_APK="$(owf_apk_find_output "$ANDROID_DIR" "$FLAVOR" "$BUILD_TYPE")"
echo -e "${GREEN}APK Gradle: $RAW_APK${NC}"

mkdir -p "$ROOT_DIR/releases/android"
FINAL_APK="$RAW_APK"

if [ "$BUILD_TYPE" = "release" ]; then
  SIGNED_APK="$ROOT_DIR/releases/android/owfinance-${CURRENT_VERSION}-release.apk"
  if owf_apk_is_unsigned "$RAW_APK"; then
    echo -e "${YELLOW}El APK Gradle esta unsigned. Firmando con OWF_KEYSTORE_* ...${NC}"
    owf_apk_sign_release "$RAW_APK" "$SIGNED_APK"
  else
    echo -e "${BLUE}Verificando firma release del APK generado por Gradle...${NC}"
    owf_apk_assert_release_signed "$RAW_APK" >/dev/null
    cp "$RAW_APK" "$SIGNED_APK"
  fi

  echo -e "${BLUE}Verificando que la firma no sea debug...${NC}"
  owf_apk_assert_release_signed "$SIGNED_APK"
  CHECKSUM="$(owf_apk_write_checksum_file "$SIGNED_APK")"
  FINAL_APK="$SIGNED_APK"

  echo ""
  echo -e "${GREEN}APK release firmado${NC}"
  echo "Version:  $CURRENT_VERSION"
  echo "Archivo:  $FINAL_APK"
  echo "SHA-256:  $CHECKSUM"
  echo "Checksum: ${FINAL_APK}.sha256"

  if [ "$PREPARE_DOWNLOADS" -eq 1 ]; then
    DOWNLOADS_DIR="$ROOT_DIR/releases/downloads"
    DOWNLOAD_APK="$DOWNLOADS_DIR/owfinance-${CURRENT_VERSION}.apk"
    mkdir -p "$DOWNLOADS_DIR"
    cp "$FINAL_APK" "$DOWNLOAD_APK"
    owf_apk_write_checksum_file "$DOWNLOAD_APK" "$DOWNLOADS_DIR/owfinance-${CURRENT_VERSION}.apk.sha256" >/dev/null
    cat > "$DOWNLOADS_DIR/SHA256SUMS" <<EOF
$CHECKSUM  owfinance-${CURRENT_VERSION}.apk
EOF
    echo -e "${GREEN}Copia local lista en $DOWNLOAD_APK${NC}"
    echo "Esto NO publica en owfinances.com. Para stage/prod usa ./deploy-downloads.sh"
  fi
else
  DEBUG_COPY="$ROOT_DIR/releases/android/owfinance-${CURRENT_VERSION}-${FLAVOR}-debug.apk"
  cp "$RAW_APK" "$DEBUG_COPY"
  FINAL_APK="$DEBUG_COPY"
  echo "APK debug: $FINAL_APK"
fi

if [ "$INSTALL" = "install" ]; then
  echo ""
  echo -e "${BLUE}Instalando en dispositivo Android...${NC}"
  DEVICES="$(adb devices | grep -c "device$" || true)"
  if [ "$DEVICES" -eq 0 ]; then
    echo -e "${RED}No se encontro ningun dispositivo Android conectado${NC}"
    exit 1
  fi
  adb install -r "$FINAL_APK"
  echo -e "${GREEN}APK instalado en el dispositivo${NC}"
fi

echo ""
echo "=================================================="
echo -e "${GREEN}Proceso completado${NC}"
echo "=================================================="
echo "APK: $FINAL_APK"
echo ""
echo "Publicacion segura (NO se ejecuta sola):"
echo "  1. Backup remoto de /downloads/"
echo "  2. Verificar SHA-256"
echo "  3. ./deploy-downloads.sh stage --dry-run"
echo "  4. ./deploy-downloads.sh stage"
echo "  5. Prod solo con --confirm-prod, despues de validar stage"
echo "  Rollback: restaurar el backup remoto de downloads/"
echo "=================================================="
