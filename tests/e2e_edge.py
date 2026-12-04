#!/usr/bin/env python3
"""End to end: packager and VOD server -> edges -> middleware API, the way an app uses it.

Starts a real caripack (recording a generated stream), two cariedge processes and this
middleware under PHP's built-in server against a TEST database, then asks the API for
play addresses and plays them. A stand-in VOD server holds an encrypted film laid out as
the real one lays titles out; it is played, and decrypted, through the edges.

  DB_HOST=127.0.0.1 DB_DATABASE=cari_test DB_USERNAME=cari DB_PASSWORD=... \
  CARICODER=/path/to/Caricoder2 python3 tests/e2e_edge.py [--keep]

--keep leaves everything running at the end (for looking at the admin pages).
"""
import hashlib, http.server, json, os, shutil, signal, ssl, subprocess, sys, tempfile, threading, time, urllib.error, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CC = os.environ.get('CARICODER', os.path.join(ROOT, '..', 'caricoder2'))
PACK, EDGE = os.path.join(CC, 'caripack', 'caripack'), os.path.join(CC, 'cariedge', 'cariedge')
WORK = tempfile.mkdtemp(prefix='cari-e2e-')
MW, P_PORT, UDP, E1, E2, VOD = 18700, 18760, 15030, 18770, 18780, 18790
ENV = dict(os.environ, JWT_SECRET='e2e-secret-e2e-secret-e2e-secret-12', APP_ENV='development')
NOVERIFY = ssl.create_default_context(); NOVERIFY.check_hostname = False; NOVERIFY.verify_mode = ssl.CERT_NONE
procs = []; passed = 0

def check(cond, msg):
    global passed
    if not cond: raise AssertionError(msg if isinstance(msg, str) else repr(msg))
    passed += 1
def sh(cmd, **kw): return subprocess.run(cmd, capture_output=True, text=True, **kw)
def php(code):
    boot = "date_default_timezone_set('UTC'); spl_autoload_register(function($c){$f='%s/src/'.str_replace('\\\\','/',substr($c,9)).'.php'; if(is_file($f)) require $f;});" % ROOT
    r = sh(['php', '-r', boot + code], env=ENV)
    assert r.returncode == 0, r.stderr + r.stdout
    return r.stdout
def start(cmd, log, env=None):
    p = subprocess.Popen(cmd, stdout=open(os.path.join(WORK, log), 'a'), stderr=subprocess.STDOUT, env=env or ENV)
    procs.append(p); return p
def api(path, token=None, method='GET', body=None, headers=None):
    h = dict(headers or {})
    if token: h['Authorization'] = 'Bearer ' + token
    req = urllib.request.Request(f'http://127.0.0.1:{MW}{path}', method=method, data=body, headers=h)
    try:
        with urllib.request.urlopen(req, timeout=15) as r: return r.status, json.loads(r.read() or b'{}')
    except urllib.error.HTTPError as e:
        raw = e.read()
        try: return e.code, json.loads(raw)
        except Exception: return e.code, {'raw': raw.decode(errors='replace')[:300]}
def fetch(url):
    try:
        with urllib.request.urlopen(url, timeout=15, context=NOVERIFY) as r: return r.status, r.read()
    except urllib.error.HTTPError as e: return e.code, e.read()
def edge_status(port): return json.loads(urllib.request.urlopen(f'http://127.0.0.1:{port + 1}/status', timeout=5).read())

VOD_KEY = bytes(range(40, 56))
vod_hits = {}

def make_title(folder, key_id):
    """A short encrypted HLS title in WORK/vod/<folder>, as the VOD server packages one."""
    d = os.path.join(WORK, 'vod', folder)
    os.makedirs(d, exist_ok=True)
    open(os.path.join(WORK, 'vod.key'), 'wb').write(VOD_KEY)
    open(os.path.join(WORK, 'keyinfo.txt'), 'w').write(f'/api/drm/key/{key_id}\n{WORK}/vod.key\n000102030405060708090a0b0c0d0e0f\n')
    r = sh(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=25', '-f', 'lavfi', '-i', 'sine=frequency=330:sample_rate=48000', '-t', '9',
            '-c:v', 'libx264', '-preset', 'ultrafast', '-g', '50', '-keyint_min', '50', '-sc_threshold', '0', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '64k',
            '-f', 'hls', '-hls_time', '2', '-hls_playlist_type', 'vod', '-hls_flags', 'independent_segments', '-hls_key_info_file', os.path.join(WORK, 'keyinfo.txt'),
            '-hls_segment_filename', os.path.join(d, 'stream_360p_%04d.ts'), os.path.join(d, 'stream_360p.m3u8')])
    assert r.returncode == 0, r.stderr
    open(os.path.join(d, 'master.m3u8'), 'w').write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=640x360\nstream_360p.m3u8\n')

