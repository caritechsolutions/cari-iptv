<?php
/**
 * CARI-IPTV Device linking (TV / Roku / set-top sign-in)
 *
 * A device with no keyboard cannot reasonably take a password, so it signs in
 * by showing a short code (OAuth 2.0 device authorization grant, RFC 8628):
 *
 *   1. device  → start()   gets a secret device_code and a short user_code
 *   2. device shows "go to <site>/link and enter ABCD-EFGH"
 *   3. viewer, signed in on a phone/computer → lookup() then approve()
 *   4. device  → poll()    every few seconds; once approved it receives the
 *                           same session as a password login (issueSession)
 *
 * Only the hash of the device_code is stored. Codes last 15 minutes and are
 * single use. Times are written from PHP so they do not depend on the
 * database server's clock or timezone.
 */

namespace CariIPTV\Services;

use CariIPTV\Core\Database;

class DeviceLinkService
{
    public const TTL = 900;            // seconds a code stays valid
    public const INTERVAL = 5;         // seconds between polls the device should wait
    public const MAX_ATTEMPTS = 10;    // wrong codes per viewer per window
    public const ATTEMPT_WINDOW = 900; // seconds
    /** No vowels (no accidental words) and none of 0/O, 1/I/L, 5/S, 2/Z, 8/B. */
    private const ALPHABET = 'CDFGHJKMNPQRTVWXY34679';
    private const CODE_LENGTH = 8;

    private Database $db;
    private SubscriberAuthService $auth;

    public function __construct(?SubscriberAuthService $auth = null, ?Database $db = null)
    {
        $this->db = $db ?? Database::getInstance();
        $this->auth = $auth ?? new SubscriberAuthService();
    }

    /** Device asks for a code pair. */
    public function start(array $deviceInfo = []): array
    {
        $now = time();
        $this->db->execute("DELETE FROM device_link_codes WHERE expires_at < ?", [$this->ts($now - 86400)]);

        $type = in_array($deviceInfo['device_type'] ?? '', ['web', 'mobile', 'tv', 'stb'], true) ? $deviceInfo['device_type'] : 'tv';
        $name = trim((string) ($deviceInfo['device_name'] ?? ''));
        $name = $name !== '' ? mb_substr($name, 0, 100) : 'TV';

        $deviceCode = bin2hex(random_bytes(32));
        // A live user_code must be unique; collisions are astronomically rare but cheap to rule out
        do {
            $userCode = $this->randomUserCode();
            $clash = $this->db->fetch(
                "SELECT id FROM device_link_codes WHERE user_code = ? AND expires_at > ?",
                [$userCode, $this->ts($now)]
            );
        } while ($clash);

        $this->db->execute(
            "INSERT INTO device_link_codes (device_code_hash, user_code, device_name, device_type, status, ip_address, created_at, expires_at)
             VALUES (?, ?, ?, ?, 'pending', ?, ?, ?)",
            [hash('sha256', $deviceCode), $userCode, $name, $type, $_SERVER['REMOTE_ADDR'] ?? null, $this->ts($now), $this->ts($now + self::TTL)]
        );

        return [
            'device_code' => $deviceCode,
            'user_code' => self::format($userCode),
            'expires_in' => self::TTL,
            'interval' => self::INTERVAL,
        ];
    }

    /**
     * Device polls. Returns one of:
     *   ['status' => 'pending']
     *   ['status' => 'slow_down']            polled faster than INTERVAL
     *   ['status' => 'denied'|'expired'|'invalid']
     *   ['status' => 'approved', 'session' => issueSession() result]
     */
    public function poll(string $deviceCode): array
    {
        $now = time();
        $row = $this->db->fetch("SELECT * FROM device_link_codes WHERE device_code_hash = ?", [hash('sha256', $deviceCode)]);
        if (!$row || $row['status'] === 'consumed') {
            return ['status' => 'invalid'];
        }
        if (strtotime($row['expires_at']) <= $now) {
            return ['status' => 'expired'];
        }
        if ($row['status'] === 'denied') {
            return ['status' => 'denied'];
        }

        $tooFast = $row['last_polled_at'] && ($now - strtotime($row['last_polled_at'])) < (self::INTERVAL - 2);
        $this->db->execute("UPDATE device_link_codes SET last_polled_at = ? WHERE id = ?", [$this->ts($now), $row['id']]);
        if ($row['status'] === 'pending') {
            return ['status' => $tooFast ? 'slow_down' : 'pending'];
        }

        // approved → hand over the session exactly once
        $claimed = $this->db->execute(
            "UPDATE device_link_codes SET status = 'consumed' WHERE id = ? AND status = 'approved'",
            [$row['id']]
        );
        if (!$claimed) {
            return ['status' => 'invalid'];
        }
        $subscriber = $this->db->fetch(
            "SELECT * FROM subscribers WHERE id = ? AND status = 'active' AND is_disabled = 0",
            [$row['subscriber_id']]
        );
        if (!$subscriber) {
            return ['status' => 'denied'];
        }
        $session = $this->auth->issueSession($subscriber, [
            'device_name' => $row['device_name'],
            'device_type' => $row['device_type'],
        ]);
        return ['status' => 'approved', 'session' => $session];
    }

