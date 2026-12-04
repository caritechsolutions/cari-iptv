<?php
/**
 * Tests for edge delivery, geo-blocking and the small cache.
 *
 *   DB_HOST=127.0.0.1 DB_DATABASE=cari_test DB_USERNAME=cari DB_PASSWORD=... php tests/edge_delivery_test.php
 *
 * Needs a database with the schema and migrations loaded (it writes to the edges,
 * geo_rules and settings tables: use a test database, never the live one).
 */
date_default_timezone_set('UTC');
spl_autoload_register(function ($c) {
    $f = __DIR__ . '/../src/' . str_replace('\\', '/', substr($c, strlen('CariIPTV\\'))) . '.php';
    if (is_file($f)) { require $f; }
});
use CariIPTV\Core\Cache;
use CariIPTV\Core\Database;
use CariIPTV\Services\EdgeService;
use CariIPTV\Services\GeoService;

$pass = 0; $fail = 0;
function check(string $what, bool $ok, mixed $detail = null): void
{
    global $pass, $fail;
    if ($ok) { $pass++; return; }
    $fail++;
    echo "FAIL  $what" . ($detail !== null ? '  ' . json_encode($detail) : '') . "\n";
}
if (!str_contains((string) getenv('DB_DATABASE'), 'test')) { fwrite(STDERR, "refusing to run: DB_DATABASE must be a test database\n"); exit(2); }
$tmp = sys_get_temp_dir() . '/cari-edge-test-' . getmypid();
mkdir($tmp);
Cache::useDirectory($tmp . '/cache');

// ---- tokens
$key = random_bytes(32);
$t = EdgeService::token('k1', $key, 1000, 2000, 7, 'BB', 'test1', 'abc');
$parts = explode('.', $t);
check('token has eight parts', count($parts) === 8 && $parts[0] === 'k1' && $parts[4] === 'BB' && $parts[5] === 'test1', $t);
$sig = rtrim(strtr(base64_encode(hash_hmac('sha256', implode('.', array_slice($parts, 0, 7)), $key, true)), '+/', '-_'), '=');
check('token signature', $parts[7] === $sig && preg_match('/^[A-Za-z0-9._*-]+$/', $t) === 1);
check('token: odd country becomes XX', explode('.', EdgeService::token('k1', $key, 1, 2, 7, 'b', 's', 'n'))[4] === 'XX');
check('country lists', EdgeService::codes(' bb, TT;us  x usa BB') === ['BB', 'TT', 'US']);

// ---- where the viewer is
check('direct connection: its own address', GeoService::clientIp(['REMOTE_ADDR' => '8.8.8.8', 'HTTP_X_FORWARDED_FOR' => '1.1.1.1']) === '8.8.8.8');
check('behind our proxy: the address the proxy added', GeoService::clientIp(['REMOTE_ADDR' => '192.168.1.5', 'HTTP_X_FORWARDED_FOR' => '9.9.9.9, 200.1.2.3']) === '200.1.2.3');
check('a forged header from outside is ignored', GeoService::clientIp(['REMOTE_ADDR' => '200.1.2.3', 'HTTP_CF_CONNECTING_IP' => '1.1.1.1'], 'cloudflare') === '200.1.2.3');
check('cloudflare behind our proxy', GeoService::clientIp(['REMOTE_ADDR' => '10.0.0.2', 'HTTP_CF_CONNECTING_IP' => '190.4.5.6', 'HTTP_X_FORWARDED_FOR' => '190.4.5.6, 172.70.1.1'], 'cloudflare') === '190.4.5.6');
check('direct setting ignores headers', GeoService::clientIp(['REMOTE_ADDR' => '10.0.0.2', 'HTTP_X_FORWARDED_FOR' => '200.1.2.3'], 'direct') === '10.0.0.2');

