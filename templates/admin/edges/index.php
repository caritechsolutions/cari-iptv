<?php
$pageTitle = 'Edges';
$e = fn($v) => htmlspecialchars((string) $v, ENT_QUOTES, 'UTF-8');
?>
<link rel="stylesheet" href="/assets/vendor/leaflet/leaflet.css">
<style>
    #edgeMap { height: 420px; border-radius: 10px; background: #0b1220; }
    .leaflet-container { font: inherit; }
    .edge-dot { display: inline-block; width: 10px; height: 10px; border-radius: 50%; margin-right: 0.4rem; vertical-align: middle; }
    .st-up { background: #22c55e; } .st-draining { background: #f59e0b; } .st-down { background: #ef4444; } .st-off, .st-new { background: #64748b; }
    .edge-grid { display: grid; grid-template-columns: 2fr 1fr; gap: 1rem; margin-bottom: 1rem; }
    @media (max-width: 1100px) { .edge-grid { grid-template-columns: 1fr; } }
    .mini-list { list-style: none; margin: 0; padding: 0; max-height: 180px; overflow-y: auto; }
    .mini-list li { display: flex; justify-content: space-between; padding: 0.3rem 0; border-bottom: 1px solid var(--border-color); font-size: 0.875rem; }
    .muted { color: var(--text-muted); } .small { font-size: 0.8125rem; }
    .loadbar { height: 5px; border-radius: 3px; background: rgba(255,255,255,0.08); overflow: hidden; margin-top: 4px; min-width: 70px; }
    .loadbar i { display: block; height: 100%; background: var(--primary); }
    .em-overlay { position: fixed; inset: 0; background: rgba(0,0,0,0.6); z-index: 1000; display: none; align-items: center; justify-content: center; padding: 1rem; }
    .em-overlay.active { display: flex; }
    .em-box { background: #1e293b; border: 1px solid #475569; border-radius: 12px; width: 100%; max-width: 640px; max-height: 92vh; overflow-y: auto; }
    .em-head, .em-foot { padding: 1rem 1.25rem; display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; }
    .em-head { border-bottom: 1px solid var(--border-color); } .em-foot { border-top: 1px solid var(--border-color); justify-content: flex-end; }
    .em-body { padding: 1.25rem; }
    .two { display: grid; grid-template-columns: 1fr 1fr; gap: 0.75rem; }
    .cmd { width: 100%; min-height: 110px; font-family: monospace; font-size: 0.8rem; background: #0b1220; color: #e2e8f0; border: 1px solid var(--border-color); border-radius: 8px; padding: 0.75rem; }
    .notice { padding: 0.7rem 0.9rem; border-radius: 8px; background: rgba(245,158,11,0.14); color: #fcd34d; font-size: 0.875rem; margin-bottom: 1rem; }
    .act { display: flex; gap: 0.3rem; flex-wrap: nowrap; }
    #edgeRows td { white-space: nowrap; }
    #edgeNote { position: fixed; right: 1.25rem; bottom: 1.25rem; z-index: 1100; padding: 0.7rem 1rem; border-radius: 8px; background: #334155; color: #fff; display: none; max-width: 420px; }
</style>

<div class="page-header flex justify-between items-center">
    <div>
        <h1 class="page-title">Edges</h1>
        <p class="page-subtitle">The servers viewers fetch video from. The middleware sends each viewer to the nearest healthy edge with room.</p>
    </div>
    <div style="display:flex;gap:0.5rem;">
        <a href="/admin/edges/geo" class="btn btn-secondary"><i class="lucide-shield"></i> Geo-blocking &amp; delivery</a>
        <button class="btn btn-primary" onclick="openEdge(null)"><i class="lucide-plus"></i> Add edge</button>
    </div>
</div>

<?php if (!$config['enabled']): ?>
    <div class="notice">Edge delivery is switched off: viewers are given each channel's own address. Switch it on under Geo-blocking &amp; delivery.</div>
<?php endif; ?>
<?php if (!$cert['installed']): ?>
    <div class="notice">No certificate for the edges yet (looked in <?= $e($cert['dir']) ?>). Edges run with a self-signed one until then: fine for testing with VLC, but browsers and apps will refuse it. Run <code>scripts/edge-cert.sh</code> on this server.</div>
<?php endif; ?>

<div class="stats-grid">
    <div class="stat-card"><div class="stat-content"><div class="stat-label">Edges up</div><div class="stat-value" id="sUp">-</div></div></div>
    <div class="stat-card"><div class="stat-content"><div class="stat-label">Viewers</div><div class="stat-value" id="sViewers">-</div></div></div>
    <div class="stat-card"><div class="stat-content"><div class="stat-label">Sending</div><div class="stat-value" id="sMbps">-</div></div></div>
    <div class="stat-card"><div class="stat-content"><div class="stat-label">Updated</div><div class="stat-value" id="sTime" style="font-size:1.1rem">-</div></div></div>
</div>

<div class="edge-grid">
    <div class="card"><div class="card-body"><div id="edgeMap"></div>
        <p class="muted small" style="margin:0.5rem 0 0">Circles are edges (green up, amber draining, red down, grey off). Blue circles are viewers by country.</p></div></div>
    <div>
        <div class="card" style="margin-bottom:1rem"><div class="card-header"><h3 class="card-title">Viewers by country</h3></div><div class="card-body"><ul class="mini-list" id="byCountry"></ul></div></div>
        <div class="card"><div class="card-header"><h3 class="card-title">Viewers by channel or title</h3></div><div class="card-body"><ul class="mini-list" id="byChannel"></ul></div></div>
    </div>
</div>

<div class="card">
    <div class="table-container">
        <table>
            <thead><tr><th>Edge</th><th>State</th><th>Viewers</th><th>Sending</th><th>From cache</th><th>Cache</th><th>Certificate</th><th>Version</th><th>Last report</th><th></th></tr></thead>
            <tbody id="edgeRows"><tr><td colspan="10" class="muted">Loading...</td></tr></tbody>
        </table>
    </div>
</div>

<!-- add / edit -->
<div class="em-overlay" id="edgeModal">
    <div class="em-box">
        <div class="em-head"><h3 id="emTitle">Add edge</h3><button class="btn btn-secondary btn-sm" onclick="closeEdge()">Close</button></div>
        <div class="em-body" id="emForm">
            <div class="two">
                <div class="form-group"><label class="form-label">Name</label><input class="form-input" id="fName" placeholder="Barbados 1"></div>
                <div class="form-group"><label class="form-label">Country</label>
                    <select class="form-input" id="fCountry">
                        <?php foreach ($countries as $cc => $name): ?><option value="<?= $e($cc) ?>"<?= $cc === 'BB' ? ' selected' : '' ?>><?= $e($name) ?></option><?php endforeach; ?>
                    </select></div>
            </div>
            <div class="two">
                <div class="form-group"><label class="form-label">Public address</label><input class="form-input" id="fHost" placeholder="edge1.edge.example.net">
                    <span class="muted small">The name viewers connect to. It must be in DNS and covered by the edges' certificate.</span></div>
                <div class="form-group"><label class="form-label">HTTPS port</label><input class="form-input" id="fPort" type="number" value="8843"></div>
            </div>
            <div class="form-group"><label class="form-label">Fetches from</label>
                <select class="form-input" id="fParent"></select>
                <span class="muted small">The edge beside the packager fetches from the packager. Edges elsewhere fetch from another edge.</span></div>
            <div class="two">
                <div class="form-group"><label class="form-label">Most viewers (0 = no limit)</label><input class="form-input" id="fMaxS" type="number" value="0"></div>
                <div class="form-group"><label class="form-label">Most Mb/s (0 = no limit)</label><input class="form-input" id="fMaxM" type="number" value="0"></div>
            </div>
            <div class="two">
                <div class="form-group"><label class="form-label">Latitude (optional)</label><input class="form-input" id="fLat" placeholder="middle of the country"></div>
                <div class="form-group"><label class="form-label">Longitude (optional)</label><input class="form-input" id="fLng" placeholder="middle of the country"></div>
            </div>
            <label style="display:flex;gap:0.5rem;align-items:center"><input type="checkbox" id="fEnabled" checked> Send viewers to this edge</label>
        </div>
        <div class="em-body" id="emCmd" style="display:none">
            <p>Run this on the new server (Ubuntu). It installs the edge and connects it to this middleware.</p>
            <div class="notice" id="emOrigin">Replace <strong>PACKAGER_ADDRESS</strong> with the packager's address on the local network before running it.</div>
            <textarea class="cmd" id="emCommand" readonly></textarea>
            <p class="muted small">The secret in this command is shown once. If it is lost, use "New install command" on the edge's row (the old secret then stops working).</p>
            <button class="btn btn-secondary btn-sm" onclick="copyCmd()">Copy</button>
        </div>
        <div class="em-foot" id="emFoot"><button class="btn btn-secondary" onclick="closeEdge()">Cancel</button><button class="btn btn-primary" onclick="saveEdge()">Save</button></div>
    </div>
</div>
<div id="edgeNote"></div>

<script src="/assets/vendor/leaflet/leaflet.js"></script>
<script>
(function () {
    var CSRF = <?= json_encode($csrf) ?>, COUNTRIES = <?= json_encode($countries) ?>;
    var data = <?= json_encode($overview) ?>, editing = null, map = null, layer = null;
    function el(tag, text, cls) { var x = document.createElement(tag); if (text !== undefined && text !== null) x.textContent = text; if (cls) x.className = cls; return x; }
    function note(t) { var n = document.getElementById('edgeNote'); n.textContent = t; n.style.display = 'block'; clearTimeout(n._t); n._t = setTimeout(function () { n.style.display = 'none'; }, 5000); }
    function gb(b) { return b >= 1e12 ? (b / 1e12).toFixed(2) + ' TB' : b >= 1e9 ? (b / 1e9).toFixed(1) + ' GB' : (b / 1e6).toFixed(0) + ' MB'; }
    function post(url, fields) {
        var fd = new FormData(); fd.append('_token', CSRF);
        Object.keys(fields || {}).forEach(function (k) { fd.append(k, fields[k]); });
        return fetch(url, { method: 'POST', body: fd, credentials: 'same-origin' }).then(function (r) { return r.json(); });
    }
    var STATE = { up: 'Up', draining: 'Draining', down: 'Not reporting', off: 'Switched off', 'new': 'Waiting for its first report' };

    function drawMap() {
        if (!window.L) { document.getElementById('edgeMap').textContent = 'The map could not be loaded (it needs internet access from this browser). The table below has the same numbers.'; return; }
        if (!map) {
            map = L.map('edgeMap', { worldCopyJump: true, attributionControl: true }).setView([14, -62], 4);
            L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom: 12, attribution: '&copy; OpenStreetMap contributors' }).addTo(map);
            layer = L.layerGroup().addTo(map);
        }
        layer.clearLayers();
        (data.countries || []).forEach(function (c) {
            if (c.lat === null) return;
            L.circleMarker([c.lat, c.lng], { radius: Math.min(26, 5 + Math.sqrt(c.viewers) * 2), color: '#3b82f6', weight: 1, fillOpacity: 0.25 })
                .bindTooltip(c.name + ': ' + c.viewers + ' viewer(s)').addTo(layer);
        });
        var color = { up: '#22c55e', draining: '#f59e0b', down: '#ef4444', off: '#64748b', 'new': '#64748b' };
        (data.edges || []).forEach(function (x) {
            if (x.latitude === null || x.longitude === null) return;
            L.circleMarker([parseFloat(x.latitude), parseFloat(x.longitude)], { radius: 9, color: '#0f172a', weight: 2, fillColor: color[x.state], fillOpacity: 1 })
                .bindTooltip(x.name + ' (' + STATE[x.state] + '): ' + x.sessions + ' viewer(s), ' + parseFloat(x.mbps).toFixed(1) + ' Mb/s').addTo(layer);
        });
    }

    function list(id, rows, empty) {
        var ul = document.getElementById(id); ul.textContent = '';
        if (!rows.length) { ul.appendChild(el('li', empty, 'muted')); return; }
        rows.forEach(function (r) { var li = el('li'); li.appendChild(el('span', r[0])); li.appendChild(el('strong', String(r[1]))); ul.appendChild(li); });
    }

    function draw() {
        document.getElementById('sUp').textContent = data.up + ' of ' + data.edges.length;
        document.getElementById('sViewers').textContent = data.sessions;
        document.getElementById('sMbps').textContent = data.mbps + ' Mb/s';
        document.getElementById('sTime').textContent = new Date().toLocaleTimeString();
        list('byCountry', (data.countries || []).map(function (c) { return [c.name, c.viewers]; }), 'Nobody watching');
        list('byChannel', Object.keys(data.channels || {}).map(function (k) { return [(data.titles || {})[k] || k, data.channels[k]]; }), 'Nobody watching');
        var tb = document.getElementById('edgeRows'); tb.textContent = '';
        if (!data.edges.length) { var tr0 = el('tr'); var td0 = el('td', 'No edges yet. Add the first one: the edge beside the packager.', 'muted'); td0.colSpan = 10; tr0.appendChild(td0); tb.appendChild(tr0); }
        data.edges.forEach(function (x) {
            var s = x.stats || {}, tr = el('tr');
            var n = el('td'); n.appendChild(el('div', x.name)); n.appendChild(el('div', x.host + ':' + x.port + '  ' + (COUNTRIES[x.country] || x.country), 'muted small')); tr.appendChild(n);
            var st = el('td'); st.appendChild(el('span', null, 'edge-dot st-' + x.state)); st.appendChild(document.createTextNode(STATE[x.state])); tr.appendChild(st);
            var v = el('td'); v.appendChild(el('div', x.sessions + (parseInt(x.max_sessions) ? ' of ' + x.max_sessions : '')));
            if (x.load !== null) { var b = el('div', null, 'loadbar'); var i = el('i'); i.style.width = Math.min(100, x.load * 100).toFixed(0) + '%'; b.appendChild(i); v.appendChild(b); }
            tr.appendChild(v);
            tr.appendChild(el('td', parseFloat(x.mbps).toFixed(1) + ' Mb/s' + (parseInt(x.max_mbps) ? ' of ' + x.max_mbps : '')));
            var asked = (s.hits || 0) + (s.misses || 0);
            tr.appendChild(el('td', asked ? (100 * s.hits / asked).toFixed(1) + '%' : '-'));
            tr.appendChild(el('td', s.cache_bytes !== undefined ? gb(s.cache_bytes) + ' of ' + gb(s.cache_limit_bytes || 0) : '-'));
            tr.appendChild(el('td', s.cert ? (s.cert === 'installed' ? 'Installed' : 'Self-signed') : '-'));
            tr.appendChild(el('td', x.version || '-'));
            tr.appendChild(el('td', x.age === null ? 'never' : x.age + ' s ago'));
            var a = el('td'), box = el('div', null, 'act');
            function btn(label, fn, cls) { var bt = el('button', label, 'btn btn-sm ' + (cls || 'btn-secondary')); bt.onclick = fn; box.appendChild(bt); }
            btn('Edit', function () { openEdge(x); });
            if (parseInt(x.enabled)) btn(parseInt(x.draining) ? 'Stop draining' : 'Drain', function () { flag(x.id, 'draining', !parseInt(x.draining)); });
            btn(parseInt(x.enabled) ? 'Switch off' : 'Switch on', function () { flag(x.id, 'enabled', !parseInt(x.enabled)); });
            btn('Install command', function () { newSecret(x); });
            btn('Remove', function () { removeEdge(x); }, 'btn-danger');
            a.appendChild(box); tr.appendChild(a);
            tb.appendChild(tr);
        });
        drawMap();
    }

    function refresh() {
        fetch('/admin/edges/data', { credentials: 'same-origin' }).then(function (r) { return r.json(); }).then(function (d) { if (d.success) { data = d; if (!document.getElementById('edgeModal').classList.contains('active')) draw(); } }).catch(function () {});
    }
    function flag(id, name, on) { post('/admin/edges/' + id + '/flag', { flag: name, on: on ? 1 : '' }).then(function (r) { if (!r.success) note(r.message); refresh(); }); }
    function removeEdge(x) {
        if (!confirm('Remove ' + x.name + '? Viewers on it move to another edge; edges it feeds will need a new "Fetches from".')) return;
        post('/admin/edges/' + x.id + '/delete').then(function (r) { if (!r.success) note(r.message); refresh(); });
    }
    function showCommand(r) {
        document.getElementById('emForm').style.display = 'none'; document.getElementById('emFoot').style.display = 'none';
        document.getElementById('emCmd').style.display = ''; document.getElementById('emCommand').value = r.command;
        document.getElementById('emOrigin').style.display = r.needs_origin ? '' : 'none';
        document.getElementById('edgeModal').classList.add('active');
    }
    function newSecret(x) {
        if (!confirm('Make a new install command for ' + x.name + '? Its present secret stops working, so a running edge must be re-installed with the new command.')) return;
        post('/admin/edges/' + x.id + '/secret').then(function (r) { if (!r.success) { note(r.message); return; } document.getElementById('emTitle').textContent = 'Install command for ' + x.name; showCommand(r); });
    }
    window.copyCmd = function () { var t = document.getElementById('emCommand'); t.select(); try { navigator.clipboard.writeText(t.value); note('Copied'); } catch (e) { document.execCommand('copy'); } };
    window.openEdge = function (x) {
        editing = x;
        document.getElementById('emTitle').textContent = x ? 'Edit ' + x.name : 'Add edge';
        document.getElementById('emForm').style.display = ''; document.getElementById('emFoot').style.display = ''; document.getElementById('emCmd').style.display = 'none';
        var p = document.getElementById('fParent'); p.textContent = '';
        var o = el('option', 'The packager (this edge sits beside it)'); o.value = ''; p.appendChild(o);
        data.edges.forEach(function (y) { if (x && y.id === x.id) return; var op = el('option', 'Edge: ' + y.name); op.value = y.id; p.appendChild(op); });
        document.getElementById('fName').value = x ? x.name : '';
        document.getElementById('fHost').value = x ? x.host : '';
        document.getElementById('fPort').value = x ? x.port : 8843;
        document.getElementById('fCountry').value = x ? x.country : 'BB';
        p.value = x && x.parent_id ? x.parent_id : '';
        document.getElementById('fMaxS').value = x ? x.max_sessions : 0;
        document.getElementById('fMaxM').value = x ? x.max_mbps : 0;
        document.getElementById('fLat').value = x && x.latitude !== null ? x.latitude : '';
        document.getElementById('fLng').value = x && x.longitude !== null ? x.longitude : '';
        document.getElementById('fEnabled').checked = x ? !!parseInt(x.enabled) : true;
        document.getElementById('edgeModal').classList.add('active');
    };
    window.closeEdge = function () { document.getElementById('edgeModal').classList.remove('active'); refresh(); };
    window.saveEdge = function () {
        var f = { name: document.getElementById('fName').value, host: document.getElementById('fHost').value, port: document.getElementById('fPort').value,
            country: document.getElementById('fCountry').value, parent_id: document.getElementById('fParent').value, max_sessions: document.getElementById('fMaxS').value,
            max_mbps: document.getElementById('fMaxM').value, latitude: document.getElementById('fLat').value, longitude: document.getElementById('fLng').value,
            enabled: document.getElementById('fEnabled').checked ? 1 : '', draining: editing && parseInt(editing.draining) ? 1 : '' };
        // moving an edge to another country moves its marker, unless a position was typed in
        if (editing && editing.country !== f.country && String(editing.latitude) === f.latitude) { f.latitude = ''; f.longitude = ''; }
        post(editing ? '/admin/edges/' + editing.id + '/update' : '/admin/edges/store', f).then(function (r) {
            if (!r.success) { note(r.message); return; }
            if (!editing) { document.getElementById('emTitle').textContent = 'Install the new edge'; showCommand(r); } else { closeEdge(); }
        });
    };
    draw();
    setInterval(refresh, 5000);
})();
</script>
