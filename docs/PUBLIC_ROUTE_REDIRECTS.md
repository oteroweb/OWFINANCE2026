# Redirects de rutas publicas (`/pricing`, `/privacy`, `/terms`, `/app`)

## Donde vive la config

En produccion, `owfinances.com` no usa Nginx/Cloudflare/Docker desde este repo.
El web root (`public_html/`) entra por `index.php`, que `deploy-frontend.sh`
publica en cada deploy de frontend.

Fuente versionada:

- `server/public_html/index.php`
- publicado por `deploy-frontend.sh` (paso 8)

LiteSpeed sirve archivos existentes (`/downloads/`, assets) antes de pasar por
ese PHP. Las rutas publicas en ingles no existen como archivos, asi que caian
en la SPA y Vue Router respondia 404 de cliente con HTTP 200.

No hay `.htaccess` de raiz, ni config Nginx/Cloudflare/Docker, en
`OWFINANCE2026` que gobierne esas rutas. El `.htaccess` de
`OWFINANCEBackend2025/public/` aplica al front controller de Laravel, no al
proxy de `public_html/`.

## Redirects

| Origen | Destino | Codigo |
|--------|---------|--------|
| `/pricing` | `/app/planes` | 301 |
| `/privacy` | `/app/privacidad` | 301 |
| `/terms` | `/app/terminos` | 301 |
| `/app` | `/app/` | 301 |

`vueRouterBase` web es `/app/`, por eso los destinos llevan ese prefijo.

## Validar en staging (sin tocar produccion)

Despues de un deploy de **frontend a stage** (este PR no despliega):

```bash
curl -I https://<host-stage>/pricing
# Esperado: HTTP 301  Location: /app/planes   (o URL absoluta equivalente)

curl -I https://<host-stage>/privacy
# Esperado: HTTP 301  Location: /app/privacidad

curl -I https://<host-stage>/terms
# Esperado: HTTP 301  Location: /app/terminos

curl -I https://<host-stage>/app
# Esperado: HTTP 301  Location: /app/

curl -I https://<host-stage>/app/planes
# Esperado: HTTP 200
```

Prueba local del proxy:

```bash
bash tests/public-html-redirects.test.sh
```

## Rollback

El `index.php` anterior del servidor se puede restaurar desde backup del
deploy de frontend, o republicando el `index.php` previo. No aplicar este
cambio en produccion hasta validar stage.