// ---- the country database
$csv = $tmp . '/c.csv';
$lines = [];
for ($i = 1; $i <= 1200; $i++) { $lines[] = long2ip($i << 16) . ',' . long2ip(($i << 16) + 65535) . ',' . ($i === 200 ? 'BB' : ($i === 201 ? 'TT' : 'US')); }
$lines[] = '2001:db8::,2001:db8::ffff,GY';
$lines[] = '2a00::,2a00:ffff:ffff:ffff:ffff:ffff:ffff:ffff,GB';
file_put_contents($csv, implode("\n", $lines) . "\n");
$geo = new GeoService($tmp . '/geo/country.bin');
check('no database: unknown', $geo->country('1.2.3.4') === 'XX' && $geo->info()['installed'] === false);
$r = $geo->buildFromCsv($csv);
check('database built', $r['ok'] && $r['v4'] === 1200 && $r['v6'] === 2, $r);
check('lookups', $geo->country('0.200.0.0') === 'BB' && $geo->country('0.200.255.255') === 'BB' && $geo->country('0.201.0.1') === 'TT'
    && $geo->country('0.5.9.9') === 'US' && $geo->country('0.0.0.5') === 'XX' && $geo->country('9.9.9.9') === 'XX');
check('IPv6 lookups', $geo->country('2001:db8::5') === 'GY' && $geo->country('2a00:1::1') === 'GB' && $geo->country('2001:db9::1') === 'XX');
check('IPv4 written as IPv6', $geo->country('::ffff:0.200.1.1') === 'BB' && $geo->country('nonsense') === 'XX');
file_put_contents($csv . '.gz', gzencode(implode("\n", $lines) . "\n"));
check('gzipped list', (new GeoService($tmp . '/geo2/country.bin'))->buildFromCsv($csv . '.gz')['ok'] === true);
file_put_contents($tmp . '/bad.csv', "hello\nworld\n");
check('a wrong file is refused and the old database kept', $geo->buildFromCsv($tmp . '/bad.csv')['ok'] === false && $geo->country('0.200.0.0') === 'BB');
check('distance', abs(GeoService::distanceKm(13.19, -59.54, 10.69, -61.22) - 333) < 15);

// ---- geo rules
$cfg = ['geo_mode' => 'allow', 'geo_countries' => ['BB', 'TT'], 'geo_unknown' => 'allow'];
check('service list: allowed and not', EdgeService::geoAllowed($cfg, null, 'BB') && !EdgeService::geoAllowed($cfg, null, 'US'));
check('unknown country follows the setting', EdgeService::geoAllowed($cfg, null, 'XX') && !EdgeService::geoAllowed(['geo_unknown' => 'block'] + $cfg, null, 'XX'));
check('a title rule replaces the service list', EdgeService::geoAllowed($cfg, ['mode' => 'allow', 'countries' => 'US'], 'US') && !EdgeService::geoAllowed($cfg, ['mode' => 'allow', 'countries' => 'US'], 'BB'));
check('block lists', !EdgeService::geoAllowed($cfg, ['mode' => 'block', 'countries' => 'us,gb'], 'GB') && EdgeService::geoAllowed($cfg, ['mode' => 'block', 'countries' => 'us,gb'], 'JM'));
check('off means everywhere', EdgeService::geoAllowed(['geo_mode' => 'off', 'geo_countries' => ['BB'], 'geo_unknown' => 'block'], null, 'US'));
check('an empty list blocks nobody', EdgeService::geoAllowed(['geo_mode' => 'allow', 'geo_countries' => [], 'geo_unknown' => 'allow'], null, 'US'));

// ---- choosing an edge
$now = 1_800_000_000;
$mk = fn($id, $cc, $o = []) => $o + ['id' => $id, 'name' => "e$id", 'host' => "e$id.x", 'port' => 8843, 'country' => $cc, 'latitude' => null, 'longitude' => null,
    'enabled' => 1, 'draining' => 0, 'max_sessions' => 0, 'max_mbps' => 0, 'sessions' => 0, 'mbps' => 0, 'last_report_at' => gmdate('Y-m-d H:i:s', $now - 3)];
