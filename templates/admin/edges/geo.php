<?php
$pageTitle = 'Geo-blocking & Delivery';
$e = fn($v) => htmlspecialchars((string) $v, ENT_QUOTES, 'UTF-8');
$names = fn(string $list) => implode(', ', array_map(fn($c) => $countries[$c] ?? $c, array_filter(explode(',', $list))));
?>
<style>
    .geo-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 1rem; }
    @media (max-width: 1100px) { .geo-grid { grid-template-columns: 1fr; } }
    .muted { color: var(--text-muted); } .small { font-size: 0.8125rem; }
    .two { display: grid; grid-template-columns: 1fr 1fr; gap: 0.75rem; }
    .row-gap { display: flex; gap: 0.5rem; flex-wrap: wrap; align-items: center; }
    .kv { display: grid; grid-template-columns: 190px 1fr; gap: 0.35rem 0.75rem; font-size: 0.875rem; }
    .kv span:nth-child(odd) { color: var(--text-muted); }
    .hits { position: relative; }
    .hits ul { position: absolute; z-index: 20; left: 0; right: 0; margin: 2px 0 0; padding: 0; list-style: none; background: #0f172a; border: 1px solid var(--border-color); border-radius: 8px; max-height: 220px; overflow-y: auto; display: none; }
    .hits li { padding: 0.45rem 0.75rem; cursor: pointer; } .hits li:hover { background: rgba(99,102,241,0.2); }
    #geoNote { position: fixed; right: 1.25rem; bottom: 1.25rem; z-index: 1100; padding: 0.7rem 1rem; border-radius: 8px; background: #334155; color: #fff; display: none; max-width: 460px; }
    .card { margin-bottom: 1rem; }
</style>

<div class="page-header flex justify-between items-center">
    <div>
        <h1 class="page-title">Geo-blocking &amp; Delivery</h1>
        <p class="page-subtitle">Where the service and individual titles may be watched, and how streams are handed to viewers.</p>
    </div>
    <a href="/admin/edges" class="btn btn-secondary"><i class="lucide-globe"></i> Edges</a>
</div>

<div class="geo-grid">
<div>
    <div class="card">
        <div class="card-header"><h3 class="card-title">Where the service may be watched</h3></div>
        <div class="card-body">
            <div class="form-group"><label class="form-label">Rule</label>
                <select class="form-input" id="gMode">
                    <option value="off"<?= $config['geo_mode'] === 'off' ? ' selected' : '' ?>>No restriction</option>
                    <option value="allow"<?= $config['geo_mode'] === 'allow' ? ' selected' : '' ?>>Only in these countries</option>
                    <option value="block"<?= $config['geo_mode'] === 'block' ? ' selected' : '' ?>>Everywhere except these countries</option>
                </select></div>
            <div class="form-group"><label class="form-label">Countries (two-letter codes, separated by commas)</label>
                <input class="form-input" id="gCountries" value="<?= $e(implode(', ', $config['geo_countries'])) ?>" placeholder="BB, TT, LC, VC, GD">
                <span class="muted small" id="gNames"><?= $e($names(implode(',', $config['geo_countries']))) ?></span></div>
            <div class="two">
                <div class="form-group"><label class="form-label">Viewers whose country is not known</label>
                    <select class="form-input" id="gUnknown">
                        <option value="allow"<?= $config['geo_unknown'] === 'allow' ? ' selected' : '' ?>>May watch</option>
                        <option value="block"<?= $config['geo_unknown'] === 'block' ? ' selected' : '' ?>>May not watch</option>
                    </select></div>
                <div class="form-group"><label class="form-label">Viewers on our own network count as</label>
                    <select class="form-input" id="gLocal">
                        <option value="">Unknown</option>
                        <?php foreach ($countries as $cc => $name): ?><option value="<?= $e($cc) ?>"<?= $config['local_country'] === $cc ? ' selected' : '' ?>><?= $e($name) ?></option><?php endforeach; ?>
                    </select></div>
            </div>
            <div class="form-group"><label class="form-label">Where the viewer's address comes from</label>
                <select class="form-input" id="gSource">
                    <option value="auto"<?= $config['ip_source'] === 'auto' ? ' selected' : '' ?>>Automatic (our proxy's X-Forwarded-For when behind one)</option>
                    <option value="cloudflare"<?= $config['ip_source'] === 'cloudflare' ? ' selected' : '' ?>>Cloudflare (this site is behind Cloudflare's proxy)</option>
                    <option value="forwarded"<?= $config['ip_source'] === 'forwarded' ? ' selected' : '' ?>>X-Forwarded-For</option>
                    <option value="direct"<?= $config['ip_source'] === 'direct' ? ' selected' : '' ?>>The connection itself (no proxy in front)</option>
                </select>
                <span class="muted small">Right now you appear as <strong><?= $e($myIp) ?></strong>, taken to be in <strong><?= $e($countries[$myCountry] ?? 'an unknown country') ?></strong>. If that is a proxy's address, this setting is wrong.</span></div>
            <button class="btn btn-primary" onclick="saveGeo()">Save</button>
            <p class="muted small" style="margin-top:0.75rem">Blocking is by IP address: a viewer on a VPN that comes out in an allowed country gets through.</p>
        </div>
    </div>

    <div class="card">
        <div class="card-header"><h3 class="card-title">Rules for single titles</h3></div>
        <div class="card-body">
            <p class="muted small">A title with a rule follows its rule instead of the service list. Channels are checked when Play is pressed.
                A rule on a series covers all its episodes.</p>
            <div class="table-container"><table>
                <thead><tr><th>Title</th><th>Kind</th><th>Rule</th><th></th></tr></thead>
                <tbody>
                <?php if (!$rules): ?><tr><td colspan="4" class="muted">No rules.</td></tr><?php endif; ?>
                <?php foreach ($rules as $r): ?>
                    <tr><td><?= $e($r['title'] ?? ('#' . $r['content_id'])) ?></td><td><?= $e(ucfirst($r['content_type'])) ?></td>
                        <td><?= $r['mode'] === 'allow' ? 'Only in ' : 'Not in ' ?><?= $e($names($r['countries'])) ?></td>
                        <td><button class="btn btn-danger btn-sm" onclick="dropRule(<?= (int) $r['id'] ?>)">Remove</button></td></tr>
                <?php endforeach; ?>
                </tbody></table></div>
            <div class="two" style="margin-top:1rem">
                <div class="form-group"><label class="form-label">Kind</label>
                    <select class="form-input" id="rType"><option value="channel">Channel</option><option value="movie">Movie</option><option value="series">Series</option></select></div>
                <div class="form-group hits"><label class="form-label">Title</label>
                    <input class="form-input" id="rSearch" placeholder="Type to search" autocomplete="off"><ul id="rHits"></ul></div>
            </div>
            <div class="two">
                <div class="form-group"><label class="form-label">Rule</label>
                    <select class="form-input" id="rMode"><option value="allow">Only in these countries</option><option value="block">Not in these countries</option></select></div>
                <div class="form-group"><label class="form-label">Countries</label><input class="form-input" id="rCountries" placeholder="BB, TT"></div>
            </div>
            <button class="btn btn-primary" onclick="addRule()">Add rule</button>
        </div>
    </div>
</div>

<div>
    <div class="card">
        <div class="card-header"><h3 class="card-title">Country list</h3></div>
        <div class="card-body">
            <div class="kv" id="dbInfo">
                <?php if ($geoDb['installed']): ?>
                    <span>Installed</span><span><?= number_format($geoDb['v4']) ?> IPv4 and <?= number_format($geoDb['v6']) ?> IPv6 ranges</span>
                    <span>Last updated</span><span><?= $e(gmdate('j M Y', $geoDb['updated_at'])) ?></span>
                <?php else: ?>
                    <span>Installed</span><span>No. Every viewer's country is unknown until a list is loaded.</span>
                <?php endif; ?>
            </div>
            <div class="row-gap" style="margin-top:0.75rem">
                <button class="btn btn-primary" id="dbFetch" onclick="geoDb(false)">Download the latest list</button>
                <input type="file" id="dbFile" accept=".csv,.gz" style="max-width:230px">
                <button class="btn btn-secondary" onclick="geoDb(true)">Load this file</button>
            </div>
            <p class="muted small" style="margin-top:0.75rem">The list is DB-IP's free country list, updated monthly (<a href="https://db-ip.com" target="_blank" rel="noopener">IP Geolocation by DB-IP</a>).
                To keep it current: <code>php scripts/geoip-update.php</code> once a month.</p>
            <div class="row-gap"><input class="form-input" id="lkIp" placeholder="Check an address, e.g. 8.8.8.8" style="max-width:260px"><button class="btn btn-secondary" onclick="lookup()">Check</button><span id="lkOut" class="small"></span></div>
        </div>
    </div>

    <div class="card">
        <div class="card-header"><h3 class="card-title">Delivery</h3></div>
        <div class="card-body">
            <label style="display:flex;gap:0.5rem;align-items:center;margin-bottom:0.75rem"><input type="checkbox" id="dOn"<?= $config['enabled'] ? ' checked' : '' ?>> Send viewers to the edges (off: each channel's own address is given out, as before edges)</label>
            <label style="display:flex;gap:0.5rem;align-items:center;margin-bottom:0.75rem"><input type="checkbox" id="dEnt"<?= $config['enforce_entitlement'] ? ' checked' : '' ?>> Check the viewer's package on the server before giving a channel's address (the apps already hide Play; this stops anyone going around them)</label>
            <div class="two">
                <div class="form-group"><label class="form-label">A stream address stays valid for (hours)</label><input class="form-input" id="dHours" type="number" step="0.5" min="0.1" max="24" value="<?= $e(round($config['token_ttl'] / 3600, 2)) ?>"></div>
                <div class="form-group"><label class="form-label">Shared answers are reused for (seconds)</label><input class="form-input" id="dShared" type="number" min="0" max="60" value="<?= (int) $config['shared_cache'] ?>">
                    <span class="muted small">Guide and content manifest. 0 works them out for every request.</span></div>
            </div>
            <div class="two">
                <div class="form-group"><label class="form-label">Play requests per account per minute (0 = no limit)</label><input class="form-input" id="dPlay" type="number" min="0" value="<?= (int) $config['rate_play'] ?>"></div>
                <div class="form-group"><label class="form-label">Sign-in attempts per address per minute (0 = no limit)</label><input class="form-input" id="dLogin" type="number" min="0" value="<?= (int) $config['rate_login'] ?>">
                    <span class="muted small">Keep it generous: a hotel's guests share one address.</span></div>
            </div>
            <div class="form-group"><label class="form-label">Folder holding the edges' certificate</label><input class="form-input" id="dCert" value="<?= $e($config['cert_dir']) ?>"></div>
            <?php if (!empty($vodServers)): ?>
            <div class="form-group"><label class="form-label">Where the edges fetch movies and episodes from</label>
                <?php foreach ($vodServers as $vs): ?>
                <div class="row-gap" style="margin-bottom:0.4rem"><span style="min-width:9rem"><?= $e($vs['name']) ?></span>
                    <input class="form-input vodOrigin" data-id="<?= (int) $vs['id'] ?>" value="<?= $e($config['vod_origins'][$vs['id']] ?? '') ?>" placeholder="<?= $e($vs['url']) ?>"></div>
                <?php endforeach; ?>
                <span class="muted small">Only needed when the edge beside a VOD server must reach it at another address than the middleware does (shown in grey). Example: http://192.168.110.20:8090</span></div>
            <label style="display:flex;gap:0.5rem;align-items:center;margin-bottom:0.75rem"><input type="checkbox" id="dKeys"<?= $config['keys_via_edges_only'] ? ' checked' : '' ?>> Give movie keys only through the edges (tick once every app plays movies through an edge; older app versions then stop playing encrypted movies)</label>
            <?php endif; ?>
            <button class="btn btn-primary" onclick="saveDelivery()">Save</button>
        </div>
    </div>

    <div class="card">
        <div class="card-header"><h3 class="card-title">Certificate and signing keys</h3></div>
        <div class="card-body">
            <div class="kv">
                <span>Edges' certificate</span><span><?= $cert['installed'] ? 'Installed, covers ' . $e($cert['names']) : 'None yet in ' . $e($cert['dir']) . ' (run scripts/edge-cert.sh)' ?></span>
                <?php if ($cert['installed'] && !empty($cert['expires'])): ?><span>Runs out</span><span><?= $e(gmdate('j M Y', $cert['expires'])) ?> (renewed automatically)</span><?php endif; ?>
                <span>Signing keys</span><span><?= $e(implode(', ', array_map(fn($k) => $k['kid'] . ' (' . gmdate('j M Y', $k['created']) . ')', $keys))) ?></span>
            </div>
            <div class="row-gap" style="margin-top:0.75rem">
                <button class="btn btn-secondary" onclick="rotate()">Make a new signing key</button>
                <span class="muted small">Do this if a key may have leaked. Viewers are not interrupted: the key before stays valid until its addresses run out.</span>
            </div>
        </div>
    </div>

    <div class="card">
        <div class="card-header"><h3 class="card-title">Cut off a viewer</h3></div>
        <div class="card-body">
            <p class="muted small">Stops every stream an account has open, on every edge, within about ten seconds. It does not suspend the account: they can press Play again.</p>
            <div class="row-gap"><input class="form-input" id="cutWho" placeholder="Subscriber id or email" style="max-width:300px"><button class="btn btn-danger" onclick="cutOff()">Cut off</button></div>
        </div>
    </div>
</div>
</div>
<div id="geoNote"></div>

<script>
(function () {
    var CSRF = <?= json_encode($csrf) ?>, COUNTRIES = <?= json_encode($countries) ?>, picked = null;
    function note(t) { var n = document.getElementById('geoNote'); n.textContent = t; n.style.display = 'block'; clearTimeout(n._t); n._t = setTimeout(function () { n.style.display = 'none'; }, 6000); }
    function v(id) { return document.getElementById(id).value; }
    function post(url, fields, file) {
        var fd = new FormData(); fd.append('_token', CSRF);
        Object.keys(fields || {}).forEach(function (k) { fd.append(k, fields[k]); });
        if (file) fd.append('file', file);
        return fetch(url, { method: 'POST', body: fd, credentials: 'same-origin' }).then(function (r) { return r.json(); });
    }
    function done(r, reload) { if (!r.success) { note(r.message || 'That did not work.'); return; } note(r.message || 'Saved'); if (reload) setTimeout(function () { location.reload(); }, 700); }
    document.getElementById('gCountries').addEventListener('input', function () {
        var seen = {}, out = [];
        this.value.toUpperCase().split(/[^A-Z]+/).forEach(function (c) { if (c.length === 2 && !seen[c]) { seen[c] = 1; out.push(COUNTRIES[c] || (c + ' (not a country code)')); } });
        document.getElementById('gNames').textContent = out.join(', ');
    });
    window.saveGeo = function () { post('/admin/edges/geo/save', { geo_mode: v('gMode'), geo_countries: v('gCountries'), geo_unknown: v('gUnknown'), local_country: v('gLocal'), ip_source: v('gSource') }).then(function (r) { done(r, true); }); };
    window.saveDelivery = function () {
        var d = { edge_delivery: document.getElementById('dOn').checked ? '1' : '0', enforce_entitlement: document.getElementById('dEnt').checked ? '1' : '0', token_hours: v('dHours'), shared_cache: v('dShared'), rate_play: v('dPlay'), rate_login: v('dLogin'), cert_dir: v('dCert') };
        var origins = {}, bad = null, boxes = document.querySelectorAll('.vodOrigin');
        boxes.forEach(function (b) { var u = b.value.trim(); if (u && !/^https?:\/\/[^\s\/]+/.test(u)) bad = u; if (u) origins[b.getAttribute('data-id')] = u; });
        if (bad) { note('"' + bad + '" is not an address: it should start with http:// or https://'); return; }
        if (boxes.length) { d.vod_origins = JSON.stringify(origins); d.keys_via_edges_only = document.getElementById('dKeys').checked ? '1' : '0'; }
        post('/admin/edges/geo/save', d).then(function (r) { done(r, true); });
    };
    window.dropRule = function (id) { if (confirm('Remove this rule?')) post('/admin/edges/geo/rules/' + id + '/delete').then(function (r) { done(r, true); }); };
    window.addRule = function () {
        if (!picked) { note('Choose a title from the search results first.'); return; }
        post('/admin/edges/geo/rules/save', { content_type: v('rType'), content_id: picked, mode: v('rMode'), countries: v('rCountries') }).then(function (r) { done(r, true); });
    };
    var timer = null;
    document.getElementById('rSearch').addEventListener('input', function () {
        picked = null; clearTimeout(timer);
        var q = this.value, box = document.getElementById('rHits');
        if (q.length < 2) { box.style.display = 'none'; return; }
        timer = setTimeout(function () {
            fetch('/admin/edges/geo/titles?type=' + encodeURIComponent(v('rType')) + '&q=' + encodeURIComponent(q), { credentials: 'same-origin' }).then(function (r) { return r.json(); }).then(function (d) {
                box.textContent = '';
                (d.items || []).forEach(function (it) {
                    var li = document.createElement('li'); li.textContent = it.title;
                    li.onclick = function () { picked = it.id; document.getElementById('rSearch').value = it.title; box.style.display = 'none'; };
                    box.appendChild(li);
                });
                box.style.display = (d.items || []).length ? 'block' : 'none';
            });
        }, 250);
    });
    document.getElementById('rType').addEventListener('change', function () { picked = null; document.getElementById('rSearch').value = ''; });
    window.geoDb = function (upload) {
        var f = upload ? document.getElementById('dbFile').files[0] : null;
        if (upload && !f) { note('Choose the file first (dbip-country-lite-....csv.gz).'); return; }
        note(upload ? 'Loading the file...' : 'Downloading the list (this can take a minute)...');
        post('/admin/edges/geo/database', {}, f).then(function (r) { done(r, r.success); });
    };
    window.lookup = function () {
        fetch('/admin/edges/geo/lookup?ip=' + encodeURIComponent(v('lkIp')), { credentials: 'same-origin' }).then(function (r) { return r.json(); }).then(function (d) {
            document.getElementById('lkOut').textContent = d.success ? d.name + ': the service ' + (d.service_allowed ? 'may' : 'may not') + ' be watched there' : d.message;
        });
    };
    window.rotate = function () { if (confirm('Make a new signing key?')) post('/admin/edges/keys/rotate').then(function (r) { done(r, true); }); };
    window.cutOff = function () { post('/admin/edges/cut-off', { who: v('cutWho') }).then(function (r) { done(r, false); }); };
})();
</script>
