<?php
/**
 * CARI-IPTV edge delivery
 *
 * The middleware never carries video. It knows the edges, decides which one a
 * viewer should use, and signs a token the edge checks by itself:
 *
 *   https://EDGE:PORT/t/TOKEN/NAME/live/master.m3u8
 *   TOKEN = kid.iat.exp.uid.cc.scope.nonce.signature
 *   signature = base64url(HMAC-SHA256(key[kid], everything before the last dot))
 *
 * NAME (the token's scope) is the channel's name on the packager, taken from the
 * channel's stream address (.../NAME/live/master.m3u8).
 */

namespace CariIPTV\Services;

use CariIPTV\Core\Database;

class EdgeService
{
    public const HEALTHY_SECONDS = 20;      // an edge silent for longer takes no new viewers
    public const REPORT_INTERVAL = 5;
    public const DEFAULT_TTL = 21600;       // 6 hours

    private Database $db;
    private SettingsService $settings;
    private ?array $cfg = null;

    public function __construct()
    {
        $this->db = Database::getInstance();
        $this->settings = new SettingsService();
    }

    // ---------------------------------------------------------------- settings
    public function config(): array
    {
        if ($this->cfg === null) {
            $g = $this->settings->getGroup('edge');
            $this->cfg = [
                'enabled' => ($g['edge_delivery'] ?? '1') !== '0',
                'token_ttl' => max(300, min(86400, (int) ($g['token_ttl'] ?? self::DEFAULT_TTL))),
                'geo_mode' => in_array($g['geo_mode'] ?? 'off', ['off', 'allow', 'block'], true) ? ($g['geo_mode'] ?? 'off') : 'off',
                'geo_countries' => self::codes((string) ($g['geo_countries'] ?? '')),
                'geo_unknown' => ($g['geo_unknown'] ?? 'allow') === 'block' ? 'block' : 'allow',
                'local_country' => strtoupper(substr((string) ($g['local_country'] ?? ''), 0, 2)),
                'ip_source' => in_array($g['ip_source'] ?? 'auto', ['auto', 'direct', 'forwarded', 'cloudflare'], true) ? ($g['ip_source'] ?? 'auto') : 'auto',
                'cert_dir' => rtrim((string) ($g['cert_dir'] ?? '/etc/cari-iptv/edge-cert'), '/'),
                'rate_play' => max(0, (int) ($g['rate_play'] ?? 90)),
                'rate_login' => max(0, (int) ($g['rate_login'] ?? 120)),
                'shared_cache' => max(0, min(60, (int) ($g['shared_cache'] ?? 5))),
                'enforce_entitlement' => ($g['enforce_entitlement'] ?? '1') !== '0',
                'vod_origins' => self::origins((string) ($g['vod_origins'] ?? '')),
                'keys_via_edges_only' => ($g['keys_via_edges_only'] ?? '0') === '1',
            ];
        }
        return $this->cfg;
    }

    public function saveConfig(array $in): void
    {
        $allowed = ['edge_delivery', 'token_ttl', 'geo_mode', 'geo_countries', 'geo_unknown', 'local_country', 'ip_source', 'cert_dir', 'rate_play', 'rate_login', 'shared_cache', 'enforce_entitlement', 'vod_origins', 'keys_via_edges_only'];
        foreach ($allowed as $k) {
            if (array_key_exists($k, $in)) {
                $v = is_array($in[$k]) ? ($k === 'vod_origins' ? (string) json_encode($in[$k]) : implode(',', $in[$k])) : (string) $in[$k];
                if ($k === 'geo_countries') {
                    $v = implode(',', self::codes($v));
                }
                if ($k === 'vod_origins') {
                    $v = (string) json_encode((object) self::origins($v));
                }
                $this->settings->set($k, $v, 'edge');
            }
        }
        $this->cfg = null;
    }

