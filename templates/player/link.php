<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <meta name="theme-color" content="#06060e">
    <meta name="robots" content="noindex">
    <title>Link your TV - <?= htmlspecialchars($siteName, ENT_QUOTES, 'UTF-8') ?></title>
    <link rel="preconnect" href="https://fonts.googleapis.com">
    <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
    <link href="https://fonts.googleapis.com/css2?family=Inter:wght@300;400;500;600;700;800&display=swap" rel="stylesheet">
    <link rel="stylesheet" href="/assets/fonts/lucide/lucide.css">
    <link rel="stylesheet" href="/assets/css/player.css">
    <style>
        .link-code-input { text-align: center; font-size: 1.75rem; font-weight: 700; letter-spacing: 0.3em; text-transform: uppercase; padding: 0.9rem 0.5rem; font-variant-numeric: tabular-nums; }
        .link-code-input::placeholder { letter-spacing: 0.3em; opacity: 0.35; }
        .link-device { display: flex; align-items: center; gap: 0.9rem; padding: 1rem; border: 1px solid var(--p-border, rgba(255,255,255,0.12)); border-radius: 12px; margin-bottom: 1.25rem; }
        .link-device i { font-size: 1.75rem; color: var(--p-primary, #6366f1); }
        .link-device-name { font-weight: 600; color: var(--p-text); }
        .link-device-sub { font-size: 0.8125rem; color: var(--p-text-secondary); }
        .link-secondary { width: 100%; margin-top: 0.75rem; padding: 0.8rem; border-radius: 10px; border: 1px solid var(--p-border, rgba(255,255,255,0.15)); background: transparent; color: var(--p-text-secondary); font: inherit; font-weight: 600; cursor: pointer; }
        .link-account { font-size: 0.8125rem; color: var(--p-text-secondary); text-align: center; margin-bottom: 1.25rem; }
        .link-step { display: none; }
        .link-step.active { display: block; }
    </style>
</head>
<body>
    <div class="login-page">
        <div class="login-bg"></div>
        <div class="login-container">
            <div class="login-card">
                <div class="login-header">
                    <div class="login-logo">
                        <?php if (!empty($siteLogo)): ?>
                            <img src="<?= htmlspecialchars($siteLogo, ENT_QUOTES, 'UTF-8') ?>" alt="<?= htmlspecialchars($siteName, ENT_QUOTES, 'UTF-8') ?>" class="login-logo-img">
                        <?php else: ?>
                            <div class="login-logo-icon"><?= htmlspecialchars(strtoupper(substr($siteName, 0, 1)), ENT_QUOTES, 'UTF-8') ?></div>
                        <?php endif; ?>
                        <span class="login-logo-text"><?= htmlspecialchars($siteName, ENT_QUOTES, 'UTF-8') ?></span>
                    </div>
                </div>

                <div id="linkError" class="login-error" role="alert"></div>

                <!-- Step 1: enter the code -->
                <div id="stepCode" class="link-step">
                    <h1 class="login-title" style="text-align:center;">Link your TV</h1>
                    <p class="login-subtitle" style="text-align:center;">Enter the code shown on your TV screen</p>
                    <div class="link-account" id="accountLine"></div>
                    <form id="codeForm" class="login-form" novalidate>
                        <div class="form-group">
                            <label class="form-label" for="userCode" style="position:absolute;left:-9999px;">Code</label>
                            <input type="text" id="userCode" class="form-input link-code-input" placeholder="XXXX-XXXX"
                                   maxlength="9" autocomplete="off" autocapitalize="characters" autocorrect="off" spellcheck="false"
                                   value="<?= htmlspecialchars($prefillCode !== '' ? substr($prefillCode, 0, 4) . (strlen($prefillCode) > 4 ? '-' . substr($prefillCode, 4) : '') : '', ENT_QUOTES, 'UTF-8') ?>">
                        </div>
                        <button type="submit" class="login-btn" id="codeBtn">Continue</button>
                    </form>
                </div>

                <!-- Step 2: confirm the device -->
                <div id="stepConfirm" class="link-step">
                    <h1 class="login-title" style="text-align:center;">Sign in this device?</h1>
                    <p class="login-subtitle" style="text-align:center;margin-bottom:1.25rem;">Only continue if this is your TV and the code matches what it shows.</p>
                    <div class="link-device">
                        <i class="lucide-tv"></i>
                        <div>
                            <div class="link-device-name" id="deviceName"></div>
                            <div class="link-device-sub">Code <strong id="deviceCodeShown"></strong> &middot; will be signed in as <strong id="deviceAccount"></strong></div>
                        </div>
                    </div>
                    <button type="button" class="login-btn" id="approveBtn">Yes, sign in this TV</button>
                    <button type="button" class="link-secondary" id="denyBtn">No, that's not mine</button>
                </div>

                <!-- Step 3: done -->
                <div id="stepDone" class="link-step" style="text-align:center;">
                    <div class="verify-icon verify-icon-success"><i class="lucide-check"></i></div>
                    <h2 class="login-title">You're all set</h2>
                    <p style="color: var(--p-text-secondary); font-size: 0.9375rem; margin-bottom: 1.5rem;">
                        <span id="doneDevice">Your TV</span> is signing in now. It may take a few seconds to update.
                    </p>
                    <button type="button" class="link-secondary" id="anotherBtn">Link another device</button>
                </div>

                <!-- Declined -->
                <div id="stepDenied" class="link-step" style="text-align:center;">
                    <div class="verify-icon verify-icon-error"><i class="lucide-x"></i></div>
                    <h2 class="login-title">Sign-in declined</h2>
                    <p style="color: var(--p-text-secondary); font-size: 0.9375rem; margin-bottom: 1.5rem;">That device was not signed in.</p>
                    <button type="button" class="link-secondary" id="retryBtn">Enter a different code</button>
                </div>

                <div class="login-footer" id="linkFooter">
                    <a href="/" class="form-link">Back to <?= htmlspecialchars($siteName, ENT_QUOTES, 'UTF-8') ?></a>
                    &nbsp;&middot;&nbsp; <a href="#" class="form-link" id="switchAccount">Use a different account</a>
                </div>
            </div>
        </div>
    </div>

    <script>
    (function() {
        const API_BASE = '/api/v1';
        const $ = (id) => document.getElementById(id);
        const input = $('userCode');
        const errorEl = $('linkError');
        let currentCode = '';

        function clean(v) { return v.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 8); }
        function pretty(v) { v = clean(v); return v.length > 4 ? v.slice(0, 4) + '-' + v.slice(4) : v; }
        function showError(msg) { errorEl.textContent = msg; errorEl.classList.add('visible'); }
        function hideError() { errorEl.textContent = ''; errorEl.classList.remove('visible'); }
        function show(step) {
            ['stepCode', 'stepConfirm', 'stepDone', 'stepDenied'].forEach(function(s) { $(s).classList.toggle('active', s === step); });
        }
        function toLogin() {
            const code = clean(input.value);
            const next = '/link' + (code ? '?code=' + code : '');
            window.location.replace('/login?next=' + encodeURIComponent(next));
        }
        function signOutLocal() {
            ['access_token', 'refresh_token', 'token_expires', 'user', 'remember'].forEach(function(k) { localStorage.removeItem(k); });
        }

        // A valid access token, refreshing it first when it has (nearly) expired
        async function accessToken() {
            const token = localStorage.getItem('access_token');
            const expires = parseInt(localStorage.getItem('token_expires') || '0', 10);
            if (token && expires - Date.now() > 30000) return token;
            const refresh = localStorage.getItem('refresh_token');
            if (!refresh) return null;
            try {
                const res = await fetch(API_BASE + '/auth/refresh', {
                    method: 'POST', headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ refresh_token: refresh }),
                });
                const data = await res.json();
                if (!res.ok || !data.data) return null;
                localStorage.setItem('access_token', data.data.access_token);
                localStorage.setItem('token_expires', Date.now() + data.data.expires_in * 1000);
                return data.data.access_token;
            } catch (e) { return token || null; }
        }

        async function call(path, body) {
            const token = await accessToken();
            if (!token) { signOutLocal(); toLogin(); return null; }
            const res = await fetch(API_BASE + path, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json', 'Authorization': 'Bearer ' + token },
                body: JSON.stringify(body),
            });
            if (res.status === 401) { signOutLocal(); toLogin(); return null; }
            let data = {};
            try { data = await res.json(); } catch (e) {}
            return { ok: res.ok, data: data.data, error: data.error };
        }

        function accountLabel() {
            try {
                const u = JSON.parse(localStorage.getItem('user') || '{}');
                return u.email || u.username || 'your account';
            } catch (e) { return 'your account'; }
        }

        input.addEventListener('input', function() { input.value = pretty(input.value); hideError(); });

        $('codeForm').addEventListener('submit', async function(e) {
            e.preventDefault();
            hideError();
            const code = clean(input.value);
            if (code.length !== 8) { showError('Enter the 8-character code shown on your TV.'); return; }
            const btn = $('codeBtn');
            btn.disabled = true; btn.innerHTML = '<span class="login-spinner"></span> Checking...';
            try {
                const r = await call('/auth/device/lookup', { user_code: code });
                if (!r) return;
                if (!r.ok) { showError((r.error && r.error.message) || 'That code is not valid. Please try again.'); return; }
                currentCode = code;
                $('deviceName').textContent = r.data.device_name || 'TV';
                $('deviceCodeShown').textContent = pretty(code);
                $('deviceAccount').textContent = accountLabel();
                show('stepConfirm');
            } catch (err) {
                showError('Connection error. Please try again.');
            } finally {
                btn.disabled = false; btn.textContent = 'Continue';
            }
        });

        async function decide(allow) {
            hideError();
            const btn = allow ? $('approveBtn') : $('denyBtn');
            const label = btn.textContent;
            $('approveBtn').disabled = true; $('denyBtn').disabled = true;
            if (allow) btn.innerHTML = '<span class="login-spinner"></span> Signing in...';
            try {
                const r = await call('/auth/device/approve', { user_code: currentCode, allow: allow });
                if (!r) return;
                if (!r.ok) { show('stepCode'); showError((r.error && r.error.message) || 'That code is no longer valid. Please try again.'); return; }
                if (allow) { $('doneDevice').textContent = r.data.device_name || 'Your TV'; show('stepDone'); }
                else { show('stepDenied'); }
            } catch (err) {
                showError('Connection error. Please try again.');
            } finally {
                $('approveBtn').disabled = false; $('denyBtn').disabled = false; btn.textContent = label;
            }
        }
        $('approveBtn').addEventListener('click', function() { decide(true); });
        $('denyBtn').addEventListener('click', function() { decide(false); });

        function restart() { currentCode = ''; input.value = ''; hideError(); show('stepCode'); input.focus(); }
        $('anotherBtn').addEventListener('click', restart);
        $('retryBtn').addEventListener('click', restart);
        $('switchAccount').addEventListener('click', function(e) { e.preventDefault(); signOutLocal(); toLogin(); });

        // Must be signed in on this phone/computer first
        if (!localStorage.getItem('access_token') && !localStorage.getItem('refresh_token')) { toLogin(); return; }
        $('accountLine').textContent = 'Signed in as ' + accountLabel();
        show('stepCode');
        input.value = pretty(input.value);
        if (clean(input.value).length === 8) { $('codeForm').requestSubmit(); } else { input.focus(); }
    })();
    </script>
</body>
</html>
