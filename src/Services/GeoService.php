<?php
/**
 * CARI-IPTV viewer location
 *
 * Finds the viewer's address behind whatever proxies are in front of the
 * middleware, and the country of that address from a database file on this
 * server (no outside service is asked when someone presses play).
 *
 * The database is DB-IP's free "IP to Country Lite" list, turned into a compact
 * sorted file by tools/geoip-update.php or the upload on the Geo-blocking page:
 *
 *   storage/geoip/country.bin
 *     "CGEO1"  v4 count (uint32 BE)  v6 count (uint32 BE)
 *     v4 records: first address (4 bytes), last address (4), country (2)   sorted
 *     v6 records: first address (16), last address (16), country (2)       sorted
 */

namespace CariIPTV\Services;

class GeoService
{
    public const UNKNOWN = 'XX';
    private string $file;
    private static ?array $countries = null;

    public function __construct(?string $file = null)
    {
        $this->file = $file ?? dirname(__DIR__, 2) . '/storage/geoip/country.bin';
    }

    /** [code => [name, lat, lng]] */
    public static function countries(): array
    {
        return self::$countries ??= require dirname(__DIR__) . '/Config/countries.php';
    }

    public static function countryName(string $cc): string
    {
        return self::countries()[strtoupper($cc)][0] ?? ($cc === self::UNKNOWN ? 'Unknown' : strtoupper($cc));
    }

    /** Great-circle distance in km between two points. */
    public static function distanceKm(float $lat1, float $lng1, float $lat2, float $lng2): float
    {
        $p = M_PI / 180;
        $a = 0.5 - cos(($lat2 - $lat1) * $p) / 2 + cos($lat1 * $p) * cos($lat2 * $p) * (1 - cos(($lng2 - $lng1) * $p)) / 2;
        return 12742 * asin(sqrt(max(0, min(1, $a))));
    }

    public static function isPublicIp(string $ip): bool
    {
        return filter_var($ip, FILTER_VALIDATE_IP, FILTER_FLAG_NO_PRIV_RANGE | FILTER_FLAG_NO_RES_RANGE) !== false;
    }

    /**
     * The viewer's address.
     *
     * $source: 'direct'      the connection's own address
     *          'forwarded'   the last address in X-Forwarded-For (the one our own proxy added)
     *          'cloudflare'  CF-Connecting-IP
     *          'auto'        forwarded when the connection comes from a private address
     *                        (a proxy of ours), direct otherwise
     * A forwarding header is believed only when the connection itself comes from a
     * private address, that is, from our own proxy: anyone can send such a header.
     */
    public static function clientIp(array $server, string $source = 'auto'): string
    {
        $remote = (string) ($server['REMOTE_ADDR'] ?? '');
        $viaProxy = $remote !== '' && !self::isPublicIp($remote);
        if ($source === 'direct' || !$viaProxy) {
            return $remote;
        }
        if ($source === 'cloudflare') {
            $cf = trim((string) ($server['HTTP_CF_CONNECTING_IP'] ?? ''));
            if (filter_var($cf, FILTER_VALIDATE_IP)) {
                return $cf;
            }
        }
        $parts = array_values(array_filter(array_map('trim', explode(',', (string) ($server['HTTP_X_FORWARDED_FOR'] ?? '')))));
        $last = $parts ? end($parts) : '';
        return filter_var($last, FILTER_VALIDATE_IP) ? $last : $remote;
    }

    /** Whether a country database is installed, and what it holds. */
    public function info(): array
    {
        if (!is_file($this->file)) {
            return ['installed' => false];
        }
        $f = fopen($this->file, 'rb');
        $head = fread($f, 13);
        fclose($f);
        if (strlen($head) < 13 || substr($head, 0, 5) !== 'CGEO1') {
            return ['installed' => false];
        }
        $n = unpack('Nv4/Nv6', substr($head, 5));
        return ['installed' => true, 'v4' => $n['v4'], 'v6' => $n['v6'], 'updated_at' => filemtime($this->file), 'bytes' => filesize($this->file)];
    }

