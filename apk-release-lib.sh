#!/usr/bin/env bash
# =============================================================================
# apk-release-lib.sh — Helpers compartidos para build/firma/checksum de APK
# =============================================================================
# Source desde build-apk.sh, deploy-android.sh, deploy-mobile.sh, build-android.sh.
# No contiene secretos. Las credenciales de firma se leen solo de entorno.
# =============================================================================

owf_apk_root_dir() {
  local here
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  printf '%s\n' "$here"
}

owf_apk_frontend_dir() {
  printf '%s\n' "$(owf_apk_root_dir)/OWFinanceFrontend2025"
}

owf_apk_read_version() {
  local package_json="${1:-$(owf_apk_frontend_dir)/package.json}"
  local version=""

  if [ ! -f "$package_json" ]; then
    echo "Error: no existe $package_json" >&2
    return 1
  fi

  if command -v python3 >/dev/null 2>&1; then
    version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["version"])' "$package_json")"
  else
    version="$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$package_json" | head -1)"
  fi

  if [ -z "$version" ]; then
    echo "Error: no se pudo leer version desde $package_json" >&2
    return 1
  fi

  printf '%s\n' "$version"
}

owf_apk_capitalize() {
  local value="$1"
  printf '%s%s\n' "$(printf '%s' "$value" | cut -c1 | tr '[:lower:]' '[:upper:]')" "$(printf '%s' "$value" | cut -c2-)"
}

owf_apk_gradle_task() {
  local flavor="$1"
  local build_type="$2"
  printf 'assemble%s%s\n' "$(owf_apk_capitalize "$flavor")" "$(owf_apk_capitalize "$build_type")"
}

owf_apk_output_dir() {
  local android_dir="$1"
  local flavor="$2"
  local build_type="$3"
  printf '%s\n' "$android_dir/app/build/outputs/apk/${flavor}/${build_type}"
}

