<?php
/**
 * CARI-IPTV Subscriber Auth API Controller
 * Handles login, token refresh, logout, and profile
 */

namespace CariIPTV\Controllers\Api;

use CariIPTV\Services\SubscriberAuthService;

class AuthController extends BaseApiController
{
    private SubscriberAuthService $auth;

    public function __construct()
    {
        $this->auth = new SubscriberAuthService();
    }

    /**
     * POST /api/v1/auth/register
     * Body: { first_name, last_name, email, password, password_confirm, phone?, country?, birthday? }
     */
    public function register(): void
    {
        $input = $this->getJsonInput();

        $result = $this->auth->register([
            'first_name' => $input['first_name'] ?? '',
            'last_name' => $input['last_name'] ?? '',
            'email' => $input['email'] ?? '',
            'password' => $input['password'] ?? '',
            'password_confirm' => $input['password_confirm'] ?? '',
            'phone' => $input['phone'] ?? '',
            'country' => $input['country'] ?? '',
            'birthday' => $input['birthday'] ?? '',
        ]);

        if (!$result['success']) {
            $this->error($result['error'], 422, 'VALIDATION_ERROR');
            return;
        }

        $this->json([
            'data' => [
                'requires_verification' => true,
                'email_sent' => (bool) ($result['email_sent'] ?? false),
                'message' => $result['message'],
            ],
        ], 201);
    }

    /**
     * GET /api/v1/auth/verify-email/{token}
     */
    public function verifyEmail(string $token): void
    {
        $result = $this->auth->verifyEmail($token);

        if (!$result['success']) {
            $this->error($result['error'], 400, 'VERIFICATION_FAILED');
            return;
        }

        $this->json(['data' => ['message' => $result['message']]], 200);
    }

    /**
     * POST /api/v1/auth/resend-verification
     * Body: { email }
     */
    public function resendVerification(): void
    {
        $input = $this->getJsonInput();
        $email = trim($input['email'] ?? '');

        if (empty($email) || !filter_var($email, FILTER_VALIDATE_EMAIL)) {
            $this->error('A valid email address is required', 400, 'VALIDATION_ERROR');
            return;
        }

        $result = $this->auth->resendVerification($email);

        $this->json(['data' => ['message' => $result['message']]], 200);
    }

    /**
     * POST /api/v1/auth/login
     * Body: { identity, password, device_name?, device_type? }
     */
    public function login(): void
    {
        // a flood of sign-in attempts from one address is slowed down (generous: a hotel shares one address)
        $edgeCfg = (new \CariIPTV\Services\EdgeService())->config();
        $ip = \CariIPTV\Services\GeoService::clientIp($_SERVER, $edgeCfg['ip_source']);
        if ($edgeCfg['rate_login'] > 0 && $ip !== '' && \CariIPTV\Core\Cache::hit('login:' . $ip, 60) > $edgeCfg['rate_login']) {
            header('Retry-After: 30');
            $this->error('Too many sign-in attempts from this network. Please wait a moment and try again.', 429, 'RATE_LIMITED');
            return;
        }
        $input = $this->getJsonInput();

        $identity = trim($input['identity'] ?? '');
        $password = $input['password'] ?? '';

        if (empty($identity) || empty($password)) {
            $this->error('Username/email and password are required', 400, 'VALIDATION_ERROR');
            return;
        }

        $result = $this->auth->login($identity, $password, [
            'device_name' => $input['device_name'] ?? null,
            'device_type' => $input['device_type'] ?? 'web',
        ]);

        if (!$result['success']) {
            $code = !empty($result['needs_verification']) ? 'EMAIL_NOT_VERIFIED' : 'AUTH_FAILED';
            $response = ['error' => ['message' => $result['error'], 'code' => $code]];
            if (!empty($result['needs_verification'])) {
                $response['error']['needs_verification'] = true;
                $response['error']['email'] = $result['email'];
            }
            $this->json($response, 401);
            return;
        }

        header('Cache-Control: no-store');
        $this->json([
            'data' => [
                'access_token' => $result['access_token'],
                'refresh_token' => $result['refresh_token'],
                'expires_in' => $result['expires_in'],
                'token_type' => $result['token_type'],
                'user' => $result['user'],
            ],
        ], 200);
    }

    /**
     * GET /api/v1/auth/providers — which sign-in buttons to show (public,
     * the app reads it before anyone is signed in)
     */
    public function providers(): void
    {
        header('Cache-Control: public, max-age=300');
        $this->json(['data' => (new \CariIPTV\Services\SocialAuthService($this->auth))->publicConfig()], 200);
    }