    /** '{"1":"http://10.0.0.5:8090/"}' -> [1 => 'http://10.0.0.5:8090']: the address the edges fetch each VOD server from. */
    public static function origins(string $json): array
    {
        $out = [];
        $in = json_decode($json, true);
        foreach (is_array($in) ? $in : [] as $id => $url) {
            $url = rtrim(trim((string) $url), '/');
            if ((int) $id > 0 && preg_match('#^https?://[A-Za-z0-9.\-\[\]:]+(/[A-Za-z0-9._~/\-]*)?$#', $url)) {
                $out[(int) $id] = $url;
            }
        }
        return $out;
    }

    /** "bb, TT;us" -> ['BB','TT','US'] */
    public static function codes(string $list): array
    {
        $out = [];
        foreach (preg_split('/[^A-Za-z]+/', strtoupper($list)) ?: [] as $c) {
            if (strlen($c) === 2) {
                $out[$c] = true;
            }
        }
        return array_keys($out);
    }

    // ---------------------------------------------------------------- tokens
    public static function b64url(string $bin): string
    {
        return rtrim(strtr(base64_encode($bin), '+/', '-_'), '=');
    }

    public static function token(string $kid, string $keyBin, int $iat, int $exp, int $uid, string $cc, string $scope, string $nonce): string
    {
        $cc = preg_match('/^[A-Z]{2}$/', $cc) ? $cc : 'XX';
        $msg = "$kid.$iat.$exp.$uid.$cc.$scope.$nonce";
        return $msg . '.' . self::b64url(hash_hmac('sha256', $msg, $keyBin, true));
    }

    /** The signing keys, newest first: [['kid','key' (hex),'created']]. Makes the first one. */
    public function keys(): array
    {
        $keys = json_decode((string) $this->settings->get('sign_keys', '[]', 'edge'), true);
        if (!is_array($keys) || !$keys) {
            $keys = [self::newKey()];
            $this->settings->set('sign_keys', json_encode($keys), 'edge');
        }
        return $keys;
    }

    private static function newKey(): array
    {
        return ['kid' => 'k' . base_convert((string) time(), 10, 36), 'key' => bin2hex(random_bytes(32)), 'created' => time()];
    }

    /** A new signing key. The one before stays valid until the tokens it signed have run out. */
    public function rotateKey(): void
    {
        $keys = $this->keys();
        $ttl = $this->config()['token_ttl'];
        $keep = array_values(array_filter($keys, fn($k) => ($k['created'] ?? 0) > time() - 2 * $ttl - 86400));
        array_unshift($keep, self::newKey());
        $this->settings->set('sign_keys', json_encode(array_slice($keep, 0, 4)), 'edge');
    }

    public function mint(int $uid, string $cc, string $scope, ?int $ttl = null): array
    {
        $k = $this->keys()[0];
        $ttl ??= $this->config()['token_ttl'];
        $now = time();
        return ['token' => self::token($k['kid'], hex2bin($k['key']), $now, $now + $ttl, $uid, $cc, $scope, self::b64url(random_bytes(9))), 'expires_in' => $ttl];
    }

    // ---------------------------------------------------------------- cutting a viewer off
    public function revocations(): array
    {
        $list = json_decode((string) $this->settings->get('revocations', '[]', 'edge'), true);
        $ttl = $this->config()['token_ttl'];
        return array_values(array_filter(is_array($list) ? $list : [], fn($r) => ($r['before'] ?? 0) > time() - $ttl - 600));
    }

    /** Every stream this account has open stops within a few seconds; they can press play again. */
    public function revokeUser(int $uid): void
    {
        $list = array_values(array_filter($this->revocations(), fn($r) => (int) $r['uid'] !== $uid));
        $list[] = ['uid' => $uid, 'before' => time()];
        $this->settings->set('revocations', json_encode(array_slice($list, -500)), 'edge');
    }

    // ---------------------------------------------------------------- the edges
    public function all(): array
    {
        $rows = $this->db->fetchAll("SELECT * FROM edges ORDER BY name");
        $now = time();
        foreach ($rows as &$r) {
            $r = self::withState($r, $now);
        }
        return $rows;
    }

