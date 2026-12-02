#!/usr/bin/env python3
"""End to end: packager -> edges -> middleware API, the way an app uses it.

Starts a real caripack (recording a generated stream), two cariedge processes and this
middleware under PHP's built-in server against a TEST database, then asks the API for
play addresses and plays them.

  DB_HOST=127.0.0.1 DB_DATABASE=cari_test DB_USERNAME=cari DB_PASSWORD=... \
  CARICODER=/path/to/Caricoder2 python3 tests/e2e_edge.py [--keep]

--keep leaves everything running at the end (for looking at the admin pages).
"""
import hashlib, json, os, shutil, signal, ssl, subprocess, sys, tempfile, time, urllib.error, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CC = os.environ.get('CARICODER', os.path.join(ROOT, '..', 'caricoder2'))
PACK, EDGE = os.path.join(CC, 'caripack', 'caripack'), os.path.join(CC, 'cariedge', 'cariedge')
WORK = tempfile.mkdtemp(prefix='cari-e2e-')
MW, P_PORT, UDP, E1, E2 = 18700, 18760, 15030, 18770, 18780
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

def main():
    keep = '--keep' in sys.argv
    assert 'test' in os.environ.get('DB_DATABASE', ''), 'DB_DATABASE must be a test database'
    assert os.path.exists(PACK) and os.path.exists(EDGE), 'build caripack and cariedge first (CARICODER points at the Caricoder2 checkout)'
    # ---- a clean slate in the test database
    out = json.loads(php(r'''
        $db = CariIPTV\Core\Database::getInstance();
        foreach (['edges', 'geo_rules'] as $t) { $db->execute("DELETE FROM $t"); }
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
        $svc = new CariIPTV\Services\EdgeService();
        $svc->saveConfig(['local_country' => 'BB']);
        [$e1, $s1] = $svc->create(['name' => 'Barbados 1', 'host' => '127.0.0.1', 'port' => %d, 'country' => 'BB', 'enabled' => 1]);
        [$e2, $s2] = $svc->create(['name' => 'Trinidad 1', 'host' => '127.0.0.1', 'port' => %d, 'country' => 'TT', 'parent_id' => $e1, 'enabled' => 1]);
        $jwt = (new CariIPTV\Services\JwtService())->createAccessToken(['id' => $uid, 'email' => 'e2e@example.com']);
        echo json_encode(compact('ch', 'other', 'paid', 'uid', 'e1', 's1', 'e2', 's2', 'jwt'));
    ''' % (E1, E2)))
    jwt = out['jwt']

    # ---- the chain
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