$ids = fn($l) => array_column($l, 'id');
$set = [$mk(1, 'BB'), $mk(2, 'TT'), $mk(3, 'US'), $mk(4, 'GB')];
check('own country first, then the nearest', $ids(EdgeService::pick($set, 'TT', $now)) === [2, 1, 3], $ids(EdgeService::pick($set, 'TT', $now)));
check('no edge at home: the nearest', $ids(EdgeService::pick($set, 'LC', $now))[0] === 1 && $ids(EdgeService::pick($set, 'FR', $now))[0] === 4);
check('unknown country still gets edges', count(EdgeService::pick($set, 'XX', $now)) === 3);
$set2 = [$mk(1, 'BB', ['max_sessions' => 100, 'sessions' => 90]), $mk(2, 'BB', ['max_sessions' => 100, 'sessions' => 10]), $mk(3, 'BB', ['max_sessions' => 100, 'sessions' => 100])];
check('least loaded among equals, full ones left out', $ids(EdgeService::pick($set2, 'BB', $now)) === [2, 1]);
check('bandwidth limit counts too', $ids(EdgeService::pick([$mk(1, 'BB', ['max_mbps' => 100, 'mbps' => 100.5]), $mk(2, 'TT')], 'BB', $now)) === [2]);
$set3 = [$mk(1, 'BB', ['draining' => 1]), $mk(2, 'BB', ['enabled' => 0]), $mk(3, 'BB', ['last_report_at' => gmdate('Y-m-d H:i:s', $now - 60)]), $mk(4, 'BB', ['last_report_at' => null]), $mk(5, 'US')];
check('draining, off, silent and never-seen edges take no viewers', $ids(EdgeService::pick($set3, 'BB', $now)) === [5]);
check('states', array_column(array_map(fn($e) => EdgeService::withState($e, $now), $set3), 'state') === ['draining', 'off', 'down', 'new', 'up']);
check('nothing up: nothing offered', EdgeService::pick([$mk(1, 'BB', ['enabled' => 0])], 'BB', $now) === []);
check('packager name', EdgeService::packagerName(['stream_url' => 'https://pack1.caritech.net/test1/live/master.m3u8']) === 'test1'
    && EdgeService::packagerName(['stream_url' => 'http://10.0.0.5:8560/cbc-tv8/live/master.m3u8 ']) === 'cbc-tv8'
    && EdgeService::packagerName(['stream_url' => 'https://other.example/stream/index.m3u8']) === null
    && EdgeService::packagerName(['stream_url' => 'https://x/a/b/../live/master.m3u8']) === null);

// ---- the small cache and counters
$n = 0;
$v1 = Cache::remember('k', 30, function () use (&$n) { $n++; return ['a' => 1]; });
$v2 = Cache::remember('k', 30, function () use (&$n) { $n++; return ['a' => 2]; });
check('worked out once', $n === 1 && $v1 === ['a' => 1] && $v2 === ['a' => 1]);
check('zero seconds: always worked out', Cache::remember('k', 0, fn() => 5) === 5);
Cache::forget('k');
check('forgotten', Cache::remember('k', 30, fn() => 9) === 9);
check('counting in a window', Cache::hit('u1', 60, 1000) === 1 && Cache::hit('u1', 60, 1001) === 2 && Cache::hit('u2', 60, 1001) === 1 && Cache::hit('u1', 60, 1070) === 1);

