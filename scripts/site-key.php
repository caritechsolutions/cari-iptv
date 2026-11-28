#!/usr/bin/env php
<?php
/**
 * CARI-IPTV site key management
 *
 * Site keys give a site box read-only access to /api/v1/site/* (channel list and guide data).
 *
 *   php scripts/site-key.php add "Worthing Court"    # create a key (shown once)
 *   php scripts/site-key.php list                    # list keys and when they were last used
 *   php scripts/site-key.php revoke "Worthing Court" # switch a key off
 *   php scripts/site-key.php delete "Worthing Court" # remove it completely
 */

define('BASE_PATH', dirname(__DIR__));

$envFile = BASE_PATH . '/.env';
if (file_exists($envFile)) {
    foreach (file($envFile, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $line) {
        if (strpos($line, '#') === 0 || strpos($line, '=') === false) continue;
        list($key, $value) = explode('=', $line, 2);
        $key = trim($key);
        $value = trim($value, " \t\n\r\0\x0B\"'");
        putenv("$key=$value");
        $_ENV[$key] = $value;
    }
}

spl_autoload_register(function ($class) {
    $prefix = 'CariIPTV\\';
    if (strncmp($prefix, $class, strlen($prefix)) !== 0) return;
    $file = BASE_PATH . '/src/' . str_replace('\\', '/', substr($class, strlen($prefix))) . '.php';
    if (file_exists($file)) require $file;
});

use CariIPTV\Services\SiteKeyService;

$cmd = $argv[1] ?? '';
$name = trim($argv[2] ?? '');

if (!in_array($cmd, ['add', 'list', 'revoke', 'delete'], true) || ($cmd !== 'list' && $name === '')) {
    fwrite(STDERR, "Usage: php scripts/site-key.php add|revoke|delete \"Site name\"\n       php scripts/site-key.php list\n");
    exit(2);
}

try {
    $keys = new SiteKeyService();

    if ($cmd === 'add') {
        $created = $keys->create($name);
        echo "Site key for \"$name\" (shown once, store it on the site box):\n\n  {$created['key']}\n\n";
    } elseif ($cmd === 'list') {
        $rows = $keys->all();
        if (!$rows) { echo "No site keys.\n"; exit(0); }
        printf("%-30s %-12s %-8s %-20s %-16s %s\n", 'NAME', 'KEY', 'STATE', 'LAST USED (UTC)', 'FROM', 'CREATED');
        foreach ($rows as $r) {
            printf("%-30s %-12s %-8s %-20s %-16s %s\n", $r['name'], $r['key_prefix'] . '..',
                $r['is_active'] ? 'active' : 'revoked', $r['last_used_at'] ?? 'never', $r['last_used_ip'] ?? '-', $r['created_at']);
        }
    } else {
        $row = $keys->findByName($name);
        if (!$row) { echo "No key named \"$name\".\n"; exit(1); }
        if ($cmd === 'revoke') $keys->setActive((int) $row['id'], false);
        else $keys->delete((int) $row['id']);
        echo "Key \"$name\" " . ($cmd === 'revoke' ? "revoked" : "deleted") . ".\n";
    }
} catch (Throwable $e) {
    fwrite(STDERR, "Error: " . $e->getMessage() . "\n");
    exit(1);
}