    /**
     * POST /api/v1/auth/social
     * Body: { provider: google|apple, id_token, authorization_code?, first_name?, last_name?, device_name?, device_type? }
     * Verifies the provider token server-side and returns the same session as /auth/login.
     */
    public function social(): void
    {
        $input = $this->getJsonInput();
        $provider = strtolower(trim($input['provider'] ?? ''));
        $idToken = trim($input['id_token'] ?? '');

        if (!in_array($provider, ['google', 'apple'], true) || $idToken === '') {
            $this->error('provider (google|apple) and id_token are required', 400, 'VALIDATION_ERROR');
            return;
        }

        $social = new \CariIPTV\Services\SocialAuthService($this->auth);
        $result = $social->signIn($provider, $idToken, [
            'authorization_code' => $input['authorization_code'] ?? null,
            'first_name' => $input['first_name'] ?? null,
            'last_name' => $input['last_name'] ?? null,
        ], [
            'device_name' => $input['device_name'] ?? null,
            'device_type' => $input['device_type'] ?? 'web',
        ]);

        if (!$result['success']) {
            $code = $result['code'] ?? 'AUTH_FAILED';
            $this->error($result['error'], $code === 'ACCOUNT_INACTIVE' ? 403 : 401, $code);
            return;
        }

        header('Cache-Control: no-store');
        $this->json([
            'data' => [
                'access_token' => $result['access_token'],
                'refresh_token' => $result['refresh_token'],
                'expires_in' => $result['expires_in'],
                'token_type' => $result['token_type'],
                'user' => $result['user'],
            ],
        ], 200);
    }

    // =========================================================================
    // DEVICE LINKING (TV / Roku / set-top sign-in with a code)
    // =========================================================================

    /**
     * POST /api/v1/auth/device/start   (public — called by the TV)
     * Body: { device_name?, device_type? }
     * Returns the code to show on screen and the secret to poll with.
     */
    public function deviceStart(): void
    {
        $input = $this->getJsonInput();
        $link = new \CariIPTV\Services\DeviceLinkService($this->auth);
        $data = $link->start([
            'device_name' => $input['device_name'] ?? null,
            'device_type' => $input['device_type'] ?? 'tv',
        ]);
        $site = $this->auth->siteUrl();
        $data['verification_url'] = $site . '/link';
        $data['verification_url_complete'] = $site . '/link?code=' . $data['user_code'];

        header('Cache-Control: no-store');
        $this->json(['data' => $data], 200);
    }

    /**
     * POST /api/v1/auth/device/poll   (public — called by the TV every `interval` seconds)
     * Body: { device_code }
     * 200 + session once approved; otherwise 400 with code AUTHORIZATION_PENDING,
     * SLOW_DOWN, ACCESS_DENIED, EXPIRED_TOKEN or INVALID_CODE.
     */
    public function devicePoll(): void
    {
        $input = $this->getJsonInput();
        $deviceCode = trim((string) ($input['device_code'] ?? ''));
        if ($deviceCode === '') {
            $this->error('device_code is required', 400, 'VALIDATION_ERROR');
            return;
        }

        $result = (new \CariIPTV\Services\DeviceLinkService($this->auth))->poll($deviceCode);
        header('Cache-Control: no-store');
        switch ($result['status']) {
            case 'approved':
                $s = $result['session'];
                $this->json(['data' => [
                    'access_token' => $s['access_token'],
                    'refresh_token' => $s['refresh_token'],
                    'expires_in' => $s['expires_in'],
                    'token_type' => $s['token_type'],
                    'user' => $s['user'],
                ]], 200);
                return;
            case 'pending':
                $this->error('Waiting for the code to be entered', 400, 'AUTHORIZATION_PENDING');
                return;
            case 'slow_down':
                $this->error('Polling too quickly', 400, 'SLOW_DOWN');
                return;
            case 'denied':
                $this->error('Sign-in was declined', 400, 'ACCESS_DENIED');
                return;
            case 'expired':
                $this->error('The code has expired', 400, 'EXPIRED_TOKEN');
                return;
            default:
                $this->error('Unknown device code', 400, 'INVALID_CODE');
        }
    }

    /**
     * POST /api/v1/auth/device/lookup   (signed-in viewer)
     * Body: { user_code } → which device is asking, so the viewer can confirm
     */
    public function deviceLookup(): void
    {
        $this->deviceDecision(null);
    }

