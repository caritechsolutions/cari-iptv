#!/usr/bin/env python3
"""Measures how many requests a second the middleware answers.

Run it against a STAGING copy, from another machine on the same network, never
against the live service at a busy time: it is meant to push the server to its limit.

  python3 scripts/loadtest.py https://staging.example.net --email you@example.net --password ... --channel 12

  --token JWT        use an access token instead of signing in
  --channel ID       a channel to ask play addresses for (leave out to skip that test)
  --seconds N        how long each test runs (default 20)
  --workers N        how many requests are in flight at once (default 50)
  --only NAME        run one test: manifest, epg, channels or play

For each test it prints requests a second, how long answers took (median, 95th and
99th percentile) and how many failed. Raise --workers until requests a second stops
rising: that figure is the server's capacity for that kind of request.
The play test needs the play limit raised for the test account, or it will mostly
measure "429 too many requests" (Geo-blocking & Delivery page).
"""
import argparse, json, ssl, sys, threading, time, urllib.error, urllib.request

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('base'); ap.add_argument('--email'); ap.add_argument('--password'); ap.add_argument('--token')
    ap.add_argument('--channel', type=int); ap.add_argument('--seconds', type=int, default=20); ap.add_argument('--workers', type=int, default=50)
    ap.add_argument('--only'); ap.add_argument('--insecure', action='store_true', help='do not check the certificate')
    a = ap.parse_args()
    base = a.base.rstrip('/')
    ctx = ssl.create_default_context()
    if a.insecure: ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE

    def call(path, token=None, body=None):
        h = {'Accept': 'application/json'}
        if token: h['Authorization'] = 'Bearer ' + token
        if body is not None: h['Content-Type'] = 'application/json'
        req = urllib.request.Request(base + path, data=body, headers=h)
        t = time.perf_counter()
        try:
            with urllib.request.urlopen(req, timeout=30, context=ctx) as r:
                raw = r.read(); code = r.status
        except urllib.error.HTTPError as e:
            raw = e.read(); code = e.code
        except Exception:
            raw = b''; code = 0
        return code, raw, time.perf_counter() - t

    token = a.token
    if not token:
        if not (a.email and a.password): sys.exit('give --token, or --email and --password')
        code, raw, _ = call('/api/v1/auth/login', body=json.dumps({'identity': a.email, 'password': a.password}).encode())
        try:
            d = json.loads(raw)
            token = (d.get('data') or d).get('access_token') or (d.get('data') or {}).get('tokens', {}).get('access_token')
        except Exception:
            token = None
        if not token: sys.exit(f'sign-in failed ({code}): {raw[:200]!r}')

    tests = [('manifest', '/api/v1/manifest'), ('epg', '/api/v1/epg'), ('channels', '/api/v1/channels')]
    if a.channel: tests.append(('play', f'/api/v1/channels/{a.channel}/play'))
    if a.only: tests = [t for t in tests if t[0] == a.only]
    print(f'{base}: {a.workers} at once, {a.seconds} s per test\n')
    print(f'{"test":10} {"req/s":>9} {"median":>9} {"95%":>9} {"99%":>9} {"failed":>8}  answers')
    for name, path in tests:
        times = []; codes = {}; lock = threading.Lock(); stop = time.time() + a.seconds
        def work():
            while time.time() < stop:
                code, _, dt = call(path, token)
                with lock:
                    times.append(dt); codes[code] = codes.get(code, 0) + 1
        ths = [threading.Thread(target=work, daemon=True) for _ in range(a.workers)]
        t0 = time.time()
        [t.start() for t in ths]; [t.join() for t in ths]
        took = time.time() - t0
        times.sort(); n = len(times)
        pct = lambda p: times[min(n - 1, int(n * p))] * 1000 if n else 0
        bad = sum(v for k, v in codes.items() if k != 200)
        print(f'{name:10} {n / took:9.1f} {pct(0.5):7.0f}ms {pct(0.95):7.0f}ms {pct(0.99):7.0f}ms {bad:8d}  {dict(sorted(codes.items()))}')
    print('\n0 = no answer at all (refused or timed out). 429 = the rate limit, which is the server protecting itself.')

if __name__ == '__main__':
    main()
