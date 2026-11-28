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

use CariIPTV\Core\Database;

$cmd = $argv[1] ?? '';
$name = trim($argv[2] ?? '');

if (!in_array($cmd, ['add', 'list', 'revoke', 'delete'], true) || ($cmd !== 'list' && $name === '')) {
    fwrite(STDERR, "Usage: php scripts/site-key.php add|revoke|delete \"Site name\"\n       php scripts/site-key.php list\n");
    exit(2);
}

try {
    $db = Database::getInstance();

    if ($cmd === 'add') {
        if ($db->fetch("SELECT id FROM site_api_keys WHERE name = ?", [$name])) {
            fwrite(STDERR, "A key named \"$name\" already exists. Delete it first to issue a new one.\n");
            exit(1);
        }
        $key = 'site_' . bin2hex(random_bytes(24));
        $db->execute(
            "INSERT INTO site_api_keys (name, key_hash, key_prefix) VALUES (?, ?, ?)",
            [$name, hash('sha256', $key), substr($key, 0, 10)]
        );
        echo "Site key for \"$name\" (shown once, store it on the site box):\n\n  $key\n\n";
    } elseif ($cmd === 'list') {
        $rows = $db->fetchAll("SELECT name, key_prefix, is_active, last_used_at, last_used_ip, created_at FROM site_api_keys ORDER BY name");
        if (!$rows) { echo "No site keys.\n"; exit(0); }
        printf("%-30s %-12s %-8s %-20s %-16s %s\n", 'NAME', 'KEY', 'STATE', 'LAST USED (UTC)', 'FROM', 'CREATED');
        foreach ($rows as $r) {
            printf("%-30s %-12s %-8s %-20s %-16s %s\n", $r['name'], $r['key_prefix'] . '..',
                $r['is_active'] ? 'active' : 'revoked', $r['last_used_at'] ?? 'never', $r['last_used_ip'] ?? '-', $r['created_at']);
        }
    } else {
        $n = $cmd === 'revoke'
            ? $db->execute("UPDATE site_api_keys SET is_active = 0 WHERE name = ?", [$name])
            : $db->execute("DELETE FROM site_api_keys WHERE name = ?", [$name]);
        if ($cmd === 'revoke' && !$n && $db->fetch("SELECT id FROM site_api_keys WHERE name = ?", [$name])) $n = 1;
        echo $n ? "Key \"$name\" " . ($cmd === 'revoke' ? "revoked" : "deleted") . ".\n" : "No key named \"$name\".\n";
        exit($n ? 0 : 1);
    }
} catch (Throwable $e) {
    fwrite(STDERR, "Error: " . $e->getMessage() . "\n");
    exit(1);
}