    /** Viewer typed a code: what device is it? (shown before they confirm) */
    public function lookup(int $subscriberId, string $userCode): array
    {
        if ($this->locked($subscriberId)) {
            return ['success' => false, 'code' => 'TOO_MANY_ATTEMPTS', 'error' => 'Too many incorrect codes. Please wait a few minutes and try again.'];
        }
        $row = $this->pending($userCode);
        if (!$row) {
            $this->db->execute("INSERT INTO device_link_attempts (subscriber_id, created_at) VALUES (?, ?)", [$subscriberId, $this->ts(time())]);
            return ['success' => false, 'code' => 'INVALID_CODE', 'error' => 'That code is not valid or has expired. Check the code on your TV and try again.'];
        }
        return ['success' => true, 'device_name' => $row['device_name'], 'device_type' => $row['device_type'],
                'expires_in' => max(0, strtotime($row['expires_at']) - time())];
    }

    /** Viewer confirms (or refuses) the device. */
    public function approve(int $subscriberId, string $userCode, bool $allow = true): array
    {
        $found = $this->lookup($subscriberId, $userCode);
        if (!$found['success']) {
            return $found;
        }
        $done = $this->db->execute(
            "UPDATE device_link_codes SET status = ?, subscriber_id = ?, approved_at = ?
             WHERE user_code = ? AND status = 'pending' AND expires_at > ?",
            [$allow ? 'approved' : 'denied', $subscriberId, $this->ts(time()), self::normalise($userCode), $this->ts(time())]
        );
        if (!$done) {
            return ['success' => false, 'code' => 'INVALID_CODE', 'error' => 'That code is not valid or has expired. Check the code on your TV and try again.'];
        }
        $this->db->execute("DELETE FROM device_link_attempts WHERE subscriber_id = ?", [$subscriberId]);
        return ['success' => true, 'approved' => $allow, 'device_name' => $found['device_name']];
    }

    // ------------------------------------------------------------------

    private function pending(string $userCode): ?array
    {
        $code = self::normalise($userCode);
        if (strlen($code) !== self::CODE_LENGTH) {
            return null;
        }
        return $this->db->fetch(
            "SELECT * FROM device_link_codes WHERE user_code = ? AND status = 'pending' AND expires_at > ?",
            [$code, $this->ts(time())]
        );
    }

    private function locked(int $subscriberId): bool
    {
        $since = $this->ts(time() - self::ATTEMPT_WINDOW);
        $this->db->execute("DELETE FROM device_link_attempts WHERE created_at < ?", [$since]);
        $row = $this->db->fetch(
            "SELECT COUNT(*) AS n FROM device_link_attempts WHERE subscriber_id = ? AND created_at >= ?",
            [$subscriberId, $since]
        );
        return (int) ($row['n'] ?? 0) >= self::MAX_ATTEMPTS;
    }

    private function randomUserCode(): string
    {
        $out = '';
        $max = strlen(self::ALPHABET) - 1;
        for ($i = 0; $i < self::CODE_LENGTH; $i++) {
            $out .= self::ALPHABET[random_int(0, $max)];
        }
        return $out;
    }

    /** "abcd efgh" / "ABCD-EFGH" → "ABCDEFGH" */
    public static function normalise(string $code): string
    {
        return strtoupper(preg_replace('/[^A-Za-z0-9]/', '', $code));
    }

    /** "ABCDEFGH" → "ABCD-EFGH" */
    public static function format(string $code): string
    {
        return substr($code, 0, 4) . '-' . substr($code, 4);
    }

    private function ts(int $t): string
    {
        return date('Y-m-d H:i:s', $t);
    }
}
