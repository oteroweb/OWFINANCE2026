#!/usr/bin/env bash
# =============================================================================
# deploy-downloads.sh — Publica releases/downloads/ en <sitio>/downloads/
# =============================================================================
# Uso:
#   ./deploy-downloads.sh stage --dry-run
#   ./deploy-downloads.sh stage
#   ./deploy-downloads.sh prod --confirm-prod
#
# Nunca publica a prod por defecto. Antes de reemplazar:
#   1. Backup remoto de public_html/downloads/
#   2. Verificacion de SHA-256 local
#   3. Upload
#   4. Verificacion de SHA-256 remoto
#   5. Rollback automatico si el checksum remoto no coincide
#
# Este script NO debe ejecutarse contra produccion desde un PR.
# =============================================================================
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=apk-release-lib.sh
source "$ROOT_DIR/apk-release-lib.sh"

ENV=""
DRY_RUN=0
CONFIRM_PROD=0

usage() {
  cat <<'EOF'
Uso: ./deploy-downloads.sh <dev|stage|prod> [--dry-run] [--confirm-prod]

  --dry-run        muestra backup/upload/rollback sin tocar el servidor
  --confirm-prod   obligatorio para publicar en produccion

Rollback manual (despues de un deploy real):
  ssh USER@HOST 'rm -rf ~/public_html/downloads && cp -a ~/public_html/downloads.bak-TIMESTAMP ~/public_html/downloads'
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    dev|stage|prod)
      ENV="$1"
      ;;
    --dry-run)
      DRY_RUN=1
      ;;
    --confirm-prod)
      CONFIRM_PROD=1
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

if [ -z "$ENV" ]; then
  echo "Error: indica el entorno (dev|stage|prod). Ya no hay default a prod." >&2
  usage >&2
  exit 1
fi

if [ "$ENV" = "prod" ] && [ "$CONFIRM_PROD" -ne 1 ]; then
  echo "Error: publicar en produccion requiere --confirm-prod." >&2
  echo "Valida primero en stage. Este PR no despliega a produccion." >&2
  exit 1
fi

# shellcheck source=/dev/null
source "$ROOT_DIR/.deploy/config.sh"
owf_deploy_load_config "$ENV" || { echo "Error cargando config para '$ENV'" >&2; exit 1; }
owf_deploy_validate || exit 1

SRC_DIR="$ROOT_DIR/releases/downloads/"
REMOTE_DIR="public_html/downloads"
STAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_DIR="public_html/downloads.bak-${STAMP}"

if [ ! -d "$SRC_DIR" ]; then
  echo "Error: no existe $SRC_DIR" >&2
  exit 1
fi

VERSION="$(owf_apk_read_version "$ROOT_DIR/OWFinanceFrontend2025/package.json")"
RELEASE_APK="$SRC_DIR/owfinance-${VERSION}.apk"
DEBUG_APK="$SRC_DIR/owfinance-${VERSION}-debug.apk"

if [ -f "$RELEASE_APK" ]; then
  echo "▶ Verificando APK release local v${VERSION}..."
  owf_apk_assert_release_signed "$RELEASE_APK" >/dev/null
  LOCAL_HASH="$(owf_apk_sha256 "$RELEASE_APK")"
  if [ -f "$SRC_DIR/SHA256SUMS" ]; then
    EXPECTED="$(awk -v name="owfinance-${VERSION}.apk" '$2 == name { print $1 }' "$SRC_DIR/SHA256SUMS" | head -1)"
    if [ -n "$EXPECTED" ] && [ "$EXPECTED" != "$LOCAL_HASH" ]; then
      echo "Error: SHA-256 local no coincide con SHA256SUMS" >&2
      echo "  archivo: $LOCAL_HASH" >&2
      echo "  sums:    $EXPECTED" >&2
      exit 1
    fi
  fi
  echo "  SHA-256 local: $LOCAL_HASH"
elif [ -f "$DEBUG_APK" ]; then
  echo "Aviso: solo hay APK debug local ($DEBUG_APK). No es un release firmado." >&2
else
  echo "Aviso: no hay owfinance-${VERSION}.apk en $SRC_DIR" >&2
fi

echo "▶ Entorno:     $ENV"
echo "▶ Origen:      $SRC_DIR"
echo "▶ Destino:     ${DEPLOY_USER}@${DEPLOY_HOST}:~/${REMOTE_DIR}/"
echo "▶ Backup:      ~/${BACKUP_DIR}/"
echo "▶ Sitio:       ${DEPLOY_SITE_URL}/downloads/"

if [ "$DRY_RUN" -eq 1 ]; then
  echo "✔ Dry-run: no se modifico el servidor."
  echo "  Backup previsto: ssh ${DEPLOY_USER}@${DEPLOY_HOST} 'cp -a ~/${REMOTE_DIR} ~/${BACKUP_DIR}'"
  echo "  Upload previsto: rsync ${SRC_DIR} → ~/${REMOTE_DIR}/"
  echo "  Rollback:        ssh ${DEPLOY_USER}@${DEPLOY_HOST} 'rm -rf ~/${REMOTE_DIR} && cp -a ~/${BACKUP_DIR} ~/${REMOTE_DIR}'"
  exit 0
fi

# DEPLOY_SSH_OPTS contiene varias flags; el split es intencional.
# shellcheck disable=SC2086,SC2206
SSH_CMD=(ssh $DEPLOY_SSH_OPTS)

echo "▶ Creando backup remoto de ${REMOTE_DIR}..."
# shellcheck disable=SC2029
"${SSH_CMD[@]}" "${DEPLOY_USER}@${DEPLOY_HOST}" \
  "if [ -d ~/${REMOTE_DIR} ]; then cp -a ~/${REMOTE_DIR} ~/${BACKUP_DIR}; else mkdir -p ~/${REMOTE_DIR}; fi"

echo "▶ Publicando $SRC_DIR → ${DEPLOY_SITE_URL}/downloads/"
# shellcheck disable=SC2086
rsync -avz -e "ssh $DEPLOY_SSH_OPTS" \
  "$SRC_DIR" \
  "${DEPLOY_USER}@${DEPLOY_HOST}:~/${REMOTE_DIR}/"

if [ -f "$RELEASE_APK" ]; then
  echo "▶ Verificando SHA-256 remoto..."
  # shellcheck disable=SC2029
  REMOTE_HASH="$("${SSH_CMD[@]}" "${DEPLOY_USER}@${DEPLOY_HOST}" \
    "sha256sum ~/${REMOTE_DIR}/owfinance-${VERSION}.apk | awk '{print \$1}'")"
  if [ "$REMOTE_HASH" != "$LOCAL_HASH" ]; then
    echo "Error: checksum remoto ($REMOTE_HASH) != local ($LOCAL_HASH). Iniciando rollback..." >&2
    # shellcheck disable=SC2029
    "${SSH_CMD[@]}" "${DEPLOY_USER}@${DEPLOY_HOST}" \
      "rm -rf ~/${REMOTE_DIR} && cp -a ~/${BACKUP_DIR} ~/${REMOTE_DIR}"
    echo "Rollback ejecutado desde ~/${BACKUP_DIR}" >&2
    exit 1
  fi
  echo "  SHA-256 remoto OK: $REMOTE_HASH"
fi

echo "✔ Publicado → ${DEPLOY_SITE_URL}/downloads/"
echo "  Backup conservado en ~/${BACKUP_DIR}"
echo "  Rollback: ssh ${DEPLOY_USER}@${DEPLOY_HOST} 'rm -rf ~/${REMOTE_DIR} && cp -a ~/${BACKUP_DIR} ~/${REMOTE_DIR}'"