def start_vod():
    class H(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a): pass
        def do_GET(self):
            vod_hits[self.path] = vod_hits.get(self.path, 0) + 1
            d = None
            if self.path.startswith('/api/drm/key/'): d = VOD_KEY
            elif self.path.startswith('/content/') and '..' not in self.path:
                f = os.path.join(WORK, 'vod', self.path[9:])
                if os.path.isfile(f): d = open(f, 'rb').read()
            if d is None: self.send_response(404); self.send_header('Content-Length', '0'); self.end_headers(); return
            self.send_response(200); self.send_header('Content-Length', str(len(d))); self.end_headers(); self.wfile.write(d)
    srv = http.server.ThreadingHTTPServer(('127.0.0.1', VOD), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()

def main():
    keep = '--keep' in sys.argv
    assert 'test' in os.environ.get('DB_DATABASE', ''), 'DB_DATABASE must be a test database'
    assert os.path.exists(PACK) and os.path.exists(EDGE), 'build caripack and cariedge first (CARICODER points at the Caricoder2 checkout)'
    # ---- a clean slate in the test database
    out = json.loads(php(r'''
        $db = CariIPTV\Core\Database::getInstance();
        foreach (['edges', 'geo_rules', 'vod_servers'] as $t) { $db->execute("DELETE FROM $t"); }
        $db->execute("DELETE e FROM series_episodes e JOIN series s ON s.id = e.series_id WHERE s.slug = 'e2e-show'");
        $db->execute("DELETE sn FROM series_seasons sn JOIN series s ON s.id = sn.series_id WHERE s.slug = 'e2e-show'");
        $db->execute("DELETE FROM series WHERE slug = 'e2e-show'");
        $db->execute("DELETE FROM movies WHERE slug LIKE 'e2e-%%'");
        $db->execute("DELETE FROM settings WHERE `group` = 'edge'");
        $db->execute("DELETE FROM channels WHERE slug IN ('e2e-test', 'e2e-other', 'e2e-paid')");
        $db->execute("DELETE FROM subscribers WHERE email = 'e2e@example.com'");
        $now = gmdate('Y-m-d H:i:s');
        $mk = function ($slug, $url, $free) use ($db, $now) {
            $db->execute("INSERT INTO channels (name, slug, stream_url, is_active, is_published, available_without_purchase, catchup_days, catchup_period_type, created_at, updated_at)
                          VALUES (?, ?, ?, 1, 1, ?, 1, 'days', ?, ?)", [$slug, $slug, $url, $free, $now, $now]);
            return $db->lastInsertId();
        };
        $ch = $mk('e2e-test', 'https://pack.example.net/test/live/master.m3u8', 1);
        $other = $mk('e2e-other', 'https://elsewhere.example.net/stream/index.m3u8', 1);
        $paid = $mk('e2e-paid', 'https://pack.example.net/test/live/master.m3u8', 0);
        $db->execute("INSERT INTO subscribers (email, status, email_verified, created_at, updated_at) VALUES ('e2e@example.com', 'active', 1, ?, ?)", [$now, $now]);
        $uid = $db->lastInsertId();
        // films and a series on a VOD server: titles are stored under its public name, the middleware
        // and the edge beside it reach it at its local address
        $db->execute("INSERT INTO vod_servers (name, url, public_url, api_key, is_active, is_default) VALUES ('VOD e2e', 'http://127.0.0.1:%d', 'https://vod.example.net', 'k', 1, 1)");
        $vs = (int) $db->lastInsertId();
        $film = function ($slug, $url, $free) use ($db) {
            $db->execute("INSERT INTO movies (title, slug, status, stream_url, is_free) VALUES (?, ?, 'published', ?, ?)", [$slug, $slug, $url, $free]);
            return (int) $db->lastInsertId();
        };
        $m = $film('e2e-film', 'https://vod.example.net/content/movie-e2e/master.m3u8', 1);
        $mpaid = $film('e2e-paid-film', 'https://vod.example.net/content/movie-e2e/master.m3u8', 0);
        $mother = $film('e2e-other-film', 'https://cdn.example.net/films/9/master.m3u8', 1);
        $mnone = $film('e2e-empty-film', null, 1);
        $db->execute("INSERT INTO series (title, slug, status, is_free) VALUES ('e2e show', 'e2e-show', 'published', 1)");
        $show = (int) $db->lastInsertId();
        $db->execute("INSERT INTO series_seasons (series_id, season_number, name) VALUES (?, 1, 'Season 1')", [$show]);
        $season = (int) $db->lastInsertId();
        $db->execute("INSERT INTO series_episodes (series_id, season_id, episode_number, name, stream_url) VALUES (?, ?, 1, 'Pilot', 'http://vod.example.net:8090/episode-e2e/master.m3u8')", [$show, $season]);
        $ep = (int) $db->lastInsertId();
        $svc = new CariIPTV\Services\EdgeService();
        $svc->saveConfig(['local_country' => 'BB']);
        [$e1, $s1] = $svc->create(['name' => 'Barbados 1', 'host' => '127.0.0.1', 'port' => %d, 'country' => 'BB', 'enabled' => 1]);
        [$e2, $s2] = $svc->create(['name' => 'Trinidad 1', 'host' => '127.0.0.1', 'port' => %d, 'country' => 'TT', 'parent_id' => $e1, 'enabled' => 1]);
        $jwt = (new CariIPTV\Services\JwtService())->createAccessToken(['id' => $uid, 'email' => 'e2e@example.com']);
        echo json_encode(compact('ch', 'other', 'paid', 'uid', 'e1', 's1', 'e2', 's2', 'jwt', 'vs', 'm', 'mpaid', 'mother', 'mnone', 'show', 'ep'));
    ''' % (VOD, E1, E2)))
    jwt = out['jwt']

    # ---- the chain
    make_title('movie-e2e', 'movie-e2e')
    shutil.copytree(os.path.join(WORK, 'vod', 'movie-e2e'), os.path.join(WORK, 'vod', 'episode-e2e'))
    start_vod()
    start(['php', '-S', f'127.0.0.1:{MW}', '-t', os.path.join(ROOT, 'public')], 'php.log')
    open(os.path.join(WORK, 'pack.conf'), 'w').write(f'dir {WORK}/rec\nport {P_PORT}\nbind 127.0.0.1\nchannel test udp://127.0.0.1:{UDP} hours=1\nannounce http://127.0.0.1:{E1 + 1}\n')
    start([PACK, 'serve', '--config', os.path.join(WORK, 'pack.conf')], 'pack.log')
    for n, port, eid, sec, extra in ((1, E1, out['e1'], out['s1'], f'origin http://127.0.0.1:{P_PORT}\n'), (2, E2, out['e2'], out['s2'], '')):
        conf = os.path.join(WORK, f'edge{n}.conf')
        open(conf, 'w').write(f'name edge{n}\nport {port}\nbind 127.0.0.1\ncache_dir {WORK}/cache{n}\ncache_gb 1\nkeep_hours 2\nmiddleware http://127.0.0.1:{MW}\n'
                              f'edge_id {eid}\nedge_secret {sec}\nverify no\ncert {WORK}/e{n}-cert.pem\nkey {WORK}/e{n}-key.pem\n{extra}')
        start([EDGE, 'serve', '--config', conf], f'edge{n}.log')
    src = os.path.join(WORK, 'src.ts')
    r = sh(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=25', '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000', '-t', '600',
            '-filter_complex', '[0:v]split=2[a][b];[b]scale=320:180[b2]', '-map', '[a]', '-map', '[b2]', '-map', '1:a', '-c:v', 'libx264', '-preset', 'ultrafast',
            '-sc_threshold', '0', '-bf', '0', '-g', '50', '-keyint_min', '50', '-b:v:0', '900k', '-b:v:1', '300k', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '64k', '-ac', '2',
            '-program', 'program_num=1:st=0:st=2', '-program', 'program_num=2:st=1:st=2', '-f', 'mpegts', src])
    assert r.returncode == 0, r.stderr
    t0 = int(time.time())
    start(['ffmpeg', '-v', 'error', '-re', '-i', src, '-map', '0', '-c', 'copy', '-f', 'mpegts', f'udp://127.0.0.1:{UDP}?pkt_size=1316'], 'send.log')
    for _ in range(100):
        try:
            if edge_status(E1)['keys'] and edge_status(E2)['keys']: break
        except Exception: pass
        time.sleep(0.2)
    check(edge_status(E1)['keys'] >= 1 and edge_status(E2)['upstream'] == f'https://127.0.0.1:{E1}', 'the edges registered with the middleware and the second learnt its parent')
    time.sleep(22)

    # ---- what an app does
    check(api(f"/api/v1/channels/{out['ch']}/play")[0] == 401, 'play needs a signed-in viewer')
    st, d = api(f"/api/v1/channels/{out['ch']}/play", jwt)
    check(st == 200 and d['data']['via'] == 'edge' and d['data']['country'] == 'BB', d)
    url = d['data']['url']
    check(url.startswith(f'https://127.0.0.1:{E1}/t/') and url.endswith('/test/live/master.m3u8') and len(d['data']['fallback_urls']) == 1
          and d['data']['fallback_urls'][0].startswith(f'https://127.0.0.1:{E2}/t/') and d['data']['expires_in'] == 21600, d)
    st, body = fetch(url)
    check(st == 200 and b'#EXT-X-STREAM-INF' in body, 'the address the API gave does not play')
    r = sh(['ffmpeg', '-v', 'error', '-t', '6', '-i', url, '-map', '0:v:0', '-map', '0:a:0', '-f', 'null', '-'], timeout=90)
    check(r.returncode == 0 and not r.stderr.strip(), f'live through the chosen edge: {r.stderr[:300]}')
    r = sh(['ffmpeg', '-v', 'error', '-t', '4', '-i', d['data']['fallback_urls'][0], '-map', '0:v:0', '-f', 'null', '-'], timeout=90)
    check(r.returncode == 0 and not r.stderr.strip(), f'live through the fallback edge: {r.stderr[:300]}')
    st, d2 = api(f"/api/v1/channels/{out['other']}/play", jwt)
    check(st == 200 and d2['data']['via'] == 'direct' and d2['data']['url'] == 'https://elsewhere.example.net/stream/index.m3u8', d2)
    st, d3 = api(f"/api/v1/channels/{out['paid']}/play", jwt)
    check(st == 403 and d3['error']['code'] == 'NOT_ENTITLED', d3)

    # timeshift: start-over, then catch-up of a finished stretch
    st, ts = api(f"/api/v1/channels/{out['ch']}/timeshift?start={t0 + 6}", jwt)
    check(st == 200 and ts['data']['mode'] == 'startover' and f'/test/from-{t0 + 6}/master.m3u8' in ts['data']['url'] and '/t/' in ts['data']['live_url'], ts)
    check(b'EVENT' in fetch(ts['data']['url'].replace('master.m3u8', 'v0.m3u8'))[1], 'start-over playlist through the edge')
    st, cu = api(f"/api/v1/channels/{out['ch']}/timeshift?start={t0 + 6}&end={t0 + 18}", jwt)
    check(st == 200 and cu['data']['mode'] == 'catchup', cu)
    r = sh(['ffmpeg', '-v', 'error', '-i', cu['data']['fallback_urls'][0], '-map', '0:v:0', '-map', '0:a:0', '-f', 'null', '-'], timeout=90)
    check(r.returncode == 0 and not r.stderr.strip(), f'catch-up through the second edge: {r.stderr[:300]}')

    # the packager's announcements reach the edge
    time.sleep(6)
    check(edge_status(E1)['prefetched'] >= 3, f"chunks fetched ahead of viewers: {edge_status(E1)['prefetched']}")

    # the dashboard sees the viewers
    time.sleep(6)
    ov = json.loads(php("echo json_encode((new CariIPTV\\Services\\EdgeService())->overview());"))
    check(ov['up'] == 2 and ov['sessions'] >= 1 and ov['channels'].get('test', 0) >= 1 and ov['countries'][0]['code'] == 'BB', {k: ov[k] for k in ('up', 'sessions', 'channels', 'countries')})

    # ---- films and episodes
    vs = out['vs']
    check(api(f"/api/v1/movies/{out['m']}/play")[0] == 401, 'a film needs a signed-in viewer')
    st, d = api(f"/api/v1/movies/{out['m']}/play", jwt)
    check(st == 200 and d['data']['via'] == 'edge' and d['data']['content_type'] == 'movie' and d['data']['country'] == 'BB', d)
    film = d['data']['url']
    check(film.startswith(f'https://127.0.0.1:{E1}/t/') and film.endswith(f'/vod{vs}_movie-e2e/master.m3u8') and len(d['data']['fallback_urls']) == 1
          and d['data']['fallback_urls'][0].startswith(f'https://127.0.0.1:{E2}/t/') and d['data']['expires_in'] == 21600, d)
    variant = fetch(film.replace('master.m3u8', 'stream_360p.m3u8'))[1].decode()
    check('URI="k/movie-e2e.key"' in variant and '/api/drm/key' not in variant, f'the key address through the edge: {variant[:300]}')
    r = sh(['ffmpeg', '-v', 'error', '-i', film, '-map', '0:v:0', '-map', '0:a:0', '-f', 'null', '-'], timeout=90)
    check(r.returncode == 0 and not r.stderr.strip(), f'an encrypted film through the chosen edge: {r.stderr[:300]}')
    seg_hits = {k: v for k, v in vod_hits.items() if k.startswith('/content/movie-e2e/') and k.endswith('.ts')}
    check(len(seg_hits) >= 4 and set(seg_hits.values()) == {1}, f'each segment fetched from the VOD server once: {seg_hits}')
    r = sh(['ffmpeg', '-v', 'error', '-i', d['data']['fallback_urls'][0], '-map', '0:v:0', '-map', '0:a:0', '-f', 'null', '-'], timeout=90)
    check(r.returncode == 0 and not r.stderr.strip(), f'the film through the second edge: {r.stderr[:300]}')
    check({k: v for k, v in vod_hits.items() if k.startswith('/content/movie-e2e/') and k.endswith('.ts')} == seg_hits, 'the second edge took the segments from the first, not from the VOD server')
    check(edge_status(E1)['vod'] == [f'http://127.0.0.1:{VOD}'] and edge_status(E2)['vod'] == [f'https://127.0.0.1:{E1}'], f"where the edges fetch films from: {edge_status(E1)['vod']} {edge_status(E2)['vod']}")
    st, d = api(f"/api/v1/movies/{out['mpaid']}/play", jwt)
    check(st == 403 and d['error']['code'] == 'NOT_ENTITLED', d)
    st, d = api(f"/api/v1/movies/{out['mother']}/play", jwt)
    check(st == 200 and d['data']['via'] == 'direct' and d['data']['url'] == 'https://cdn.example.net/films/9/master.m3u8' and d['data']['fallback_urls'] == [], d)
    st, d = api(f"/api/v1/movies/{out['mnone']}/play", jwt)
    check(st == 404 and d['error']['code'] == 'NO_STREAM', d)
    check(api('/api/v1/movies/99999999/play', jwt)[0] == 404 and api('/api/v1/episodes/99999999/play', jwt)[0] == 404, 'titles that do not exist')
    st, d = api(f"/api/v1/episodes/{out['ep']}/play", jwt)
    check(st == 200 and d['data']['via'] == 'edge' and d['data']['content_type'] == 'episode' and d['data']['url'].endswith(f'/vod{vs}_episode-e2e/master.m3u8'), d)
    r = sh(['ffmpeg', '-v', 'error', '-i', d['data']['url'], '-map', '0:v:0', '-f', 'null', '-'], timeout=90)
    check(r.returncode == 0 and not r.stderr.strip(), f'an episode through the edge: {r.stderr[:300]}')
    check(fetch(film.replace(f'vod{vs}_movie-e2e', f'vod{vs}_episode-e2e'))[0] == 403, 'the address of one title does not open another')
    # the dashboard names films and episodes as people know them
    time.sleep(6)
    ov = json.loads(php("echo json_encode((new CariIPTV\\Services\\EdgeService())->overview());"))
    check(ov['titles'].get(f'vod{vs}_movie-e2e') in ('e2e-film', 'e2e-paid-film') and ov['titles'].get(f'vod{vs}_episode-e2e') == 'e2e show S1 E1' and 'test' not in ov['titles'], ov['titles'])
    # country rules on titles: a film by its own rule, an episode by its series' rule
    php(f"(new CariIPTV\\Services\\EdgeService())->saveRule('movie', {out['m']}, 'block', 'BB');")
    st, d = api(f"/api/v1/movies/{out['m']}/play", jwt)
    check(st == 403 and d['error']['code'] == 'GEO_BLOCKED', d)
    check(api(f"/api/v1/episodes/{out['ep']}/play", jwt)[0] == 200, 'a rule on a film does not touch a series')
    php(f"(new CariIPTV\\Services\\EdgeService())->saveRule('series', {out['show']}, 'allow', 'US');")
    st, d = api(f"/api/v1/episodes/{out['ep']}/play", jwt)
    check(st == 403 and d['error']['code'] == 'GEO_BLOCKED', d)
    php("CariIPTV\\Core\\Database::getInstance()->execute('DELETE FROM geo_rules');")
    check(api(f"/api/v1/movies/{out['m']}/play", jwt)[0] == 200, 'rules removed')
    # the middleware's own key address can be closed once every app plays through the edges
    php("(new CariIPTV\\Services\\EdgeService())->saveConfig(['keys_via_edges_only' => '1']);")
    st, d = api('/api/v1/drm/key/movie-e2e')
    check(st == 403 and d['error']['code'] == 'KEYS_VIA_EDGES', d)
    # a local address set in Delivery replaces the one the middleware uses (here: one where nothing answers)
    php(f"(new CariIPTV\\Services\\EdgeService())->saveConfig(['vod_origins' => json_encode([{vs} => 'http://127.0.0.1:9'])]);")
    time.sleep(7)
    check(edge_status(E1)['vod'] == ['http://127.0.0.1:9'], f"the address set in Delivery reached the edge: {edge_status(E1)['vod']}")
    php("(new CariIPTV\\Services\\EdgeService())->saveConfig(['vod_origins' => '{}']);")
    time.sleep(7)
    check(edge_status(E1)['vod'] == [f'http://127.0.0.1:{VOD}'], 'cleared: back to the address the middleware uses')
    check(fetch(film.replace('master.m3u8', 'k/movie-e2e.key'))[1] == VOD_KEY, 'the edge still gives the key to a viewer with a token')
    php("(new CariIPTV\\Services\\EdgeService())->saveConfig(['keys_via_edges_only' => '0']);")

    # a viewer is cut off
    check(fetch(url)[0] == 200, 'before cutting off')
    php(f"(new CariIPTV\\Services\\EdgeService())->revokeUser({out['uid']});")
    time.sleep(7)
    check(fetch(url)[0] == 403, 'a cut-off viewer still plays')
    st, d = api(f"/api/v1/channels/{out['ch']}/play", jwt)
    check(st == 200 and fetch(d['data']['url'])[0] == 200, 'pressing play again works after being cut off')

    # an edge goes away: viewers are sent to the other one
    procs[2].send_signal(signal.SIGTERM); procs[2].wait(timeout=15)
    time.sleep(22)
    st, d = api(f"/api/v1/channels/{out['ch']}/play", jwt)
    check(st == 200 and d['data']['url'].startswith(f'https://127.0.0.1:{E2}/t/') and d['data']['fallback_urls'] == [], d)
    procs[2] = subprocess.Popen([EDGE, 'serve', '--config', os.path.join(WORK, 'edge1.conf')], stdout=open(os.path.join(WORK, 'edge1.log'), 'a'), stderr=subprocess.STDOUT, env=ENV)
    time.sleep(4)
    st, d = api(f"/api/v1/channels/{out['ch']}/play", jwt)
    check(st == 200 and d['data']['url'].startswith(f'https://127.0.0.1:{E1}/t/'), 'the edge came back and takes viewers again')
    # no edges at all: the channel's own address, as before edges
    php("$db = CariIPTV\\Core\\Database::getInstance(); $db->execute('UPDATE edges SET enabled = 0');")
    st, d = api(f"/api/v1/channels/{out['ch']}/play", jwt)
    check(st == 200 and d['data']['via'] == 'direct' and d['data']['url'] == 'https://pack.example.net/test/live/master.m3u8', d)
    php("$db = CariIPTV\\Core\\Database::getInstance(); $db->execute('UPDATE edges SET enabled = 1');")

    # geo-blocking
    php("(new CariIPTV\\Services\\EdgeService())->saveConfig(['geo_mode' => 'allow', 'geo_countries' => 'US,GB']);")
    st, d = api(f"/api/v1/channels/{out['ch']}/play", jwt)
    check(st == 403 and d['error']['code'] == 'GEO_BLOCKED', d)
    check(api(f"/api/v1/channels/{out['ch']}/timeshift?start={t0 + 6}", jwt)[1].get('error', {}).get('code') == 'GEO_BLOCKED', 'timeshift is blocked too')
    php(f"(new CariIPTV\\Services\\EdgeService())->saveRule('channel', {out['ch']}, 'allow', 'BB');")
    check(api(f"/api/v1/channels/{out['ch']}/play", jwt)[0] == 200, "a title's own rule lets it play where the service list would not")
    php("(new CariIPTV\\Services\\EdgeService())->saveConfig(['geo_mode' => 'off']); CariIPTV\\Core\\Database::getInstance()->execute('DELETE FROM geo_rules');")

    # the certificate reaches the edges
    cd = os.path.join(WORK, 'cert'); os.makedirs(cd)
    sh(['openssl', 'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-nodes', '-keyout', f'{cd}/privkey.pem', '-out', f'{cd}/fullchain.pem', '-days', '2', '-subj', '/CN=*.edge.example.net'])
    php(f"(new CariIPTV\\Services\\EdgeService())->saveConfig(['cert_dir' => '{cd}']);")
    time.sleep(8)
    want = hashlib.sha256(open(f'{cd}/fullchain.pem', 'rb').read()).hexdigest()
    check(edge_status(E1)['cert_sha'] == want and edge_status(E2)['cert_sha'] == want, 'the certificate did not reach both edges')
    check(ssl.get_server_certificate(('127.0.0.1', E2)).strip() == open(f'{cd}/fullchain.pem').read().strip(), 'an edge is not presenting it')

    # shared answers and limits
    st, m = api('/api/v1/manifest', jwt)
    check(st == 200 and 'data' in m, m)
    php("(new CariIPTV\\Services\\EdgeService())->saveConfig(['rate_play' => '4']);")
    shutil.rmtree(os.path.join(ROOT, 'storage', 'cache', 'shared', 'rl'), ignore_errors=True)   # the plays above were counted too
    if int(time.time()) % 60 > 50: time.sleep(61 - int(time.time()) % 60)                      # not across a minute boundary
    codes = [api(f"/api/v1/channels/{out['ch']}/play", jwt)[0] for _ in range(7)]
    check(codes.count(200) <= 4 and 429 in codes and codes[0] == 200, f'play limit of 4 a minute gave {codes}')
    php("(new CariIPTV\\Services\\EdgeService())->saveConfig(['rate_play' => '90']);")
    st, bad = api('/api/v1/edge/report', method='POST', body=b'{}', headers={'Authorization': 'Bearer 1:wrong', 'Content-Type': 'application/json'})
    check(st == 401, 'a report with the wrong secret was accepted')

    print(f'\nall passed ({passed} checks)')
    if keep:
        print(f'left running: middleware http://127.0.0.1:{MW}  edges https://127.0.0.1:{E1} and :{E2}  work in {WORK}')
        signal.pause()

if __name__ == '__main__':
    rc = 0
    try:
        main()
    except Exception as ex:
        print(f'FAIL: {ex}\nlogs in {WORK}'); rc = 1
    finally:
        for p in procs:
            try: p.send_signal(signal.SIGTERM)
            except Exception: pass
        if rc == 0: shutil.rmtree(WORK, ignore_errors=True)
    sys.exit(rc)
