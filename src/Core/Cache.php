<?php
/**
 * CARI-IPTV small cache and counters
 *
 * Answers that are the same for every viewer (the content manifest, the guide)
 * are worked out once and reused for a few seconds, and requests are counted
 * for rate limits. Uses APCu when PHP has it, files under storage/cache otherwise.
 */

namespace CariIPTV\Core;

class Cache
{
    private static ?string $dir = null;

    private static function dir(): string
    {
        if (self::$dir === null) {
            self::$dir = dirname(__DIR__, 2) . '/storage/cache/shared';
            if (!is_dir(self::$dir)) {
                @mkdir(self::$dir, 0775, true);
            }
        }
        return self::$dir;
    }

    public static function useDirectory(string $dir): void
    {
        self::$dir = $dir;
        if (!is_dir($dir)) {
            @mkdir($dir, 0775, true);
        }
    }

    private static function apcu(): bool
    {
        return function_exists('apcu_fetch') && (PHP_SAPI !== 'cli' || ini_get('apc.enable_cli'));
    }

    /** The cached value for $key, worked out with $make when it is missing or older than $seconds. */
    public static function remember(string $key, int $seconds, callable $make): mixed
    {
        if ($seconds <= 0) {
            return $make();
        }
        if (self::apcu()) {
            $ok = false;
            $v = apcu_fetch('cari:' . $key, $ok);
            if ($ok) {
                return $v;
            }
            $v = $make();
            apcu_store('cari:' . $key, $v, $seconds);
            return $v;
        }
        $file = self::dir() . '/' . md5($key) . '.cache';
        $st = @stat($file);
        if ($st && $st['mtime'] + $seconds > time()) {
            $raw = @file_get_contents($file);
            if ($raw !== false) {
                $v = @unserialize($raw, ['allowed_classes' => false]);
                if ($v !== false || $raw === serialize(false)) {
                    return $v;
                }
            }
        }
        $v = $make();
        $tmp = $file . '.' . getmypid() . '.tmp';
        if (@file_put_contents($tmp, serialize($v)) !== false) {
            @rename($tmp, $file);
        }
        return $v;
    }

    public static function forget(string $key): void
    {
        if (self::apcu()) {
            apcu_delete('cari:' . $key);
        }
        @unlink(self::dir() . '/' . md5($key) . '.cache');
    }

    /**
     * Counts one more request under $key in the current window of $seconds.
     * Returns the count so far in this window, this request included.
     */
    public static function hit(string $key, int $seconds, ?int $now = null): int
    {
        $now ??= time();
        $window = intdiv($now, max(1, $seconds));
        if (self::apcu()) {
            $k = 'cari:rl:' . $key . ':' . $window;
            $n = apcu_inc($k, 1, $ok, $seconds * 2);
            return $ok ? (int) $n : 1;
        }
        $dir = self::dir() . '/rl';
        if (!is_dir($dir)) {
            @mkdir($dir, 0775, true);
        }
        $file = $dir . '/' . md5($key) . '.n';
        $f = @fopen($file, 'c+');
        if (!$f) {
            return 1;       // counting must never stop a request
        }
        flock($f, LOCK_EX);
        $raw = stream_get_contents($f);
        [$w, $n] = array_pad(explode(' ', (string) $raw), 2, 0);
        $n = ((int) $w === $window) ? (int) $n + 1 : 1;
        ftruncate($f, 0);
        rewind($f);
        fwrite($f, $window . ' ' . $n);
        flock($f, LOCK_UN);
        fclose($f);
        // now and then, clear out counters nobody has touched for an hour
        if (random_int(1, 500) === 1) {
            foreach (glob($dir . '/*.n') ?: [] as $old) {
                if (@filemtime($old) < $now - 3600) {
                    @unlink($old);
                }
            }
        }
        return $n;
    }
}