owf_apk_find_output() {
  local android_dir="$1"
  local flavor="$2"
  local build_type="$3"
  local output_dir
  local candidate

  output_dir="$(owf_apk_output_dir "$android_dir" "$flavor" "$build_type")"

  for candidate in \
    "$output_dir/app-${flavor}-${build_type}.apk" \
    "$output_dir/app-${flavor}-${build_type}-unsigned.apk" \
    "$output_dir/app-${build_type}.apk" \
    "$output_dir/app-${build_type}-unsigned.apk"
  do
    if [ -f "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  if [ -d "$output_dir" ]; then
    candidate="$(find "$output_dir" -maxdepth 1 -type f -name '*.apk' | head -1)"
    if [ -n "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  fi

  echo "Error: no se encontro APK en $output_dir" >&2
  return 1
}

owf_apk_find_build_tool() {
  local tool="$1"
  local sdk_root="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
  local candidate

  if command -v "$tool" >/dev/null 2>&1; then
    command -v "$tool"
    return 0
  fi

  if [ -n "$sdk_root" ] && [ -d "$sdk_root/build-tools" ]; then
    candidate="$(find "$sdk_root/build-tools" -type f -name "$tool" | sort | tail -1)"
    if [ -n "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  fi

  return 1
}

owf_apk_require_signing_env() {
  local missing=()

  [ -n "${OWF_KEYSTORE_PATH:-}" ] || missing+=("OWF_KEYSTORE_PATH")
  [ -n "${OWF_KEYSTORE_PASSWORD:-}" ] || missing+=("OWF_KEYSTORE_PASSWORD")
  [ -n "${OWF_KEY_ALIAS:-}" ] || missing+=("OWF_KEY_ALIAS")
  [ -n "${OWF_KEY_PASSWORD:-}" ] || missing+=("OWF_KEY_PASSWORD")

  if [ "${#missing[@]}" -gt 0 ]; then
    echo "Error: faltan variables de firma: ${missing[*]}" >&2
    echo "  Exporta OWF_KEYSTORE_PATH, OWF_KEYSTORE_PASSWORD, OWF_KEY_ALIAS y OWF_KEY_PASSWORD." >&2
    echo "  Nunca commitees el keystore ni las passwords." >&2
    return 1
  fi

  if [ ! -f "$OWF_KEYSTORE_PATH" ]; then
    echo "Error: no existe el keystore en OWF_KEYSTORE_PATH" >&2
    return 1
  fi

  return 0
}

owf_apk_is_unsigned() {
  local apk="$1"
  case "$apk" in
    *-unsigned.apk) return 0 ;;
  esac

  if command -v unzip >/dev/null 2>&1; then
    if unzip -l "$apk" 2>/dev/null | grep -Eq 'META-INF/.*\.(RSA|DSA|EC|SF)'; then
      return 1
    fi
    return 0
  fi

  return 1
}

owf_apk_cert_report() {
  local apk="$1"
  local apksigner_bin=""
  local report=""

  if apksigner_bin="$(owf_apk_find_build_tool apksigner)"; then
    report="$("$apksigner_bin" verify --print-certs "$apk" 2>&1 || true)"
    printf '%s\n' "$report"
    return 0
  fi

  if command -v keytool >/dev/null 2>&1; then
    report="$(keytool -printcert -jarfile "$apk" 2>&1 || true)"
    printf '%s\n' "$report"
    return 0
  fi

  echo "Error: no hay apksigner ni keytool para inspeccionar la firma" >&2
  return 1
}

owf_apk_assert_release_signed() {
  local apk="$1"
  local report

  if [ ! -f "$apk" ]; then
    echo "Error: APK no encontrado: $apk" >&2
    return 1
  fi

  if owf_apk_is_unsigned "$apk"; then
    echo "Error: el APK no esta firmado: $apk" >&2
    return 1
  fi

  report="$(owf_apk_cert_report "$apk")" || return 1

  if printf '%s\n' "$report" | grep -qiE 'CN=Android Debug|Android Debug'; then
    echo "Error: el APK esta firmado con certificado debug. Se requiere firma release." >&2
    printf '%s\n' "$report" >&2
    return 1
  fi

  if printf '%s\n' "$report" | grep -qiE 'DOES NOT VERIFY|ERROR:|Exception'; then
    echo "Error: la verificacion de firma fallo." >&2
    printf '%s\n' "$report" >&2
    return 1
  fi

  printf '%s\n' "$report"
  return 0
}

owf_apk_sign_release() {
  local input_apk="$1"
  local output_apk="$2"
  local work_dir
  local aligned_apk
  local zipalign_bin=""
  local apksigner_bin=""

  owf_apk_require_signing_env || return 1

  work_dir="$(mktemp -d)"
  aligned_apk="$work_dir/aligned.apk"

  if zipalign_bin="$(owf_apk_find_build_tool zipalign)"; then
    "$zipalign_bin" -f -p 4 "$input_apk" "$aligned_apk"
  else
    echo "Aviso: zipalign no esta disponible; se firmara el APK sin realinear." >&2
    cp "$input_apk" "$aligned_apk"
  fi

  if apksigner_bin="$(owf_apk_find_build_tool apksigner)"; then
    "$apksigner_bin" sign \
      --ks "$OWF_KEYSTORE_PATH" \
      --ks-pass "env:OWF_KEYSTORE_PASSWORD" \
      --ks-key-alias "$OWF_KEY_ALIAS" \
      --key-pass "env:OWF_KEY_PASSWORD" \
      --out "$output_apk" \
      "$aligned_apk"
  elif command -v jarsigner >/dev/null 2>&1; then
    echo "Aviso: apksigner no esta disponible; se usara jarsigner (firma v1)." >&2
    cp "$aligned_apk" "$output_apk"
    jarsigner \
      -keystore "$OWF_KEYSTORE_PATH" \
      -storepass "$OWF_KEYSTORE_PASSWORD" \
      -keypass "$OWF_KEY_PASSWORD" \
      "$output_apk" \
      "$OWF_KEY_ALIAS" >/dev/null
  else
    rm -rf "$work_dir"
    echo "Error: no hay apksigner ni jarsigner para firmar el APK" >&2
    return 1
  fi

  rm -rf "$work_dir"
  owf_apk_assert_release_signed "$output_apk" >/dev/null
}

owf_apk_sha256() {
  local apk="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$apk" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$apk" | awk '{print $1}'
  else
    echo "Error: no hay sha256sum ni shasum" >&2
    return 1
  fi
}

owf_apk_write_checksum_file() {
  local apk="$1"
  local checksum_file="${2:-${apk}.sha256}"
  local hash
  hash="$(owf_apk_sha256 "$apk")" || return 1
  printf '%s  %s\n' "$hash" "$(basename "$apk")" > "$checksum_file"
  printf '%s\n' "$hash"
}
