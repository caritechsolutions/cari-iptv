<?php
/**
 * CARI-IPTV Content API Controller
 * Public endpoints for channels, movies, series, categories, search
 */

namespace CariIPTV\Controllers\Api;

use CariIPTV\Services\ContentApiService;
use CariIPTV\Services\VodServerService;

class ContentController extends BaseApiController
{
    private ContentApiService $service;

    public function __construct()
    {
        $this->service = new ContentApiService();
    }

    // =========================================================================
    // MANIFEST
    // =========================================================================

    /**
     * GET /api/v1/manifest
     * Returns version hashes for all content types.
     * Player compares these with cached versions to determine what to refresh.
     */
    public function manifest(): void
    {
        $platform = $this->query('platform');
        // the same answer for every viewer: worked out once every few seconds, not once per request
        $ttl = (new \CariIPTV\Services\EdgeService())->config()['shared_cache'];
        $manifest = \CariIPTV\Core\Cache::remember('manifest:' . preg_replace('/[^a-z]/', '', strtolower((string) $platform)), $ttl,
            fn() => $this->service->getManifest($platform));

        // Short cache - players should check manifest frequently
        header('Cache-Control: public, max-age=30, stale-while-revalidate=60');

        $this->ok($manifest, [
            'api_version' => '1.0',
        ]);
    }

    // =========================================================================
    // CHANNELS
    // =========================================================================

    /**
     * GET /api/v1/channels
     * ?category_id=5&since=2025-01-01T00:00:00Z&limit=500&offset=0
     */
    public function channels(): void
    {
        $filters = $this->queryFilters([
            'category_id' => null,
            'since' => null,
            'limit' => 500,
            'offset' => 0,
        ]);

        $result = $this->service->getChannels($filters);
        $version = $this->service->getContentVersion('channels');

        $this->ok($result['items'], [
            'version' => $version,
            'total' => $result['total'],
            'limit' => $result['limit'],
            'offset' => $result['offset'],
        ]);
    }

    /**
     * GET /api/v1/channels/{id}
     */
    public function channel(string $id): void
    {
        $channel = $this->service->getChannel((int)$id);

        if (!$channel) {
            $this->notFound('Channel not found');
        }

        $this->ok($channel, [
            'version' => md5($channel['updated_at'] ?? ''),
        ]);
    }

    /**
     * Who is asking and from where, and whether they may watch this channel, film or series.
     * Stops the request with the reason when they may not. Returns [subscriber id, country, edge service].
     * $type is channel, movie or series (an episode is checked as its series).
     */
    private function gate(array $item, string $type = 'channel'): array
    {
        $uid = (int) ($_REQUEST['__subscriber_id'] ?? 0);
        $edge = new \CariIPTV\Services\EdgeService();
        $cfg = $edge->config();
        if ($cfg['rate_play'] > 0 && $uid > 0 && \CariIPTV\Core\Cache::hit('play:' . $uid, 60) > $cfg['rate_play']) {
            header('Retry-After: 30');
            $this->error('Too many requests. Please wait a moment and try again.', 429, 'RATE_LIMITED');
        }
        // the same rule the apps apply before offering Play, enforced here as well
        if ($cfg['enforce_entitlement'] && array_key_exists('is_free', $item) && !$item['is_free'] && $uid > 0) {
            $ent = $this->service->getSubscriberEntitlements($uid);
            $mine = $ent[$type === 'series' ? 'series' : $type . 's'] ?? [];
            $locked = empty($ent['has_subscription'])
                || (!empty($item['is_restricted']) && !in_array((int) $item['id'], $mine, true));
            if ($locked) {
                $this->error($type === 'channel' ? 'This channel is part of a subscription package.' : 'This title is part of a subscription package.', 403, 'NOT_ENTITLED');
            }
        }
        $cc = $edge->viewerCountry();
        if (!$edge->mayWatchHere($type, (int) $item['id'], $cc)) {
            $this->error('This is not available in your country.', 403, 'GEO_BLOCKED');
        }
        return [$uid, $cc, $edge];
    }

    /** The answer to a play request for a film or an episode: an edge with a token, or the stored address. */
    private function vodAnswer(string $kind, int $id, string $streamUrl, int $uid, string $cc, \CariIPTV\Services\EdgeService $edge): void
    {
        if (trim($streamUrl) === '') {
            $this->error('This title has no video yet.', 404, 'NO_STREAM');
        }
        $d = $edge->deliverVod($streamUrl, $uid, $cc);
        header('Cache-Control: no-store');
        $this->ok([
            'content_type' => $kind,
            'id' => $id,
            'url' => $d['url'] ?? $streamUrl,
            'fallback_urls' => $d['fallback_urls'] ?? [],
            'expires_in' => $d['expires_in'] ?? null,
            'via' => $d ? 'edge' : 'direct',
            'country' => $cc,
        ]);
    }

