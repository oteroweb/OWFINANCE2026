#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PHP_SRC="$ROOT_DIR/server/public_html/index.php"

if [ ! -f "$PHP_SRC" ]; then
  echo "Missing $PHP_SRC" >&2
  exit 1
fi

php -l "$PHP_SRC" >/dev/null

TMP_DIR="$(mktemp -d)"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
SERVER_PID=""

cleanup() {
  if [ -n "$SERVER_PID" ]; then
    kill "$SERVER_PID" >/dev/null 2>&1 || true
    wait "$SERVER_PID" >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

mkdir -p "$TMP_DIR/app"
cp "$PHP_SRC" "$TMP_DIR/index.php"
printf 'SPA_OK' > "$TMP_DIR/app/_app.html"

php -S "127.0.0.1:${PORT}" -t "$TMP_DIR" "$TMP_DIR/index.php" >/dev/null 2>&1 &
SERVER_PID=$!

for _ in 1 2 3 4 5 6 7 8 9 10; do
  if curl -s -o /dev/null "http://127.0.0.1:${PORT}/"; then
    break
  fi
  sleep 0.1
done

assert_redirect() {
  local path="$1"
  local expected="$2"
  local headers
  headers="$(curl -sI "http://127.0.0.1:${PORT}${path}")"
  echo "$headers" | grep -q "HTTP/1.1 301"
  echo "$headers" | grep -qi "^Location: ${expected}"
}

assert_redirect "/pricing" "/app/planes"
assert_redirect "/privacy" "/app/privacidad"
assert_redirect "/terms" "/app/terminos"
assert_redirect "/app" "/app/"
assert_redirect "/pricing?utm=1" "/app/planes?utm=1"

SPA_BODY="$(curl -s "http://127.0.0.1:${PORT}/app/planes")"
if [ "$SPA_BODY" != "SPA_OK" ]; then
  echo "Expected SPA fallback for /app/planes, got: $SPA_BODY" >&2
  exit 1
fi

echo "public-html-redirects.test.sh OK"
