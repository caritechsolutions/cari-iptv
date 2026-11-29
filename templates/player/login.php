<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <meta name="theme-color" content="#06060e">
    <title>Sign In - <?= htmlspecialchars($siteName) ?></title>
    <link rel="preconnect" href="https://fonts.googleapis.com">
    <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
    <link href="https://fonts.googleapis.com/css2?family=Inter:wght@300;400;500;600;700;800&display=swap" rel="stylesheet">
    <link rel="stylesheet" href="/assets/fonts/lucide/lucide.css">
    <link rel="stylesheet" href="/assets/css/player.css">
</head>
<body>
    <div class="login-page">
        <div class="login-bg"></div>
        <div class="login-container">
            <div class="login-card">
                <div class="login-header">
                    <div class="login-logo">
                        <?php if (!empty($siteLogo)): ?>
                            <img src="<?= htmlspecialchars($siteLogo) ?>" alt="<?= htmlspecialchars($siteName) ?>" class="login-logo-img">
                        <?php else: ?>
                            <div class="login-logo-icon"><?= strtoupper(substr($siteName, 0, 1)) ?></div>
                        <?php endif; ?>
                        <span class="login-logo-text"><?= htmlspecialchars($siteName) ?></span>
                    </div>
                    <h1 class="login-title">Welcome back</h1>
                    <p class="login-subtitle">Sign in to continue watching</p>
                </div>

                <div id="loginError" class="login-error"></div>
                <div id="loginSuccess" class="login-success"></div>

                <div id="verificationNotice" style="display: none;">
                    <div class="login-error visible" style="display: block;">
                        <span id="verificationMsg"></span>
                        <br><br>
                        <button type="button" class="resend-link" id="resendBtn">Resend verification email</button>
                        <span id="resendStatus" style="display: none; margin-left: 0.5rem;"></span>
                    </div>
                </div>

                <form id="loginForm" class="login-form" novalidate>
                    <div class="form-group">
                        <label class="form-label" for="identity">Username or Email</label>
                        <input type="text" id="identity" name="identity" class="form-input"
                               placeholder="Enter your username or email" autocomplete="username" required autofocus>
                    </div>

                    <div class="form-group">
                        <label class="form-label" for="password">Password</label>
                        <div class="input-group">
                            <input type="password" id="password" name="password" class="form-input"
                                   placeholder="Enter your password" autocomplete="current-password" required>
                            <button type="button" class="input-toggle" id="togglePassword" tabindex="-1">
                                <i class="lucide-eye"></i>
                            </button>
                        </div>
                    </div>

                    <div class="form-options">
                        <label class="form-checkbox">
                            <input type="checkbox" id="remember" name="remember">
                            Remember me
                        </label>
                        <a href="/forgot-password" class="form-link">Forgot password?</a>
                    </div>

                    <button type="submit" class="login-btn" id="loginBtn">
                        Sign In
                    </button>
                </form>

                <?php include __DIR__ . '/_social_signin.php'; ?>

                <div class="login-footer">
                    Don't have an account? <a href="/register" class="form-link">Register</a>
                </div>
            </div>
        </div>
    </div>

    <script>
    (function() {
        const API_BASE = '/api/v1';
        const form = document.getElementById('loginForm');
        const btn = document.getElementById('loginBtn');
        const errorEl = document.getElementById('loginError');
        const successEl = document.getElementById('loginSuccess');
        const togglePw = document.getElementById('togglePassword');
        const pwInput = document.getElementById('password');
        let unverifiedEmail = null;

        // Toggle password visibility
        togglePw.addEventListener('click', function() {
            const isPassword = pwInput.type === 'password';
            pwInput.type = isPassword ? 'text' : 'password';
            this.querySelector('i').className = isPassword ? 'lucide-eye-off' : 'lucide-eye';
        });

        // Handle form submit
        form.addEventListener('submit', async function(e) {
            e.preventDefault();

            const identity = document.getElementById('identity').value.trim();
            const password = pwInput.value;

            if (!identity || !password) {
                showError('Please enter your username and password');
                return;
            }

            btn.disabled = true;
            btn.innerHTML = '<span class="login-spinner"></span> Signing in...';
            hideError();
            hideSuccess();
            hideVerificationNotice();

            try {
                const res = await fetch(API_BASE + '/auth/login', {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({
                        identity: identity,
                        password: password,
                        device_type: 'web',
                    }),
                });

                const data = await res.json();

                if (!res.ok || data.error) {
                    // Check if it's a verification error
                    if (data.error?.needs_verification) {
                        unverifiedEmail = data.error.email;
                        showVerificationNotice(data.error.message);
                    } else {
                        showError(data.error?.message || 'Invalid username or password');
                    }
                    btn.disabled = false;
                    btn.textContent = 'Sign In';
                    return;
                }

                // Store tokens
                const tokenData = data.data;
                localStorage.setItem('access_token', tokenData.access_token);
                localStorage.setItem('refresh_token', tokenData.refresh_token);
                localStorage.setItem('token_expires', Date.now() + (tokenData.expires_in * 1000));
                localStorage.setItem('user', JSON.stringify(tokenData.user));

                if (document.getElementById('remember').checked) {
                    localStorage.setItem('remember', '1');
                }

                // Redirect to app
                window.location.href = (function(){var n=new URLSearchParams(location.search).get('next')||sessionStorage.getItem('login_next')||'';return (/^\/(?!\/)[\w\-\/?=&%.]*$/.test(n))?n:'/';})();
            } catch (err) {
                showError('Connection error. Please try again.');
                btn.disabled = false;
                btn.textContent = 'Sign In';
            }
        });

        // Resend verification email
        document.getElementById('resendBtn').addEventListener('click', async function() {
            if (!unverifiedEmail) return;

            const resendBtn = this;
            const statusEl = document.getElementById('resendStatus');

            resendBtn.disabled = true;
            resendBtn.textContent = 'Sending...';

            try {
                const res = await fetch(API_BASE + '/auth/resend-verification', {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ email: unverifiedEmail }),
                });

                const data = await res.json();

                resendBtn.textContent = 'Sent!';
                statusEl.textContent = 'Check your inbox.';
                statusEl.style.display = 'inline';
                statusEl.style.color = '#86efac';

                // Re-enable after 30 seconds
                setTimeout(function() {
                    resendBtn.disabled = false;
                    resendBtn.textContent = 'Resend verification email';
                    statusEl.style.display = 'none';
                }, 30000);
            } catch (err) {
                resendBtn.disabled = false;
                resendBtn.textContent = 'Resend verification email';
                statusEl.textContent = 'Failed to send.';
                statusEl.style.display = 'inline';
                statusEl.style.color = '#fca5a5';
            }
        });

        function showError(msg) {
            errorEl.textContent = msg;
            errorEl.classList.add('visible');
        }

        function hideError() {
            errorEl.classList.remove('visible');
        }

        function showSuccess(msg) {
            successEl.textContent = msg;
            successEl.classList.add('visible');
        }

        function hideSuccess() {
            successEl.classList.remove('visible');
        }

        function showVerificationNotice(msg) {
            hideError();
            document.getElementById('verificationMsg').textContent = msg;
            document.getElementById('verificationNotice').style.display = 'block';
        }

        function hideVerificationNotice() {
            document.getElementById('verificationNotice').style.display = 'none';
        }

        // Remember where to return to (e.g. /link?code=… from a TV) across provider redirects
        (function(){var n=new URLSearchParams(location.search).get('next');if(n){sessionStorage.setItem('login_next',n);}else{sessionStorage.removeItem('login_next');}})();

        // If already authenticated, redirect to app
        if (localStorage.getItem('access_token')) {
            window.location.href = (function(){var n=new URLSearchParams(location.search).get('next')||sessionStorage.getItem('login_next')||'';return (/^\/(?!\/)[\w\-\/?=&%.]*$/.test(n))?n:'/';})();
        }
    })();
    </script>
</body>
</html>