    /** The country of an address: two capital letters, or XX when it is not known. */
    public function country(string $ip): string
    {
        $bin = @inet_pton($ip);
        if ($bin === false || !is_file($this->file)) {
            return self::UNKNOWN;
        }
        // an IPv4 address written as IPv6 (::ffff:1.2.3.4)
        if (strlen($bin) === 16 && substr($bin, 0, 12) === str_repeat("\0", 10) . "\xff\xff") {
            $bin = substr($bin, 12);
        }
        $f = @fopen($this->file, 'rb');
        if (!$f) {
            return self::UNKNOWN;
        }
        $head = fread($f, 13);
        if (strlen($head) < 13 || substr($head, 0, 5) !== 'CGEO1') {
            fclose($f);
            return self::UNKNOWN;
        }
        $n = unpack('Nv4/Nv6', substr($head, 5));
        if (strlen($bin) === 4) {
            $base = 13; $count = $n['v4']; $w = 4;
        } else {
            $base = 13 + $n['v4'] * 10; $count = $n['v6']; $w = 16;
        }
        $rec = $w * 2 + 2;
        $lo = 0; $hi = $count - 1; $cc = self::UNKNOWN;
        while ($lo <= $hi) {
            $mid = intdiv($lo + $hi, 2);
            fseek($f, $base + $mid * $rec);
            $r = fread($f, $rec);
            if (strlen($r) < $rec) {
                break;
            }
            if (strcmp($bin, substr($r, 0, $w)) < 0) {
                $hi = $mid - 1;
            } elseif (strcmp($bin, substr($r, $w, $w)) > 0) {
                $lo = $mid + 1;
            } else {
                $cc = substr($r, $w * 2, 2);
                break;
            }
        }
        fclose($f);
        return preg_match('/^[A-Z]{2}$/', $cc) ? $cc : self::UNKNOWN;
    }

    /**
     * Builds the database from DB-IP's CSV (lines of first,last,country; IPv4 and
     * IPv6 mixed; plain or .gz). Returns ['ok', 'v4', 'v6'] or ['ok' => false, 'message'].
     */
    public function buildFromCsv(string $csvPath): array
    {
        $gz = str_ends_with(strtolower($csvPath), '.gz');
        $in = $gz ? @gzopen($csvPath, 'rb') : @fopen($csvPath, 'rb');
        if (!$in) {
            return ['ok' => false, 'message' => 'The file could not be opened.'];
        }
        $dir = dirname($this->file);
        if (!is_dir($dir) && !@mkdir($dir, 0775, true)) {
            return ['ok' => false, 'message' => 'The folder ' . $dir . ' could not be created.'];
        }
        $t4 = tempnam($dir, 'v4'); $t6 = tempnam($dir, 'v6');
        $o4 = fopen($t4, 'wb'); $o6 = fopen($t6, 'wb');
        $n4 = 0; $n6 = 0; $prev4 = ''; $prev6 = ''; $sorted = true;
        while (($line = $gz ? gzgets($in) : fgets($in)) !== false) {
            $p = explode(',', trim($line));
            if (count($p) < 3) {
                continue;
            }
            $a = @inet_pton(trim($p[0], '" '));
            $b = @inet_pton(trim($p[1], '" '));
            $cc = strtoupper(trim($p[2], '" '));
            if ($a === false || $b === false || strlen($a) !== strlen($b) || !preg_match('/^[A-Z]{2}$/', $cc) || $cc === 'ZZ') {
                continue;
            }
            if (strlen($a) === 4) {
                if (strcmp($a, $prev4) < 0) { $sorted = false; }
                $prev4 = $a;
                fwrite($o4, $a . $b . $cc); $n4++;
            } else {
                if (strcmp($a, $prev6) < 0) { $sorted = false; }
                $prev6 = $a;
                fwrite($o6, $a . $b . $cc); $n6++;
            }
        }
        $gz ? gzclose($in) : fclose($in);
        fclose($o4); fclose($o6);
        if ($n4 < 1000 || !$sorted) {
            @unlink($t4); @unlink($t6);
            return ['ok' => false, 'message' => $sorted
                ? 'That does not look like the country list (' . $n4 . ' usable IPv4 lines). Expected lines of first address, last address, country code.'
                : 'The list is not in address order, so it cannot be used.'];
        }
        $tmp = $this->file . '.new';
        $out = fopen($tmp, 'wb');
        fwrite($out, 'CGEO1' . pack('NN', $n4, $n6));
        foreach ([$t4, $t6] as $t) {
            $h = fopen($t, 'rb');
            stream_copy_to_stream($h, $out);
            fclose($h);
            @unlink($t);
        }
        fclose($out);
        rename($tmp, $this->file);
        @chmod($this->file, 0664);
        return ['ok' => true, 'v4' => $n4, 'v6' => $n6];
    }
}