    /**
     * GET /api/v1/movies/{id}/play
     * The address to play a film from: an edge chosen for this viewer, with a token and
     * other edges to fall back on. A film that is not on one of our VOD servers (or when
     * no edge is up) answers with its stored address. Package and country are checked here.
     */
    public function moviePlay(string $id): void
    {
        $movie = $this->service->getMovie((int) $id);
        if (!$movie) {
            $this->notFound('Movie not found');
        }
        [$uid, $cc, $edge] = $this->gate($movie, 'movie');
        $this->vodAnswer('movie', (int) $movie['id'], (string) ($movie['stream_url'] ?? ''), $uid, $cc, $edge);
    }

    /**
     * GET /api/v1/episodes/{id}/play
     * As for a film. Package and country rules are those of the episode's series.
     */
    public function episodePlay(string $id): void
    {
        $episode = $this->service->getEpisode((int) $id);
        if (!$episode) {
            $this->notFound('Episode not found');
        }
        $series = $this->service->getSeriesDetail((int) $episode['series_id']);
        if (!$series) {
            $this->notFound('Episode not found');
        }
        [$uid, $cc, $edge] = $this->gate($series, 'series');
        $this->vodAnswer('episode', (int) $episode['id'], (string) ($episode['stream_url'] ?? ''), $uid, $cc, $edge);
    }

    /**
     * GET /api/v1/channels/{id}/play
     * The address to play a live channel from: an edge chosen for this viewer, with a
     * token, and one or two other edges to fall back on. Channels that are not on the
     * packager (or when no edge is up) answer with the channel's own address.
     */
    public function channelPlay(string $id): void
    {
        $channel = $this->service->getChannel((int) $id);
        if (!$channel) {
            $this->notFound('Channel not found');
        }
        [$uid, $cc, $edge] = $this->gate($channel);
        $d = $edge->deliver($channel, 'live/master.m3u8', $uid, $cc);
        header('Cache-Control: no-store');
        $this->ok([
            'channel_id' => (int) $channel['id'],
            'url' => $d['url'] ?? $channel['stream_url'],
            'fallback_urls' => $d['fallback_urls'] ?? [],
            'expires_in' => $d['expires_in'] ?? null,
            'via' => $d ? 'edge' : 'direct',
            'country' => $cc,
        ]);
    }

    /**
     * GET /api/v1/channels/{id}/timeshift?start=UNIX[&end=UNIX]
     * The address that plays a channel from a past moment: start-over (no end, or an
     * end still to come) or catch-up (an end that has passed).
     */
    public function channelTimeshift(string $id): void
    {
        $channel = $this->service->getChannel((int) $id);
        if (!$channel) {
            $this->notFound('Channel not found');
        }
        $start = (int) $this->query('start', 0);
        $endRaw = $this->query('end', null);
        $end = ($endRaw === null || $endRaw === '') ? null : (int) $endRaw;

        $r = ContentApiService::timeshiftAddress($channel, $start, $end, time());
        if (!$r['ok']) {
            $this->error($r['message'], $r['code'] === 'BAD_REQUEST' ? 400 : 404, $r['code']);
        }
        [$uid, $cc, $edge] = $this->gate($channel);
        $rel = $r['mode'] === 'catchup' ? $r['start'] . '-' . $r['end'] . '/master.m3u8' : 'from-' . $r['start'] . '/master.m3u8';
        $d = $edge->deliver($channel, $rel, $uid, $cc);
        $live = $edge->deliver($channel, 'live/master.m3u8', $uid, $cc);
        header('Cache-Control: no-store');
        $this->ok([
            'channel_id' => (int) $channel['id'],
            'channel_name' => $channel['name'],
            'mode' => $r['mode'],
            'start' => $r['start'],
            'end' => $r['end'],
            'url' => $d['url'] ?? $r['url'],
            'fallback_urls' => $d['fallback_urls'] ?? [],
            'expires_in' => $d['expires_in'] ?? null,
            'live_url' => $live['url'] ?? $channel['stream_url'],
        ]);
    }

    // =========================================================================
    // MOVIES
    // =========================================================================

