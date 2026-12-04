/**
 * CARI-IPTV API Client
 * Handles all API communication with JWT authentication
 */
const CariAPI = (function() {
    const BASE = '/api/v1';
    let _cacheBust = '';

    function getAccessToken() {
        return localStorage.getItem('access_token');
    }

    function getRefreshToken() {
        return localStorage.getItem('refresh_token');
    }

    function isTokenExpired() {
        const expires = parseInt(localStorage.getItem('token_expires') || '0', 10);
        return Date.now() >= expires - 30000; // refresh 30s before expiry
    }

    function getUser() {
        try {
            return JSON.parse(localStorage.getItem('user') || 'null');
        } catch { return null; }
    }

    function clearAuth() {
        localStorage.removeItem('access_token');
        localStorage.removeItem('refresh_token');
        localStorage.removeItem('token_expires');
        localStorage.removeItem('user');
    }

    function isAuthenticated() {
        return !!getAccessToken();
    }

    async function refreshToken() {
        const token = getRefreshToken();
        if (!token) return false;

        try {
            const res = await fetch(BASE + '/auth/refresh', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ refresh_token: token }),
            });

            if (!res.ok) {
                clearAuth();
                return false;
            }

            const data = await res.json();
            const d = data.data;
            localStorage.setItem('access_token', d.access_token);
            localStorage.setItem('token_expires', Date.now() + (d.expires_in * 1000));
            return true;
        } catch {
            return false;
        }
    }

    async function request(method, path, body) {
        // Auto-refresh token if expired
        if (isTokenExpired() && getRefreshToken()) {
            const ok = await refreshToken();
            if (!ok) {
                window.location.href = '/login';
                return null;
            }
        }

        const headers = {
            'Content-Type': 'application/json',
        };

        const token = getAccessToken();
        if (token) {
            headers['Authorization'] = 'Bearer ' + token;
        }

        const opts = { method, headers };
        if (body && method !== 'GET') {
            opts.body = JSON.stringify(body);
        }

        const res = await fetch(BASE + path, opts);

        // Handle 401 — try refresh once
        if (res.status === 401 && getRefreshToken()) {
            const ok = await refreshToken();
            if (ok) {
                headers['Authorization'] = 'Bearer ' + getAccessToken();
                const retry = await fetch(BASE + path, { method, headers, body: opts.body });
                if (retry.ok) return retry.json();
            }
            clearAuth();
            window.location.href = '/login';
            return null;
        }

        if (!res.ok) {
            const err = await res.json().catch(() => ({}));
            const e = new Error(err.error?.message || 'Request failed');
            e.code = err.error?.code || '';     // GEO_BLOCKED, NOT_ENTITLED, RATE_LIMITED ...
            e.status = res.status;
            throw e;
        }

        return res.json();
    }

    function get(path) {
        if (_cacheBust) {
            path += (path.includes('?') ? '&' : '?') + '_v=' + _cacheBust;
        }
        return request('GET', path);
    }
    function post(path, body) { return request('POST', path, body); }

    function bustAllCaches() {
        _cacheBust = String(Date.now());
    }
    function clearCacheBust() {
        _cacheBust = '';
    }

    async function logout() {
        const token = getRefreshToken();
        if (token) {
            try { await post('/auth/logout', { refresh_token: token }); } catch {}
        }
        clearAuth();
        window.location.href = '/login';
    }

    // ---- Content API helpers ----

    function getAppConfig() { return get('/app/config/web'); }
    function getLayout(layoutId) {
        const q = layoutId ? '?id=' + layoutId : '';
        return get('/app/layout/web' + q);
    }
    function getNavigation() { return get('/app/navigation/web'); }
    function getPages() { return get('/app/pages/web'); }
    function getManifest() {
        // Always bypass browser cache for manifest checks
        return request('GET', '/manifest?_t=' + Date.now());
    }

    function getChannels(params) {
        const q = params ? '?' + new URLSearchParams(params) : '';
        return get('/channels' + q);
    }

    function getChannel(id) { return get('/channels/' + id); }

    function getMovies(params) {
        const q = params ? '?' + new URLSearchParams(params) : '';
        return get('/movies' + q);
    }

    function getMovie(id) { return get('/movies/' + id); }

    function getSeries(params) {
        const q = params ? '?' + new URLSearchParams(params) : '';
        return get('/series' + q);
    }

    function getSeriesDetail(id) { return get('/series/' + id); }
    function getEpisode(id) { return get('/episodes/' + id); }

    function getCategories(params) {
        const q = params ? '?' + new URLSearchParams(params) : '';
        return get('/categories' + q);
    }

    function getPerson(tmdbPersonId) { return get('/person/' + tmdbPersonId); }

    function search(query, type) {
        return get('/search?q=' + encodeURIComponent(query) + (type ? '&type=' + type : ''));
    }

    function getEpg(channelId, pastHours) {
        if (channelId) return get('/epg/' + channelId);
        // pastHours: how far back the guide reaches, for replaying what has aired
        return get(pastHours ? '/epg?past_hours=' + encodeURIComponent(pastHours) : '/epg');
    }

    // Where a channel plays from a past moment: start-over (no end, or an end still to
    // come) or catch-up (an end that has passed). Times are UNIX seconds.
    function getTimeshift(channelId, start, end) {
        return get('/channels/' + channelId + '/timeshift?start=' + start + (end ? '&end=' + end : ''));
    }

    // Where to play a live channel from: an edge chosen for this viewer, with a token,
    // and other edges to fall back on. Ask each time Play is pressed.
    function getPlay(channelId) {
        return get('/channels/' + channelId + '/play');
    }

    // Where to play a movie or an episode from: as getPlay, for a title on a VOD server.
    function getVodPlay(type, id) {
        return get((type === 'episode' ? '/episodes/' : '/movies/') + id + '/play');
    }

    function getProgrammeInfo(title, description, channelId) {
        let url = '/epg/programme-info?title=' + encodeURIComponent(title);
        if (description) url += '&description=' + encodeURIComponent(description);
        if (channelId) url += '&channel_id=' + encodeURIComponent(channelId);
        return get(url);
    }

    // User actions
    function updateWatchProgress(contentType, contentId, progress, duration) {
        return post('/auth/watch-progress', { content_type: contentType, content_id: contentId, progress, duration });
    }

    function getWatchProgress(contentType, contentId) {
        return get('/auth/watch-progress?content_type=' + encodeURIComponent(contentType) + '&content_id=' + encodeURIComponent(contentId));
    }

    function getBatchWatchProgress(contentType, ids) {
        return get('/auth/watch-progress/batch?content_type=' + encodeURIComponent(contentType) + '&ids=' + encodeURIComponent(ids.join(',')));
    }

    function getContinueWatching(type) { return get('/auth/continue-watching' + (type ? '?type=' + encodeURIComponent(type) : '')); }
    function toggleWatchlist(contentType, contentId) { return post('/auth/watchlist/toggle', { content_type: contentType, content_id: contentId }); }
    function getWatchlist() { return get('/auth/watchlist'); }
    function getEntitlements() { return request('GET', '/auth/entitlements?_t=' + Date.now()); }
    function subscribeTo(packageId) { return post('/auth/subscribe', { package_id: packageId }); }
    function unsubscribeFrom(packageId) { return post('/auth/unsubscribe', { package_id: packageId }); }
    function updateProfile(data) { return post('/auth/update-profile', data); }

    // Ratings
    function rateContent(contentType, contentId, rating) {
        return post('/auth/rate', { content_type: contentType, content_id: contentId, rating: rating });
    }
    function getRating(contentType, contentId) {
        return get('/auth/rating?content_type=' + encodeURIComponent(contentType) + '&content_id=' + encodeURIComponent(contentId));
    }

    // Analytics
    function trackEvent(eventType, data) {
        return post('/analytics/event', Object.assign({ event_type: eventType }, data || {}));
    }
    function trackEventBatch(events, sessionId, platform) {
        return post('/analytics/batch', { events: events, session_id: sessionId, platform: platform });
    }
    function trackQoeBatch(events, sessionId, platform) {
        return post('/analytics/qoe', { events: events, session_id: sessionId, platform: platform });
    }
    function trackImpressions(impressions, sessionId, platform) {
        return post('/analytics/impressions', { impressions: impressions, session_id: sessionId, platform: platform });
    }
    function trackShare(contentType, contentId, shareMethod) {
        return post('/analytics/share', { content_type: contentType, content_id: contentId, share_method: shareMethod });
    }

    // Recommendations
    function getRecommendations(filterType) {
        var url = '/recommendations';
        if (filterType) url += '?type=' + encodeURIComponent(filterType);
        return get(url);
    }
    function getRecommendationProfile() {
        return get('/recommendations/profile');
    }

    return {
        isAuthenticated, getUser, clearAuth, logout, refreshToken,
        getAppConfig, getLayout, getNavigation, getPages, getManifest,
        getChannels, getChannel, getMovies, getMovie, getSeries, getSeriesDetail, getEpisode,
        getCategories, getPerson, search, getEpg, getTimeshift, getPlay, getVodPlay, getProgrammeInfo,
        updateWatchProgress, getWatchProgress, getBatchWatchProgress, getContinueWatching, toggleWatchlist, getWatchlist, getEntitlements,
        subscribeTo, unsubscribeFrom, updateProfile,
        rateContent, getRating,
        trackEvent, trackEventBatch, trackQoeBatch, trackImpressions, trackShare,
        getRecommendations, getRecommendationProfile,
        post,
        bustAllCaches, clearCacheBust,
    };
})();