// ---- with the database
$db = Database::getInstance();
$db->execute("DELETE FROM edges"); $db->execute("DELETE FROM geo_rules"); $db->execute("DELETE FROM vod_servers"); $db->execute("DELETE FROM settings WHERE `group` = 'edge'");
$svc = new EdgeService();
check('defaults', $svc->config()['token_ttl'] === 21600 && $svc->config()['geo_mode'] === 'off' && $svc->config()['enabled'] === true);
$keys = $svc->keys();
check('a signing key is made and kept', count($keys) === 1 && strlen($keys[0]['key']) === 64 && (new EdgeService())->keys() === $keys);
[$id1, $secret1] = $svc->create(['name' => 'Barbados 1', 'host' => 'https://edge1.example.net:8843/', 'port' => 8843, 'country' => 'bb', 'enabled' => 1]);
[$id2, $secret2] = $svc->create(['name' => 'Trinidad', 'host' => 'edge2.example.net', 'port' => 9443, 'country' => 'TT', 'parent_id' => $id1, 'enabled' => 1, 'max_sessions' => 50]);
$e1 = $svc->find($id1);
check('edge stored, address tidied, placed in its country', $e1['host'] === 'edge1.example.net' && $e1['country'] === 'BB' && abs($e1['latitude'] - 13.19) < 0.01 && $e1['state'] === 'new');
check('the secret is not stored', !str_contains(json_encode($e1), $secret1) && $e1['secret_hash'] === hash('sha256', $secret1));
foreach ([['name' => '', 'host' => 'a.b'], ['name' => 'x', 'host' => 'bad host!'], ['name' => 'x', 'host' => 'a.b', 'port' => 99999]] as $bad) {
    try { $svc->create($bad); check('bad edge refused', false, $bad); } catch (InvalidArgumentException $e) { check('bad edge refused', true); }
}
$ch = ['id' => 5, 'stream_url' => 'https://pack1.example.net/test1/live/master.m3u8'];
check('no edge reporting yet: the channel\'s own address is used', $svc->deliver($ch, 'live/master.m3u8', 7, 'BB') === null);
check('wrong secret', $svc->report("$id1:nope", []) === null && $svc->report("999:$secret1", []) === null && $svc->report('junk', []) === null);
$rep = $svc->report("$id1:$secret1", ['version' => '0.1.0', 'sessions' => 12, 'mbps' => 40.5, 'connections' => 20, 'cert_sha' => 'self-signed',
    'channels' => ['test1' => 12, 'bad key!' => 4], 'countries' => ['BB' => 10, 'TT' => 2]]);
check('report answered', $rep['ok'] && $rep['keys'][0]['kid'] === $keys[0]['kid'] && $rep['parent'] === '' && $rep['children'] === ['https://edge2.example.net:9443'] && !isset($rep['cert']), $rep);
$rep2 = $svc->report("$id2:$secret2", ['sessions' => 3, 'mbps' => 9, 'countries' => ['TT' => 3], 'channels' => ['test1' => 3]]);
check('a fed edge is told its parent', $rep2['parent'] === 'https://edge1.example.net:8843' && $rep2['children'] === []);
$d = $svc->deliver($ch, 'live/master.m3u8', 7, 'TT');
check('a viewer in Trinidad gets the Trinidad edge, Barbados as fallback',
    str_starts_with($d['url'], 'https://edge2.example.net:9443/t/') && str_ends_with($d['url'], '/test1/live/master.m3u8')
    && count($d['fallback_urls']) === 1 && str_starts_with($d['fallback_urls'][0], 'https://edge1.example.net:8843/t/') && $d['expires_in'] === 21600, $d);
$tok = explode('/', parse_url($d['url'], PHP_URL_PATH))[2];
$tp = explode('.', $tok);
check('the token names the viewer, country and channel', $tp[3] === '7' && $tp[4] === 'TT' && $tp[5] === 'test1' && (int) $tp[2] - (int) $tp[1] === 21600
    && $tp[7] === EdgeService::b64url(hash_hmac('sha256', implode('.', array_slice($tp, 0, 7)), hex2bin($keys[0]['key']), true)));
check('the same token works on the fallback', explode('/', parse_url($d['fallback_urls'][0], PHP_URL_PATH))[2] === $tok);
check('other streams are left alone', $svc->deliver(['id' => 6, 'stream_url' => 'https://cdn.example/x.m3u8'], 'live/master.m3u8', 7, 'BB') === null);

