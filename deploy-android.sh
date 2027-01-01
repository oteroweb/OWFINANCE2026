#!/usr/bin/env bash
# Deploy local a un dispositivo Android (flavor prod, build debug).
# Uso: ./deploy-android.sh
# No publica en /downloads/ ni genera el APK release firmado.
# Para release: ./build-apk.sh release

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=apk-release-lib.sh
source "$ROOT_DIR/apk-release-lib.sh"

FRONTEND_DIR="$ROOT_DIR/OWFinanceFrontend2025"
FLAVOR="prod"
BUILD_TYPE="debug"

GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

echo ""
echo -e "${BLUE}DEPLOY ANDROID - OWFINANCE${NC}"
echo "=================================================="

echo ""
echo -e "${YELLOW}Incrementando version...${NC}"
CURRENT_VERSION="$(owf_apk_read_version "$FRONTEND_DIR/package.json")"
IFS='.' read -r MAJOR MINOR PATCH <<< "$CURRENT_VERSION"
PATCH=$((PATCH + 1))
NEW_VERSION="$MAJOR.$MINOR.$PATCH"

if sed --version >/dev/null 2>&1; then
  sed -i "s/\"version\": \"$CURRENT_VERSION\"/\"version\": \"$NEW_VERSION\"/" "$FRONTEND_DIR/package.json"
else
  sed -i '' "s/\"version\": \"$CURRENT_VERSION\"/\"version\": \"$NEW_VERSION\"/" "$FRONTEND_DIR/package.json"
fi
echo -e "${GREEN}   $CURRENT_VERSION → $NEW_VERSION${NC}"

echo ""
echo -e "${YELLOW}Verificando dispositivo...${NC}"
DEVICE_NAME="$(adb devices | grep -v "List" | grep "device$" | head -1 | awk '{print $1}')"
if [ -z "$DEVICE_NAME" ]; then
  echo -e "${RED}   No hay dispositivos conectados${NC}"
  echo ""
  echo "   Conecta tu dispositivo y ejecuta:"
  echo "   ./adb-tools.sh info"
  exit 1
fi
echo -e "${GREEN}   Dispositivo encontrado: $DEVICE_NAME${NC}"

echo ""
echo -e "${YELLOW}Configurando entorno mobile...${NC}"
if [ -f "$FRONTEND_DIR/.env.mobile" ]; then
  cp "$FRONTEND_DIR/.env.mobile" "$FRONTEND_DIR/.env"
  echo -e "${GREEN}   Backend remoto configurado${NC}"
else
  echo -e "${YELLOW}   Usando .env actual${NC}"
fi

echo ""
echo -e "${YELLOW}Construyendo APK...${NC}"

echo "   → Building Quasar..."
(
  cd "$FRONTEND_DIR"
  npx quasar build -m capacitor -T android
)
echo -e "${GREEN}   Quasar build completo${NC}"

echo "   → Syncing Capacitor..."
(
  cd "$FRONTEND_DIR/src-capacitor"
  npx cap sync android
)
echo -e "${GREEN}   Capacitor sync completo${NC}"

GRADLE_TASK="$(owf_apk_gradle_task "$FLAVOR" "$BUILD_TYPE")"
echo "   → Building APK (${GRADLE_TASK})..."
(
  cd "$FRONTEND_DIR/src-capacitor/android"
  ./gradlew "$GRADLE_TASK" --no-daemon
)
echo -e "${GREEN}   APK generado${NC}"

APK_PATH="$(owf_apk_find_output "$FRONTEND_DIR/src-capacitor/android" "$FLAVOR" "$BUILD_TYPE")"

echo ""
echo -e "${YELLOW}Instalando en dispositivo...${NC}"
adb -s "$DEVICE_NAME" install -r "$APK_PATH"
APK_SIZE="$(du -h "$APK_PATH" | cut -f1)"
echo -e "${GREEN}   APK instalado exitosamente ($APK_SIZE)${NC}"

echo ""
echo "=================================================="
echo -e "${GREEN}DEPLOY COMPLETO${NC}"
echo "=================================================="
echo -e "   Dispositivo: $DEVICE_NAME"
echo -e "   Version: ${BLUE}v$NEW_VERSION${NC}"
echo -e "   Flavor:  $FLAVOR ($BUILD_TYPE)"
echo -e "   APK: $APK_PATH ($APK_SIZE)"
echo ""
echo "La app ya esta actualizada en tu dispositivo"
echo "   Abre OWFINANCE para ver v$NEW_VERSION"
echo ""
echo "Para el APK release firmado publicable:"
echo "   ./build-apk.sh release"
echo ""
