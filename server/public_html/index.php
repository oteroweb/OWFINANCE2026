<?php
/**
 * Proxy del web root (public_html/index.php).
 *
 * - /api/* y /up → Laravel
 * - /pricing, /privacy, /terms, /app → redirecciones 301 a la SPA bajo /app/
 * - el resto → SPA (_app.html / index.html)
 *
 * Este archivo lo publica deploy-frontend.sh. No desplegar a mano a produccion
 * desde un PR: validar primero en stage con curl -I.
 */
$uri = $_SERVER['REQUEST_URI'] ?? '/';
$path = strtok($uri, '?');
$query = parse_url($uri, PHP_URL_QUERY);

$redirects = [
    '/pricing' => '/app/planes',
    '/pricing/' => '/app/planes',
    '/privacy' => '/app/privacidad',
    '/privacy/' => '/app/privacidad',
    '/terms' => '/app/terminos',
    '/terms/' => '/app/terminos',
    '/app' => '/app/',
];

if (isset($redirects[$path])) {
    $location = $redirects[$path];
    if (is_string($query) && $query !== '') {
        $location .= '?' . $query;
    }
    header('Location: ' . $location, true, 301);
    exit;
}

// /api/* y /up → Laravel backend
if (preg_match('#^/api(/|$)#', $path) || $path === '/up') {
    $laravel_public = __DIR__ . '/../OWFINANCEBACKEND2025/public';
    chdir($laravel_public);
    $_SERVER['DOCUMENT_ROOT'] = $laravel_public;
    $_SERVER['SCRIPT_FILENAME'] = $laravel_public . '/index.php';
    require $laravel_public . '/index.php';
    exit;
}

// Todo lo demas → SPA
// Acepta _app.html (deploy con PHP wrapper) e index.html (deploy directo)
$spa = __DIR__ . '/app/_app.html';
if (!file_exists($spa)) {
    $spa = __DIR__ . '/app/index.html';
}
if (file_exists($spa)) {
    header('Cache-Control: no-cache, no-store, must-revalidate');
    header('Pragma: no-cache');
    header('Expires: 0');
    readfile($spa);
} else {
    http_response_code(503);
    echo 'Frontend not deployed yet';
}
