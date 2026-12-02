<?php
/**
 * Fetches the country list and builds the database GeoService reads.
 * Used by scripts/geoip-update.php and the Geo-blocking page.
 */

namespace CariIPTV\Services;

class GeoUpdater
{
    public const SOURCE = 'https://download.db-ip.com/free/dbip-country-lite-%s.csv.gz';

    /** @return array{ok:bool, message:string} */
    public static function run(?string $localFile = null): array
    {
        $geo = new GeoService();
        if ($localFile !== null) {
            if (!is_file($localFile)) {
                return ['ok' => false, 'message' => "$localFile is not a file."];
            }
            return self::result($geo->buildFromCsv($localFile));
        }
        $dir = dirname(__DIR__, 2) . '/storage/geoip';
        if (!is_dir($dir) && !@mkdir($dir, 0775, true)) {
            return ['ok' => false, 'message' => "The folder $dir could not be created."];
        }
        $tmp = $dir . '/download.csv.gz';
        $tried = [];
        // this month's list, or last month's when this month's is not out yet
        foreach ([gmdate('Y-m'), gmdate('Y-m', strtotime('first day of last month UTC'))] as $month) {
            $url = sprintf(self::SOURCE, $month);
            $tried[] = $url;
            if (self::download($url, $tmp)) {
                $r = self::result($geo->buildFromCsv($tmp));
                @unlink($tmp);
                if ($r['ok']) {
                    $r['message'] .= " (list of $month)";
                }
                return $r;
            }
        }
        @unlink($tmp);
        return ['ok' => false, 'message' => 'The list could not be downloaded from ' . implode(' or ', $tried)
            . '. Download it on another computer and use the upload instead.'];
    }

    private static function result(array $r): array
    {
        return $r['ok']
            ? ['ok' => true, 'message' => number_format($r['v4']) . ' IPv4 and ' . number_format($r['v6']) . ' IPv6 ranges loaded.']
            : ['ok' => false, 'message' => $r['message']];
    }

    private static function download(string $url, string $to): bool
    {
        if (function_exists('curl_init')) {
            $f = fopen($to, 'wb');
            $c = curl_init($url);
            curl_setopt_array($c, [CURLOPT_FILE => $f, CURLOPT_FOLLOWLOCATION => true, CURLOPT_TIMEOUT => 120, CURLOPT_FAILONERROR => true,
                CURLOPT_USERAGENT => 'cari-iptv geoip-update']);
            $ok = curl_exec($c) !== false && curl_getinfo($c, CURLINFO_HTTP_CODE) === 200;
            curl_close($c);
            fclose($f);
            return $ok && filesize($to) > 100000;
        }
        $ctx = stream_context_create(['http' => ['timeout' => 120, 'user_agent' => 'cari-iptv geoip-update']]);
        $data = @file_get_contents($url, false, $ctx);
        return $data !== false && strlen($data) > 100000 && file_put_contents($to, $data) !== false;
    }
}
