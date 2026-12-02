<?php
/**
 * Fetches this month's country list from DB-IP (free "IP to Country Lite",
 * CC BY 4.0, https://db-ip.com) and builds storage/geoip/country.bin from it.
 *
 *   php scripts/geoip-update.php            fetch and build
 *   php scripts/geoip-update.php FILE       build from a list already on disk (.csv or .csv.gz)
 *
 * Run it monthly (the Geo-blocking page has a button for the same thing).
 */
if (PHP_SAPI !== 'cli') { exit(1); }
$root = dirname(__DIR__);
spl_autoload_register(function ($c) use ($root) {
    $f = $root . '/src/' . str_replace('\\', '/', substr($c, strlen('CariIPTV\\'))) . '.php';
    if (is_file($f)) { require $f; }
});
$r = \CariIPTV\Services\GeoUpdater::run($argv[1] ?? null);
echo ($r['ok'] ? 'ok: ' : 'FAILED: ') . $r['message'] . "\n";
exit($r['ok'] ? 0 : 1);