    /**
     * GET /api/v1/movies
     * ?category_id=3&featured=1&genre=Action&year=2024&sort=latest&since=...&limit=50&offset=0
     */
    public function movies(): void
    {
        $filters = $this->queryFilters([
            'category_id' => null,
            'featured' => null,
            'genre' => null,
            'year' => null,
            'sort' => 'latest',
            'since' => null,
            'limit' => 50,
            'offset' => 0,
        ]);

        $result = $this->service->getMovies($filters);
        $version = $this->service->getContentVersion('movies');

        $this->ok($result['items'], [
            'version' => $version,
            'total' => $result['total'],
            'limit' => $result['limit'],
            'offset' => $result['offset'],
        ]);
    }

    /**
     * GET /api/v1/movies/featured
     */
    public function moviesFeatured(): void
    {
        $result = $this->service->getMovies(['featured' => true, 'limit' => 20]);

        $this->ok($result['items'], [
            'total' => $result['total'],
        ]);
    }

    /**
     * GET /api/v1/movies/{id}
     */
    public function movie(string $id): void
    {
        $movie = $this->service->getMovie((int)$id);

        if (!$movie) {
            $this->notFound('Movie not found');
        }

        $this->ok($movie, [
            'version' => md5($movie['updated_at'] ?? ''),
        ]);
    }

    // =========================================================================
    // SERIES
    // =========================================================================

    /**
     * GET /api/v1/series
     * ?category_id=3&featured=1&genre=Drama&sort=latest&since=...&limit=50&offset=0
     */
    public function seriesList(): void
    {
        $filters = $this->queryFilters([
            'category_id' => null,
            'featured' => null,
            'genre' => null,
            'sort' => 'latest',
            'since' => null,
            'limit' => 50,
            'offset' => 0,
        ]);

        $result = $this->service->getSeries($filters);
        $version = $this->service->getContentVersion('series');

        $this->ok($result['items'], [
            'version' => $version,
            'total' => $result['total'],
            'limit' => $result['limit'],
            'offset' => $result['offset'],
        ]);
    }

    /**
     * GET /api/v1/series/{id}
     */
    public function seriesDetail(string $id): void
    {
        $show = $this->service->getSeriesDetail((int)$id);

        if (!$show) {
            $this->notFound('Series not found');
        }

        $this->ok($show, [
            'version' => md5($show['updated_at'] ?? ''),
        ]);
    }

    /**
     * GET /api/v1/episodes/{id}
     */
    public function episode(string $id): void
    {
        $episode = $this->service->getEpisode((int)$id);

        if (!$episode) {
            $this->notFound('Episode not found');
        }

        $this->ok($episode);
    }

    // =========================================================================
    // DRM LICENSE PROXY
    // =========================================================================

    /**
     * GET /api/v1/drm/license
     * Proxies ClearKey license requests to the VOD server.
     * Player calls this instead of hitting the VOD server directly.
     * ?content_id=movie-123&server_id=1
     */
    public function drmLicense(): void
    {
        $contentId = $this->query('content_id');
        $serverId  = (int)$this->query('server_id', 0);

        if (empty($contentId) || !$serverId) {
            $this->error('content_id and server_id are required', 400);
        }

        try {
            $vodService = new VodServerService();
            $server = $vodService->getServer($serverId);
            if (!$server) {
                $this->error('VOD server not found', 404);
            }

            // Proxy to VOD server's ClearKey license endpoint
            $vodUrl = rtrim($server['url'], '/') . '/api/drm/license?content_id=' . urlencode($contentId);
            $ch = curl_init();
            curl_setopt_array($ch, [
                CURLOPT_URL            => $vodUrl,
                CURLOPT_RETURNTRANSFER => true,
                CURLOPT_TIMEOUT        => 10,
                CURLOPT_CONNECTTIMEOUT => 5,
                CURLOPT_HTTPHEADER     => [
                    'X-API-Key: ' . ($server['api_key'] ?? ''),
                    'Content-Type: application/json',
                ],
                CURLOPT_SSL_VERIFYPEER => false,
                CURLOPT_SSL_VERIFYHOST => 0,
            ]);

            // If this is a POST (EME standard sends POST with kids array),
            // forward the request body
            if ($_SERVER['REQUEST_METHOD'] === 'POST') {
                $body = file_get_contents('php://input');
                curl_setopt($ch, CURLOPT_POST, true);
                curl_setopt($ch, CURLOPT_POSTFIELDS, $body);
                // Change URL to license endpoint without content_id param
                $vodUrl = rtrim($server['url'], '/') . '/api/drm/license';
                curl_setopt($ch, CURLOPT_URL, $vodUrl);
            }

            $response = curl_exec($ch);
            $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
            $curlErr  = curl_error($ch);
            curl_close($ch);

            if ($response === false) {
                $this->error('VOD server unreachable: ' . $curlErr, 502);
            }

            // Forward the response directly (ClearKey license is JSON)
            http_response_code($httpCode ?: 200);
            header('Content-Type: application/json; charset=utf-8');
            header('Access-Control-Allow-Origin: *');
            header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
            header('Access-Control-Allow-Headers: Content-Type, Authorization');
            header('Cache-Control: no-cache');
            echo $response;
            exit;
        } catch (\Throwable $e) {
            error_log('DRM license proxy error: ' . $e->getMessage());
            $this->error('License request failed', 500);
        }
    }

