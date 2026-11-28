<?php
/**
 * CARI-IPTV Site Key Middleware
 * Validates the X-Site-Key header on the read-only site endpoints (/api/v1/site/*).
 * Keys are created with scripts/site-key.php; only their SHA-256 hash is stored.
 */

namespace CariIPTV\Middleware;

use CariIPTV\Core\Database;

class SiteKeyMiddleware
{
    public static function handle(): bool
    {
        $key = trim($_SERVER['HTTP_X_SITE_KEY'] ?? '');
        if ($key === '') {
            self::unauthorized('Site key required');
            return false;
        }

        try {
            $db = Database::getInstance();
            $row = $db->fetch(
                "SELECT id, last_used_at FROM site_api_keys WHERE key_hash = ? AND is_active = 1",
                [hash('sha256', $key)]
            );
        } catch (\Throwable $e) {
            error_log('Site key lookup failed: ' . $e->getMessage());
            self::unauthorized('Site keys are not available');
            return false;
        }

        if (!$row) {
            self::unauthorized('Invalid or revoked site key');
            return false;
        }

        // Record use at most every 5 minutes to keep writes off the hot path
        if (empty($row['last_used_at']) || strtotime($row['last_used_at'] . ' UTC') < time() - 300) {
            try {
                $db->execute(
                    "UPDATE site_api_keys SET last_used_at = UTC_TIMESTAMP(), last_used_ip = ? WHERE id = ?",
                    [$_SERVER['REMOTE_ADDR'] ?? null, $row['id']]
                );
            } catch (\Throwable $e) {
                // not worth failing the request over
            }
        }

        $_REQUEST['__site_key_id'] = (int) $row['id'];
        return true;
    }

    private static function unauthorized(string $message): void
    {
        http_response_code(401);
        header('Content-Type: application/json; charset=utf-8');
        header('Cache-Control: no-store');
        echo json_encode(['error' => ['code' => 'UNAUTHORIZED', 'message' => $message]]);
        exit;
    }
}