// ---- films and episodes
$db->execute("DELETE FROM vod_servers");
$db->execute("INSERT INTO vod_servers (id, name, url, public_url, api_key, is_active) VALUES (1, 'VOD 1', 'https://vod1.example.net/', NULL, 'k', 1), (2, 'Old', 'https://old.example.net', NULL, 'k', 0),
              (3, 'VOD 3', 'http://10.0.0.30:8090', 'https://films.example.net/vod/', 'k', 1)");
$servers = $svc->vodServers();
check('the VOD servers in use', count($servers) === 2 && $servers[0]['id'] === 1 && $servers[0]['url'] === 'https://vod1.example.net' && $servers[0]['edge_url'] === 'https://vod1.example.net'
    && $servers[1]['public_url'] === 'https://films.example.net/vod' && $servers[1]['edge_url'] === 'http://10.0.0.30:8090', $servers);
check('a title stored under the public address, fetched by the edges at the local one', EdgeService::vodPlace('https://films.example.net/vod/content/movie-9/master.m3u8', $servers) === [3, 'movie-9']
    && EdgeService::vodPlace('http://10.0.0.30:8090/content/movie-9/master.m3u8', $servers) === [3, 'movie-9']);
$place = fn(string $u) => EdgeService::vodPlace($u, $servers);
check('a title on our VOD server: its server and folder', $place('https://vod1.example.net/content/movie-4/master.m3u8') === [1, 'movie-4']
    && $place(' http://VOD1.example.net:8090/episode_12-a/master.m3u8 ') === [1, 'episode_12-a']);
foreach (['https://cdn.example.net/content/movie-4/master.m3u8' => 'another host', 'https://old.example.net/content/movie-4/master.m3u8' => 'a VOD server no longer in use',
          'https://vod1.example.net/content/movie.4/master.m3u8' => 'a folder with a dot', 'https://vod1.example.net/content/a/b/master.m3u8' => 'a deeper path',
          'https://vod1.example.net/content/movie-4/manifest.mpd' => 'not HLS', 'https://vod1.example.net/content/movie-4/master.m3u8?x=1' => 'a query string',
          'https://vod1.example.net/content/' . str_repeat('a', 49) . '/master.m3u8' => 'a folder too long for a token', '' => 'nothing'] as $u => $why) {
    check("left as it is: $why", $place($u) === null, $u);
}
$v = $svc->deliverVod('https://vod1.example.net/content/movie-4/master.m3u8', 9, 'BB');
check('a film goes to the nearest edge, with the other as fallback', str_starts_with($v['url'], 'https://edge1.example.net:8843/t/') && str_ends_with($v['url'], '/vod1_movie-4/master.m3u8')
    && count($v['fallback_urls']) === 1 && str_ends_with($v['fallback_urls'][0], '/vod1_movie-4/master.m3u8') && $v['expires_in'] === 21600, $v);
$vp = explode('.', explode('/', parse_url($v['url'], PHP_URL_PATH))[2]);
check('the token is for that title only', count($vp) === 8 && $vp[3] === '9' && $vp[4] === 'BB' && $vp[5] === 'vod1_movie-4'
    && $vp[7] === EdgeService::b64url(hash_hmac('sha256', implode('.', array_slice($vp, 0, 7)), hex2bin($keys[0]['key']), true)), $vp);
check('a film elsewhere keeps its own address', $svc->deliverVod('https://cdn.example.net/films/1/master.m3u8', 9, 'BB') === null);
$rep = $svc->report("$id1:$secret1", ['sessions' => 12, 'mbps' => 40.5, 'countries' => ['BB' => 10, 'TT' => 2], 'channels' => ['test1' => 12]]);
check('edges are told the VOD servers', $rep['vod'] === [['id' => 1, 'url' => 'https://vod1.example.net'], ['id' => 3, 'url' => 'http://10.0.0.30:8090']], $rep['vod'] ?? null);
$svc->saveConfig(['vod_origins' => '{"1":"http://192.168.110.20:8090/","2":"javascript:alert(1)","x":"http://a.b","3":"http://ok.example"}']);
check('local addresses for the edges: only real addresses are kept', $svc->config()['vod_origins'] === [1 => 'http://192.168.110.20:8090', 3 => 'http://ok.example'], $svc->config()['vod_origins']);
$svc->saveConfig(['vod_origins' => '{"1":"http://192.168.110.20:8090/"}']);
$rep = $svc->report("$id1:$secret1", ['sessions' => 12, 'mbps' => 40.5, 'countries' => ['BB' => 10, 'TT' => 2], 'channels' => ['test1' => 12]]);
check('edges are told the local address when one is set', $rep['vod'] === [['id' => 1, 'url' => 'http://192.168.110.20:8090'], ['id' => 3, 'url' => 'http://10.0.0.30:8090']], $rep['vod'] ?? null);
check('the viewer\'s address is still an edge', str_contains($svc->deliverVod('https://vod1.example.net/content/movie-4/master.m3u8', 9, 'BB')['url'], '/vod1_movie-4/'));
$svc->saveConfig(['vod_origins' => '{}']);
check('local addresses cleared', $svc->config()['vod_origins'] === [] && $svc->vodServers()[0]['edge_url'] === 'https://vod1.example.net');
check('keys through the middleware until switched', $svc->config()['keys_via_edges_only'] === false);
$svc->saveConfig(['keys_via_edges_only' => '1']);
check('keys only through the edges once switched', (new EdgeService())->config()['keys_via_edges_only'] === true);
$svc->saveConfig(['keys_via_edges_only' => '0', 'edge_delivery' => '0']);
check('edge delivery off: films keep their own address', (new EdgeService())->deliverVod('https://vod1.example.net/content/movie-4/master.m3u8', 9, 'BB') === null);
$svc->saveConfig(['edge_delivery' => '1']);

$svc->setFlag($id2, 'draining', true);
check('draining: no new viewers', str_starts_with($svc->deliver($ch, 'live/master.m3u8', 7, 'TT')['url'], 'https://edge1.'));
$svc->setFlag($id2, 'draining', false);
$svc->saveConfig(['edge_delivery' => '0']);
check('edge delivery switched off', (new EdgeService())->deliver($ch, 'live/master.m3u8', 7, 'TT') === null);
$svc->saveConfig(['edge_delivery' => '1', 'token_ttl' => '3600']);
check('token lifetime setting', $svc->deliver($ch, 'live/master.m3u8', 7, 'TT')['expires_in'] === 3600);

$svc->revokeUser(7); $svc->revokeUser(7); $svc->revokeUser(8);
$rv = $svc->report("$id1:$secret1", ['sessions' => 1])['revoked'];
check('cut-off viewers are passed to the edges once each', count($rv) === 2 && $rv[0]['uid'] === 7 && $rv[0]['before'] >= time() - 2);

$svc->rotateKey();
$k2 = $svc->keys();
check('a new key signs, the old one still checks', count($k2) === 2 && $k2[1]['kid'] === $keys[0]['kid'] && $k2[0]['key'] !== $keys[0]['key']
    && explode('.', $svc->mint(1, 'BB', 'x')['token'])[0] === $k2[0]['kid']);

// the certificate
$cd = $tmp . '/cert';
mkdir($cd);
$svc->saveConfig(['cert_dir' => $cd]);
check('no certificate yet', $svc->certificate() === null && !isset($svc->report("$id1:$secret1", ['cert_sha' => 'self-signed'])['cert']));
$pk = openssl_pkey_new(['private_key_type' => OPENSSL_KEYTYPE_EC, 'curve_name' => 'prime256v1']);
$x = openssl_csr_sign(openssl_csr_new(['commonName' => '*.edge.example.net'], $pk), null, $pk, 30);
openssl_x509_export($x, $pem); openssl_pkey_export($pk, $kpem);
file_put_contents($cd . '/fullchain.pem', $pem); file_put_contents($cd . '/privkey.pem', $kpem);
$rc = $svc->report("$id1:$secret1", ['cert_sha' => 'self-signed']);
check('the certificate is sent to an edge that lacks it', isset($rc['cert']) && $rc['cert']['fullchain'] === $pem && $rc['cert']['sha'] === hash('sha256', $pem));
check('and not sent again', !isset($svc->report("$id1:$secret1", ['cert_sha' => hash('sha256', $pem)])['cert']));
check('certificate details', $svc->certificateInfo()['installed'] && str_contains($svc->certificateInfo()['names'], 'edge.example.net'));

// geo rules in the database
$svc->saveConfig(['geo_mode' => 'allow', 'geo_countries' => 'bb, tt', 'geo_unknown' => 'block']);
check('service list from settings', $svc->mayWatchHere('channel', 5, 'BB') && !$svc->mayWatchHere('channel', 5, 'US') && !$svc->mayWatchHere('channel', 5, 'XX'));
$svc->saveRule('channel', 5, 'allow', 'us, CA');
$svc->saveRule('channel', 5, 'allow', 'us');
check('a title rule is kept once and applied', count($svc->rules()) === 1 && $svc->mayWatchHere('channel', 5, 'US') && !$svc->mayWatchHere('channel', 5, 'BB') && $svc->mayWatchHere('movie', 5, 'BB'));
try { $svc->saveRule('channel', 5, 'allow', '  '); check('an empty rule is refused', false); } catch (InvalidArgumentException $e) { check('an empty rule is refused', true); }
$svc->saveConfig(['geo_mode' => 'off']);
check('service list off, title rule still applies', !$svc->mayWatchHere('channel', 5, 'BB') && $svc->mayWatchHere('channel', 6, 'US'));
$svc->deleteRule((int) $svc->rules()[0]['id']);
check('rule removed', $svc->mayWatchHere('channel', 5, 'BB'));
$svc->saveConfig(['local_country' => 'BB', 'ip_source' => 'auto']);
check('someone on our own network counts as the home country', $svc->viewerCountry(['REMOTE_ADDR' => '192.168.1.20']) === 'BB');
$svc->saveConfig(['ip_source' => 'cloudflare']);
check('cloudflare names the country', $svc->viewerCountry(['REMOTE_ADDR' => '10.0.0.2', 'HTTP_CF_CONNECTING_IP' => '190.1.1.1', 'HTTP_CF_IPCOUNTRY' => 'jm']) === 'JM'
    && $svc->viewerCountry(['REMOTE_ADDR' => '200.5.5.5', 'HTTP_CF_IPCOUNTRY' => 'JM']) === 'XX');

// the dashboard
$o = $svc->overview();
check('overview', $o['up'] === 2 && $o['sessions'] === 3 && $o['countries'][0]['code'] === 'TT' && $o['countries'][0]['name'] === 'Trinidad and Tobago'
    && !str_contains(json_encode($o), 'secret_hash') && isset($o['edges'][0]['stats']['channels']), ['up' => $o['up'], 'sessions' => $o['sessions'], 'countries' => $o['countries']]);
$svc->delete($id1);
check('removing an edge frees the ones it fed', $svc->find($id1) === null && $svc->find($id2)['parent_id'] === null);

$db->execute("DELETE FROM edges"); $db->execute("DELETE FROM geo_rules"); $db->execute("DELETE FROM vod_servers"); $db->execute("DELETE FROM settings WHERE `group` = 'edge'");
exec('rm -rf ' . escapeshellarg($tmp));
echo "\n$pass passed, $fail failed\n";
exit($fail ? 1 : 0);