    public function find(int $id): ?array
    {
        $r = $this->db->fetch("SELECT * FROM edges WHERE id = ?", [$id]);
        return $r ? self::withState($r, time()) : null;
    }

    /** Adds 'state' (up, draining, down, off, new), 'age' and 'load' (0..1 of capacity, null without a limit). */
    public static function withState(array $e, int $now): array
    {
        $last = !empty($e['last_report_at']) ? strtotime($e['last_report_at'] . ' UTC') : 0;
        $e['age'] = $last ? $now - $last : null;
        $fresh = $last && $now - $last <= self::HEALTHY_SECONDS;
        $e['state'] = !(int) $e['enabled'] ? 'off' : (!$last ? 'new' : (!$fresh ? 'down' : ((int) $e['draining'] ? 'draining' : 'up')));
        $load = null;
        if ((int) $e['max_sessions'] > 0) {
            $load = (int) $e['sessions'] / (int) $e['max_sessions'];
        }
        if ((int) $e['max_mbps'] > 0) {
            $load = max($load ?? 0, (float) $e['mbps'] / (int) $e['max_mbps']);
        }
        $e['load'] = $load;
        return $e;
    }

    /** Creates an edge and returns [id, secret]. The secret is shown once; only its hash is kept. */
    public function create(array $d): array
    {
        $secret = self::b64url(random_bytes(30));
        $d = $this->clean($d);
        $now = gmdate('Y-m-d H:i:s');
        $this->db->execute(
            "INSERT INTO edges (name, host, port, country, latitude, longitude, parent_id, max_sessions, max_mbps, enabled, draining, secret_hash, created_at, updated_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            [$d['name'], $d['host'], $d['port'], $d['country'], $d['latitude'], $d['longitude'], $d['parent_id'], $d['max_sessions'], $d['max_mbps'],
             $d['enabled'], $d['draining'], hash('sha256', $secret), $now, $now]
        );
        return [(int) $this->db->lastInsertId(), $secret];
    }

    public function update(int $id, array $d): void
    {
        $d = $this->clean($d);
        if ($d['parent_id'] === $id) {
            $d['parent_id'] = null;
        }
        $this->db->execute(
            "UPDATE edges SET name = ?, host = ?, port = ?, country = ?, latitude = ?, longitude = ?, parent_id = ?, max_sessions = ?, max_mbps = ?,
                    enabled = ?, draining = ?, updated_at = ? WHERE id = ?",
            [$d['name'], $d['host'], $d['port'], $d['country'], $d['latitude'], $d['longitude'], $d['parent_id'], $d['max_sessions'], $d['max_mbps'],
             $d['enabled'], $d['draining'], gmdate('Y-m-d H:i:s'), $id]
        );
    }

    public function setFlag(int $id, string $flag, bool $on): void
    {
        if (in_array($flag, ['enabled', 'draining'], true)) {
            $this->db->execute("UPDATE edges SET $flag = ?, updated_at = ? WHERE id = ?", [$on ? 1 : 0, gmdate('Y-m-d H:i:s'), $id]);
        }
    }

    public function newSecret(int $id): string
    {
        $secret = self::b64url(random_bytes(30));
        $this->db->execute("UPDATE edges SET secret_hash = ?, updated_at = ? WHERE id = ?", [hash('sha256', $secret), gmdate('Y-m-d H:i:s'), $id]);
        return $secret;
    }

    public function delete(int $id): void
    {
        $this->db->execute("UPDATE edges SET parent_id = NULL WHERE parent_id = ?", [$id]);
        $this->db->execute("DELETE FROM edges WHERE id = ?", [$id]);
    }

    private function clean(array $d): array
    {
        $host = strtolower(trim((string) ($d['host'] ?? '')));
        $host = preg_replace('#^https?://#', '', $host);
        $host = preg_replace('#[/:].*$#', '', $host);
        if ($host === '' || !preg_match('/^[a-z0-9.-]+$/', $host)) {
            throw new \InvalidArgumentException('The address must be a host name or IP address, without https:// or a port.');
        }
        $name = trim((string) ($d['name'] ?? ''));
        if ($name === '') {
            throw new \InvalidArgumentException('The edge needs a name.');
        }
        $port = (int) ($d['port'] ?? 8843);
        if ($port < 1 || $port > 65535) {
            throw new \InvalidArgumentException('The port must be between 1 and 65535.');
        }
        $cc = strtoupper(trim((string) ($d['country'] ?? '')));
        $cc = preg_match('/^[A-Z]{2}$/', $cc) ? $cc : 'XX';
        $lat = ($d['latitude'] ?? '') === '' ? null : (float) $d['latitude'];
        $lng = ($d['longitude'] ?? '') === '' ? null : (float) $d['longitude'];
        if (($lat === null || $lng === null) && isset(GeoService::countries()[$cc])) {
            [, $lat, $lng] = GeoService::countries()[$cc];       // the middle of the country until someone says better
        }
        $parent = (int) ($d['parent_id'] ?? 0);
        return [
            'name' => mb_substr($name, 0, 100), 'host' => $host, 'port' => $port, 'country' => $cc, 'latitude' => $lat, 'longitude' => $lng,
            'parent_id' => $parent > 0 ? $parent : null, 'max_sessions' => max(0, (int) ($d['max_sessions'] ?? 0)), 'max_mbps' => max(0, (int) ($d['max_mbps'] ?? 0)),
            'enabled' => !empty($d['enabled']) ? 1 : 0, 'draining' => !empty($d['draining']) ? 1 : 0,
        ];
    }

    // ---------------------------------------------------------------- an edge reports
    /**
     * Takes an edge's report and returns what it needs back, or null when the
     * credential ("ID:SECRET") is wrong.
     */
    public function report(string $credential, array $body): ?array
    {
        [$id, $secret] = array_pad(explode(':', $credential, 2), 2, '');
        $edge = ctype_digit($id) ? $this->db->fetch("SELECT * FROM edges WHERE id = ?", [(int) $id]) : null;
        if (!$edge || !hash_equals($edge['secret_hash'], hash('sha256', $secret))) {
            return null;
        }
        $stats = [
            'uptime' => (int) ($body['uptime'] ?? 0), 'requests' => (int) ($body['requests'] ?? 0), 'hits' => (int) ($body['hits'] ?? 0),
            'misses' => (int) ($body['misses'] ?? 0), 'upstream_errors' => (int) ($body['upstream_errors'] ?? 0), 'denied' => (int) ($body['denied'] ?? 0),
            'cache_bytes' => (float) ($body['cache_bytes'] ?? 0), 'cache_limit_bytes' => (float) ($body['cache_limit_bytes'] ?? 0),
            'disk_free_bytes' => (float) ($body['disk_free_bytes'] ?? 0), 'prefetched' => (int) ($body['prefetched'] ?? 0),
            'channels' => self::counts($body['channels'] ?? []), 'countries' => self::counts($body['countries'] ?? []),
            'cert' => ($body['cert_sha'] ?? '') === 'self-signed' ? 'self-signed' : 'installed',
        ];
        $this->db->execute(
            "UPDATE edges SET last_report_at = ?, sessions = ?, mbps = ?, connections = ?, version = ?, stats = ? WHERE id = ?",
            [gmdate('Y-m-d H:i:s'), max(0, (int) ($body['sessions'] ?? 0)), round(max(0, (float) ($body['mbps'] ?? 0)), 2), max(0, (int) ($body['connections'] ?? 0)),
             substr((string) ($body['version'] ?? ''), 0, 20), json_encode($stats), (int) $id]
        );
        $reply = [
            'ok' => true,
            'interval' => self::REPORT_INTERVAL,
            'keys' => array_map(fn($k) => ['kid' => $k['kid'], 'key' => $k['key']], $this->keys()),
            'revoked' => array_map(fn($r) => ['uid' => (int) $r['uid'], 'before' => (int) $r['before']], $this->revocations()),
            'parent' => '',
            'children' => [],
            'vod' => array_map(fn($v) => ['id' => $v['id'], 'url' => $v['edge_url']], $this->vodServers()),
            'note' => (int) $edge['enabled'] ? '' : 'This edge is switched off in the middleware: no viewers are sent to it.',
        ];
        if (!empty($edge['parent_id'])) {
            $p = $this->db->fetch("SELECT host, port FROM edges WHERE id = ?", [(int) $edge['parent_id']]);
            if ($p) {
                $reply['parent'] = 'https://' . $p['host'] . ':' . (int) $p['port'];
            }
        }
        foreach ($this->db->fetchAll("SELECT host, port FROM edges WHERE parent_id = ? AND enabled = 1", [(int) $id]) as $c) {
            $reply['children'][] = 'https://' . $c['host'] . ':' . (int) $c['port'];
        }
        $cert = $this->certificate();
        if ($cert && ($body['cert_sha'] ?? '') !== $cert['sha']) {
            $reply['cert'] = $cert;
        }
        return $reply;
    }

    private static function counts(mixed $m): array
    {
        $out = [];
        if (is_array($m)) {
            foreach (array_slice($m, 0, 600, true) as $k => $v) {
                if (is_string($k) && preg_match('/^[A-Za-z0-9_-]{1,64}$/', $k)) {
                    $out[$k] = max(0, (int) $v);
                }
            }
        }
        return $out;
    }

    /** The certificate edges should present: ['sha','fullchain','privkey'], or null when there is none yet. */
    public function certificate(): ?array
    {
        $dir = $this->config()['cert_dir'];
        $chain = @file_get_contents($dir . '/fullchain.pem');
        $key = @file_get_contents($dir . '/privkey.pem');
        if (!$chain || !$key || !str_contains($chain, 'BEGIN CERTIFICATE') || !str_contains($key, 'PRIVATE KEY')) {
            return null;
        }
        return ['sha' => hash('sha256', $chain), 'fullchain' => $chain, 'privkey' => $key];
    }

    public function certificateInfo(): array
    {
        $c = $this->certificate();
        if (!$c) {
            return ['installed' => false, 'dir' => $this->config()['cert_dir']];
        }
        $x = @openssl_x509_parse($c['fullchain']);
        $names = $x['extensions']['subjectAltName'] ?? ('CN=' . ($x['subject']['CN'] ?? '?'));
        return ['installed' => true, 'dir' => $this->config()['cert_dir'], 'names' => str_replace('DNS:', '', $names), 'expires' => $x['validTo_time_t'] ?? null];
    }

    // ---------------------------------------------------------------- choosing an edge
    /**
     * The edges a viewer in country $cc should use, best first.
     * Those that are switched on, reporting, not draining and below capacity;
     * the viewer's own country first, then the nearest; the least loaded among equals.
     */
    public static function pick(array $edges, string $cc, int $now, int $max = 3): array
    {
        $countries = GeoService::countries();
        $here = $countries[$cc] ?? null;
        $ok = [];
        foreach ($edges as $e) {
            $e = isset($e['state']) ? $e : self::withState($e, $now);
            if ($e['state'] !== 'up' || ($e['load'] !== null && $e['load'] >= 1.0)) {
                continue;
            }
            $lat = $e['latitude'] !== null ? (float) $e['latitude'] : ($countries[$e['country']][1] ?? null);
            $lng = $e['longitude'] !== null ? (float) $e['longitude'] : ($countries[$e['country']][2] ?? null);
            $km = ($here && $lat !== null && $lng !== null) ? GeoService::distanceKm($here[1], $here[2], $lat, $lng) : 20000.0;
            $e['_same'] = ($cc !== 'XX' && $e['country'] === $cc) ? 0 : 1;
            // edges within about 300 km of each other count as equally near: load decides
            $e['_band'] = (int) floor($km / 300);
            $e['_load'] = $e['load'] ?? min(0.99, (int) $e['sessions'] / 100000);
            $ok[] = $e;
        }
        usort($ok, fn($a, $b) => [$a['_same'], $a['_band'], $a['_load'], $a['id']] <=> [$b['_same'], $b['_band'], $b['_load'], $b['id']]);
        return array_slice($ok, 0, $max);
    }

    /** The channel's name on the packager, from an address ending /NAME/live/master.m3u8; null for other streams. */
    public static function packagerName(array $channel): ?string
    {
        if (preg_match('#^https?://[^/?\s]+(?:/[^?\s]*)?/([A-Za-z0-9_-]+)/live/master\.m3u8$#', trim((string) ($channel['stream_url'] ?? '')), $m)) {
            return $m[1];
        }
        return null;
    }

    /**
     * Where a viewer should fetch $rel (live/master.m3u8, from-START/master.m3u8, START-END/master.m3u8)
     * of a channel. Null when the channel is not on the packager, edge delivery is off, or no edge is up:
     * the caller then gives the channel's own address, as before edges existed.
     */
    public function deliver(array $channel, string $rel, int $uid, string $cc): ?array
    {
        $name = self::packagerName($channel);
        if ($name === null || !$this->config()['enabled']) {
            return null;
        }
        $edges = self::pick($this->db->fetchAll("SELECT * FROM edges WHERE enabled = 1"), $cc, time());
        if (!$edges) {
            return null;
        }
        $t = $this->mint($uid, $cc, $name);
        $urls = array_map(fn($e) => 'https://' . $e['host'] . ':' . (int) $e['port'] . '/t/' . $t['token'] . '/' . $name . '/' . $rel, $edges);
        return ['url' => $urls[0], 'fallback_urls' => array_slice($urls, 1), 'expires_in' => $t['expires_in'], 'edge' => $edges[0]['name']];
    }

    // ---------------------------------------------------------------- films and episodes
    /**
     * The VOD servers in use: id, name, url (the address the middleware itself calls it at, usually
     * on the local network), public_url (the address titles are stored under, when it differs) and
     * edge_url (where the edges beside it fetch from: the address set in Delivery, else url).
     */
    public function vodServers(): array
    {
        try {
            $rows = $this->db->fetchAll("SELECT * FROM vod_servers WHERE is_active = 1 ORDER BY id");
        } catch (\Throwable $e) {
            return [];              // no VOD server has ever been added
        }
        $local = $this->config()['vod_origins'];
        return array_map(fn($r) => [
            'id' => (int) $r['id'], 'name' => (string) $r['name'], 'url' => rtrim((string) $r['url'], '/'),
            'public_url' => rtrim((string) ($r['public_url'] ?? ''), '/'),
            'edge_url' => $local[(int) $r['id']] ?? rtrim((string) $r['url'], '/'),
        ], $rows);
    }

    /**
     * Where a title lives, from its address: [VOD server id, folder] for
     * http(s)://<a VOD server's host>[/any/path]/content/FOLDER/master.m3u8 (or /FOLDER/master.m3u8
     * straight under the host), null for anything else (another host, another kind of stream, or a
     * folder name an edge cannot carry). The host may be the server's public or its own address.
     */
    public static function vodPlace(string $streamUrl, array $servers): ?array
    {
        if (!preg_match('#^https?://([^/?\s:]+)(?::\d+)?(?:(?:/[A-Za-z0-9._~-]+)*/content)?/([A-Za-z0-9_-]{1,48})/master\.m3u8$#', trim($streamUrl), $m)) {
            return null;
        }
        foreach ($servers as $s) {
            foreach ([$s['public_url'] ?? '', $s['url'] ?? ''] as $u) {
                if ($u !== '' && strcasecmp((string) parse_url($u, PHP_URL_HOST), $m[1]) === 0) {
                    return [(int) $s['id'], $m[2]];
                }
            }
        }
        return null;
    }

    /**
     * Where a viewer should fetch a film or an episode from, given its stored address. Null when it
     * is not on one of our VOD servers, edge delivery is off, or no edge is up: the caller then gives
     * the stored address, as before edges existed.
     */
    public function deliverVod(string $streamUrl, int $uid, string $cc): ?array
    {
        if (!$this->config()['enabled']) {
            return null;
        }
        $place = self::vodPlace($streamUrl, $this->vodServers());
        if ($place === null) {
            return null;
        }
        $edges = self::pick($this->db->fetchAll("SELECT * FROM edges WHERE enabled = 1"), $cc, time());
        if (!$edges) {
            return null;
        }
        $name = 'vod' . $place[0] . '_' . $place[1];
        $t = $this->mint($uid, $cc, $name);
        $urls = array_map(fn($e) => 'https://' . $e['host'] . ':' . (int) $e['port'] . '/t/' . $t['token'] . '/' . $name . '/master.m3u8', $edges);
        return ['url' => $urls[0], 'fallback_urls' => array_slice($urls, 1), 'expires_in' => $t['expires_in'], 'edge' => $edges[0]['name']];
    }

    // ---------------------------------------------------------------- geo-blocking
    /** The viewer's country for this request (two letters, XX when unknown). */
    public function viewerCountry(?array $server = null): string
    {
        $server ??= $_SERVER;
        $cfg = $this->config();
        $ip = GeoService::clientIp($server, $cfg['ip_source']);
        if ($cfg['ip_source'] === 'cloudflare' && !GeoService::isPublicIp((string) ($server['REMOTE_ADDR'] ?? ''))) {
            $cf = strtoupper((string) ($server['HTTP_CF_IPCOUNTRY'] ?? ''));
            if (preg_match('/^[A-Z]{2}$/', $cf) && $cf !== 'XX' && $cf !== 'T1') {
                return $cf;
            }
        }
        if ($ip !== '' && !GeoService::isPublicIp($ip)) {
            return $cfg['local_country'] !== '' ? $cfg['local_country'] : GeoService::UNKNOWN;     // someone on our own network
        }
        return (new GeoService())->country($ip);
    }

    /**
     * Whether a country may watch. $rule is the title's own rule (mode, countries) or null.
     * A title's rule replaces the service list for that title.
     */
    public static function geoAllowed(array $cfg, ?array $rule, string $cc): bool
    {
        $mode = $rule['mode'] ?? $cfg['geo_mode'];
        $list = $rule ? self::codes((string) $rule['countries']) : $cfg['geo_countries'];
        if ($mode === 'off' || !$list) {
            return true;
        }
        if ($cc === 'XX') {
            return $cfg['geo_unknown'] !== 'block';
        }
        $in = in_array($cc, $list, true);
        return $mode === 'allow' ? $in : !$in;
    }

    public function rule(string $type, int $id): ?array
    {
        return $this->db->fetch("SELECT * FROM geo_rules WHERE content_type = ? AND content_id = ?", [$type, $id]) ?: null;
    }

    public function rules(): array
    {
        return $this->db->fetchAll(
            "SELECT g.*, COALESCE(c.name, m.title, s.title) AS title
               FROM geo_rules g
               LEFT JOIN channels c ON g.content_type = 'channel' AND c.id = g.content_id
               LEFT JOIN movies m ON g.content_type = 'movie' AND m.id = g.content_id
               LEFT JOIN series s ON g.content_type = 'series' AND s.id = g.content_id
              ORDER BY g.content_type, title"
        );
    }

    public function saveRule(string $type, int $id, string $mode, string $countries): void
    {
        if (!in_array($type, ['channel', 'movie', 'series'], true) || $id <= 0 || !in_array($mode, ['allow', 'block'], true)) {
            throw new \InvalidArgumentException('That rule is not complete.');
        }
        $list = implode(',', self::codes($countries));
        if ($list === '') {
            throw new \InvalidArgumentException('Name at least one country (two-letter codes).');
        }
        $now = gmdate('Y-m-d H:i:s');
        $this->db->execute(
            "INSERT INTO geo_rules (content_type, content_id, mode, countries, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)
             ON DUPLICATE KEY UPDATE mode = VALUES(mode), countries = VALUES(countries), updated_at = VALUES(updated_at)",
            [$type, $id, $mode, $list, $now, $now]
        );
    }

    public function deleteRule(int $ruleId): void
    {
        $this->db->execute("DELETE FROM geo_rules WHERE id = ?", [$ruleId]);
    }

    /** May this request watch this title? */
    public function mayWatchHere(string $type, int $id, string $cc): bool
    {
        $cfg = $this->config();
        if ($cfg['geo_mode'] === 'off') {
            $rule = $this->safeRule($type, $id);
            return $rule ? self::geoAllowed($cfg, $rule, $cc) : true;
        }
        return self::geoAllowed($cfg, $this->safeRule($type, $id), $cc);
    }

    private function safeRule(string $type, int $id): ?array
    {
        try {
            return $this->rule($type, $id);
        } catch (\Throwable $e) {
            return null;        // before the migration has run there are no rules
        }
    }

    // ---------------------------------------------------------------- the dashboard
    public function overview(): array
    {
        $edges = $this->all();
        $byCountry = []; $byChannel = []; $sessions = 0; $mbps = 0.0; $up = 0;
        foreach ($edges as &$e) {
            $s = json_decode((string) ($e['stats'] ?? ''), true) ?: [];
            $e['stats'] = $s;
            unset($e['secret_hash']);
            if ($e['state'] === 'up' || $e['state'] === 'draining') {
                $up++;
                $sessions += (int) $e['sessions'];
                $mbps += (float) $e['mbps'];
                foreach ($s['countries'] ?? [] as $k => $n) { $byCountry[$k] = ($byCountry[$k] ?? 0) + $n; }
                foreach ($s['channels'] ?? [] as $k => $n) { $byChannel[$k] = ($byChannel[$k] ?? 0) + $n; }
            }
        }
        arsort($byCountry); arsort($byChannel);
        $countries = [];
        foreach ($byCountry as $cc => $n) {
            $c = GeoService::countries()[$cc] ?? null;
            $countries[] = ['code' => $cc, 'name' => GeoService::countryName($cc), 'viewers' => $n, 'lat' => $c[1] ?? null, 'lng' => $c[2] ?? null];
        }
        return ['edges' => $edges, 'up' => $up, 'sessions' => $sessions, 'mbps' => round($mbps, 1), 'countries' => $countries, 'channels' => $byChannel,
                'titles' => $this->vodTitles(array_keys($byChannel)), 'now' => time()];
    }

    /**
     * What the edges call a film or an episode (vod1_movie-4) to what a person calls it, for the
     * dashboard: ['vod1_movie-4' => 'Black Sails S1 E3', ...]. Names it cannot place are left out.
     */
    public function vodTitles(array $names): array
    {
        $out = [];
        foreach (array_slice($names, 0, 40) as $name) {
            if (!preg_match('/^vod\d+_([A-Za-z0-9_-]+)$/', (string) $name, $m)) {
                continue;
            }
            $like = '%/' . str_replace('_', '\\_', $m[1]) . '/master.m3u8';
            try {
                $row = $this->db->fetch("SELECT title FROM movies WHERE stream_url LIKE ? LIMIT 1", [$like]);
                if ($row) {
                    $out[$name] = (string) $row['title'];
                    continue;
                }
                $row = $this->db->fetch(
                    "SELECT s.title, sn.season_number, e.episode_number FROM series_episodes e JOIN series s ON s.id = e.series_id
                     JOIN series_seasons sn ON sn.id = e.season_id WHERE e.stream_url LIKE ? LIMIT 1", [$like]);
                if ($row) {
                    $out[$name] = $row['title'] . ' S' . (int) $row['season_number'] . ' E' . (int) $row['episode_number'];
                }
            } catch (\Throwable $e) {
                // the dashboard then shows the edge's own name for it
            }
        }
        return $out;
    }
}