    /**
     * GET /api/v1/drm/key/{content_id}
     * Proxies raw binary key requests from HLS #EXT-X-KEY tags.
     * The HLS playlist references this URL; the player fetches 16 raw bytes.
     * ?server_id=1  (optional — if not given, uses the default VOD server)
     */
    public function drmRawKey(string $contentId): void
    {
        $serverId = (int)$this->query('server_id', 0);

        if (empty($contentId)) {
            $this->error('content_id is required', 400);
        }
        // This address cannot ask who is calling (players fetch keys without signing in). Once every
        // app plays through the edges, which give each key under the viewer's token, it is closed.
        if ((new \CariIPTV\Services\EdgeService())->config()['keys_via_edges_only']) {
            $this->error('Keys are given by the edges.', 403, 'KEYS_VIA_EDGES');
        }

        try {
            $vodService = new VodServerService();

            // If no server_id provided, try to find it from the content_id
            if (!$serverId) {
                $server = $vodService->getDefaultServer();
                if ($server) $serverId = (int)$server['id'];
            }
            if (!$serverId) {
                $this->error('No VOD server available', 404);
            }

            $server = $vodService->getServer($serverId);
            if (!$server) {
                $this->error('VOD server not found', 404);
            }

            $vodUrl = rtrim($server['url'], '/') . '/api/drm/key/' . urlencode($contentId);
            $ch = curl_init();
            curl_setopt_array($ch, [
                CURLOPT_URL            => $vodUrl,
                CURLOPT_RETURNTRANSFER => true,
                CURLOPT_TIMEOUT        => 10,
                CURLOPT_CONNECTTIMEOUT => 5,
                CURLOPT_SSL_VERIFYPEER => false,
                CURLOPT_SSL_VERIFYHOST => 0,
            ]);

            $response = curl_exec($ch);
            $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
            $contentType = curl_getinfo($ch, CURLINFO_CONTENT_TYPE);
            curl_close($ch);

            if ($response === false) {
                $this->error('VOD server unreachable', 502);
            }

            // Forward the raw binary key response
            http_response_code($httpCode ?: 200);
            header('Content-Type: ' . ($contentType ?: 'application/octet-stream'));
            header('Access-Control-Allow-Origin: *');
            header('Access-Control-Allow-Methods: GET, OPTIONS');
            header('Cache-Control: no-cache');
            echo $response;
            exit;
        } catch (\Throwable $e) {
            error_log('DRM raw key proxy error: ' . $e->getMessage());
            $this->error('Key request failed', 500);
        }
    }

    // =========================================================================
    // CATEGORIES
    // =========================================================================

    /**
     * GET /api/v1/categories
     * ?type=live|vod|series&since=...
     */
    public function categories(): void
    {
        $filters = $this->queryFilters([
            'type' => null,
            'since' => null,
        ]);

        $categories = $this->service->getCategories($filters);
        $version = $this->service->getContentVersion('categories');

        $this->ok($categories, [
            'version' => $version,
            'total' => count($categories),
        ]);
    }

    // =========================================================================
    // SEARCH
    // =========================================================================

    /**
     * GET /api/v1/person/{tmdbPersonId}
     */
    public function person(string $tmdbPersonId): void
    {
        $person = $this->service->getPerson((int)$tmdbPersonId);

        if (!$person) {
            $this->notFound('Person not found');
        }

        $this->ok($person);
    }

    /**
     * GET /api/v1/search
     * ?q=batman&type=all|movie|series|channel&limit=20
     */
    public function search(): void
    {
        $query = trim($this->query('q', ''));

        if (strlen($query) < 2) {
            $this->error('Search query must be at least 2 characters', 400, 'QUERY_TOO_SHORT');
            return;
        }

        $filters = $this->queryFilters([
            'type' => 'all',
            'limit' => 20,
        ]);

        $results = $this->service->search($query, $filters);

        $this->ok($results, [
            'query' => $query,
            'total' => count($results),
        ]);
    }
}