    /**
     * POST /api/v1/auth/device/approve   (signed-in viewer)
     * Body: { user_code, allow?: bool (default true) }
     */
    public function deviceApprove(): void
    {
        $input = $this->getJsonInput();
        $this->deviceDecision(!array_key_exists('allow', $input) || !empty($input['allow']), $input);
    }

    private function deviceDecision(?bool $allow, ?array $input = null): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }
        $input ??= $this->getJsonInput();
        $userCode = trim((string) ($input['user_code'] ?? ''));
        if ($userCode === '') {
            $this->error('user_code is required', 400, 'VALIDATION_ERROR');
            return;
        }

        $link = new \CariIPTV\Services\DeviceLinkService($this->auth);
        $result = $allow === null ? $link->lookup($subscriberId, $userCode) : $link->approve($subscriberId, $userCode, $allow);
        header('Cache-Control: no-store');
        if (!$result['success']) {
            $this->error($result['error'], $result['code'] === 'TOO_MANY_ATTEMPTS' ? 429 : 404, $result['code']);
            return;
        }
        unset($result['success']);
        $this->json(['data' => $result], 200);
    }

    /**
     * POST /api/v1/auth/refresh
     * Body: { refresh_token }
     */
    public function refresh(): void
    {
        $input = $this->getJsonInput();
        $refreshToken = $input['refresh_token'] ?? '';

        if (empty($refreshToken)) {
            $this->error('Refresh token is required', 400, 'VALIDATION_ERROR');
            return;
        }

        $result = $this->auth->refresh($refreshToken);

        if (!$result['success']) {
            $this->error($result['error'], 401, 'TOKEN_EXPIRED');
            return;
        }

        header('Cache-Control: no-store');
        $this->json([
            'data' => [
                'access_token' => $result['access_token'],
                'expires_in' => $result['expires_in'],
                'token_type' => $result['token_type'],
            ],
        ], 200);
    }

    /**
     * POST /api/v1/auth/logout
     * Body: { refresh_token }
     */
    public function logout(): void
    {
        $input = $this->getJsonInput();
        $refreshToken = $input['refresh_token'] ?? '';

        if (!empty($refreshToken)) {
            $this->auth->logout($refreshToken);
        }

        $this->json(['data' => ['message' => 'Logged out']], 200);
    }

    /**
     * GET /api/v1/auth/me
     * Requires: Authorization: Bearer {access_token}
     */
    public function me(): void
    {
        $subscriberId = $this->auth->validateRequest();

        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $profile = $this->auth->getProfile($subscriberId);

        if (!$profile) {
            $this->error('Account not found or inactive', 403, 'ACCOUNT_INACTIVE');
            return;
        }

        $this->json(['data' => $profile], 200);
    }

    // =========================================================================
    // WATCH HISTORY & WATCHLIST
    // =========================================================================

    /**
     * POST /api/v1/auth/watch-progress
     * Body: { content_type, content_id, progress, duration }
     */
    public function updateWatchProgress(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $input = $this->getJsonInput();
        $this->auth->updateWatchProgress(
            $subscriberId,
            $input['content_type'] ?? 'movie',
            (int) ($input['content_id'] ?? 0),
            (int) ($input['progress'] ?? 0),
            (int) ($input['duration'] ?? 0)
        );

        $this->json(['data' => ['saved' => true]], 200);
    }

    /**
     * GET /api/v1/auth/watch-progress?content_type=movie&content_id=123
     * Returns progress for a single content item
     */
    public function getWatchProgress(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $contentType = $_GET['content_type'] ?? 'movie';
        $contentId = (int) ($_GET['content_id'] ?? 0);

        if ($contentId <= 0) {
            $this->error('content_id is required', 400, 'VALIDATION_ERROR');
            return;
        }

        $progress = $this->auth->getWatchProgress($subscriberId, $contentType, $contentId);
        $this->json(['data' => $progress], 200);
    }

    /**
     * GET /api/v1/auth/watch-progress/batch?content_type=episode&ids=1,2,3
     * Returns progress for multiple content items
     */
    public function getBatchWatchProgress(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $contentType = $_GET['content_type'] ?? 'episode';
        $idsStr = $_GET['ids'] ?? '';

        if (empty($idsStr)) {
            $this->json(['data' => []], 200);
            return;
        }

        $ids = array_filter(array_map('intval', explode(',', $idsStr)), fn($id) => $id > 0);
        if (empty($ids)) {
            $this->json(['data' => []], 200);
            return;
        }

        // Limit to 100 IDs per request
        $ids = array_slice($ids, 0, 100);

        $progress = $this->auth->getBatchWatchProgress($subscriberId, $contentType, $ids);
        $this->json(['data' => $progress], 200);
    }

    /**
     * GET /api/v1/auth/continue-watching
     */
    public function continueWatching(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $filterType = $_GET['type'] ?? null;
        if ($filterType && !in_array($filterType, ['movie', 'series'], true)) {
            $filterType = null;
        }

        $items = $this->auth->getContinueWatching($subscriberId, 20, $filterType);
        $this->json(['data' => $items], 200);
    }

    /**
     * POST /api/v1/auth/watchlist/toggle
     * Body: { content_type, content_id }
     */
    public function toggleWatchlist(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $input = $this->getJsonInput();
        $added = $this->auth->toggleWatchlist(
            $subscriberId,
            $input['content_type'] ?? 'movie',
            (int) ($input['content_id'] ?? 0)
        );

        $this->json(['data' => ['in_watchlist' => $added]], 200);
    }

    /**
     * GET /api/v1/auth/watchlist
     */
    public function getWatchlist(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $items = $this->auth->getWatchlist($subscriberId);
        $this->json(['data' => $items], 200);
    }

    // =========================================================================
    // SUBSCRIPTIONS
    // =========================================================================

    /**
     * POST /api/v1/auth/subscribe
     * Body: { package_id }
     * Subscribe the authenticated user to a package (free or trial)
     */
    public function subscribe(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $input = $this->getJsonInput();
        $packageId = (int) ($input['package_id'] ?? 0);

        if ($packageId <= 0) {
            $this->error('Package ID is required', 400, 'VALIDATION_ERROR');
            return;
        }

        $result = $this->auth->subscribe($subscriberId, $packageId);

        if (!$result['success']) {
            $status = !empty($result['requires_payment']) ? 402 : 422;
            $code = !empty($result['requires_payment']) ? 'PAYMENT_REQUIRED' : 'SUBSCRIPTION_ERROR';
            $this->error($result['error'], $status, $code);
            return;
        }

        $this->json(['data' => $result], 200);
    }

    /**
     * POST /api/v1/auth/unsubscribe
     * Body: { package_id }
     * Cancel the authenticated user's subscription to a package
     */
    public function unsubscribe(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $input = $this->getJsonInput();
        $packageId = (int) ($input['package_id'] ?? 0);

        if ($packageId <= 0) {
            $this->error('Package ID is required', 400, 'VALIDATION_ERROR');
            return;
        }

        $result = $this->auth->unsubscribe($subscriberId, $packageId);

        if (!$result['success']) {
            $this->error($result['error'], 422, 'SUBSCRIPTION_ERROR');
            return;
        }

        $this->json(['data' => $result], 200);
    }

    /**
     * POST /api/v1/auth/update-profile
     * Body: { adult_enabled?, parental_pin? }
     */
    public function updateProfile(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $input = $this->getJsonInput();
        $data = [];

        if (array_key_exists('adult_enabled', $input)) {
            $data['adult_enabled'] = (bool) $input['adult_enabled'];
        }
        if (array_key_exists('parental_pin', $input)) {
            $data['parental_pin'] = $input['parental_pin'];
        }

        $result = $this->auth->updateProfile($subscriberId, $data);

        if (!$result['success']) {
            $this->error($result['error'], 422, 'VALIDATION_ERROR');
            return;
        }

        $this->json(['data' => $result], 200);
    }

    // =========================================================================
    // ENTITLEMENTS
    // =========================================================================

    /**
     * GET /api/v1/auth/entitlements
     * Returns the subscriber's entitled content based on their active packages
     */
    public function entitlements(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $service = new \CariIPTV\Services\ContentApiService();
        $data = $service->getSubscriberEntitlements($subscriberId);

        // Also get subscriber's adult_enabled status
        $profile = $this->auth->getProfile($subscriberId);
        $data['adult_enabled'] = (bool) ($profile['adult_enabled'] ?? false);

        $this->json(['data' => $data], 200);
    }

    // =========================================================================
    // CONTENT RATINGS
    // =========================================================================

    /**
     * POST /api/v1/auth/rate
     * Body: { content_type, content_id, rating }
     */
    public function rateContent(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $input = $this->getJsonInput();
        $contentType = $input['content_type'] ?? '';
        $contentId = (int) ($input['content_id'] ?? 0);
        $rating = (int) ($input['rating'] ?? 0);

        if ($contentId <= 0) {
            $this->error('content_id is required', 400, 'VALIDATION_ERROR');
            return;
        }

        $result = $this->auth->rateContent($subscriberId, $contentType, $contentId, $rating);

        if (!$result['success']) {
            $this->error($result['error'], 422, 'VALIDATION_ERROR');
            return;
        }

        $this->json(['data' => $result['data']], 200);
    }

    /**
     * GET /api/v1/auth/rating?content_type=movie&content_id=123
     * Returns the user's rating and community stats for a content item
     */
    public function getRating(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $contentType = $_GET['content_type'] ?? 'movie';
        $contentId = (int) ($_GET['content_id'] ?? 0);

        if ($contentId <= 0) {
            $this->error('content_id is required', 400, 'VALIDATION_ERROR');
            return;
        }

        $stats = $this->auth->getContentRating($contentType, $contentId);
        $stats['user_rating'] = $this->auth->getSubscriberRating($subscriberId, $contentType, $contentId);

        $this->json(['data' => $stats], 200);
    }

    // =========================================================================
    // PASSWORD RESET
    // =========================================================================

    /**
     * POST /api/v1/auth/forgot-password
     * Body: { email }
     * Always returns 200 (no email enumeration). Sends a time-limited, single-use link.
     */
    public function forgotPassword(): void
    {
        $input = $this->getJsonInput();
        $email = trim($input['email'] ?? '');

        if (empty($email) || !filter_var($email, FILTER_VALIDATE_EMAIL)) {
            $this->error('A valid email address is required', 400, 'VALIDATION_ERROR');
            return;
        }

        $result = $this->auth->requestPasswordReset($email);

        header('Cache-Control: no-store');
        $this->json(['data' => ['message' => $result['message']]], 200);
    }

    /**
     * GET /api/v1/auth/reset-password/{token}
     * Checks whether a reset token is still valid (used by the reset web page / app deep link).
     */
    public function checkResetToken(string $token): void
    {
        header('Cache-Control: no-store');
        $this->json(['data' => ['valid' => $this->auth->isPasswordResetTokenValid($token)]], 200);
    }

    /**
     * POST /api/v1/auth/reset-password
     * Body: { token, password, password_confirm }
     */
    public function resetPassword(): void
    {
        $input = $this->getJsonInput();
        $token = trim($input['token'] ?? '');
        $password = $input['password'] ?? '';
        $confirm = $input['password_confirm'] ?? '';

        if (empty($token) || empty($password)) {
            $this->error('Token and password are required', 400, 'VALIDATION_ERROR');
            return;
        }

        $result = $this->auth->resetPassword($token, $password, $confirm);

        if (!$result['success']) {
            $code = ($result['code'] ?? '') === 'INVALID_TOKEN' ? 'INVALID_TOKEN' : 'VALIDATION_ERROR';
            $this->error($result['error'], $code === 'INVALID_TOKEN' ? 400 : 422, $code);
            return;
        }

        header('Cache-Control: no-store');
        $this->json(['data' => ['message' => $result['message']]], 200);
    }

    // =========================================================================
    // ACCOUNT DELETION
    // =========================================================================

    /**
     * POST /api/v1/auth/delete-account
     * Body: { password }
     * Requires Bearer token and password re-entry. See SubscriberAuthService::deleteAccount
     * for exactly what is deleted, anonymised and retained.
     */
    public function deleteAccount(): void
    {
        $subscriberId = $this->auth->validateRequest();
        if (!$subscriberId) {
            $this->error('Unauthorized', 401, 'UNAUTHORIZED');
            return;
        }

        $input = $this->getJsonInput();
        $password = $input['password'] ?? '';

        // Accounts created with Google / Apple have no password; the service
        // accepts the authenticated session as proof for those.
        $result = $this->auth->deleteAccount($subscriberId, (string) $password);

        if (!$result['success']) {
            $code = $result['code'] ?? 'DELETE_FAILED';
            $status = $code === 'AUTH_FAILED' ? 403 : ($code === 'NOT_FOUND' ? 404 : 500);
            $this->error($result['error'], $status, $code);
            return;
        }

        header('Cache-Control: no-store');
        $this->json(['data' => ['deleted' => true, 'message' => $result['message']]], 200);
    }

    // =========================================================================
    // HELPERS
    // =========================================================================

    private function getJsonInput(): array
    {
        $raw = file_get_contents('php://input');
        $data = json_decode($raw, true);
        return is_array($data) ? $data : [];
    }
}
