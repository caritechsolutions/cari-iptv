<?php
/**
 * CARI-IPTV API: the edges report here
 */

namespace CariIPTV\Controllers\Api;

use CariIPTV\Services\EdgeService;

class EdgeController extends BaseApiController
{
    /**
     * POST /api/v1/edge/report      Authorization: Bearer EDGE_ID:SECRET
     * An edge says how it is doing and is told what it needs: signing keys, cancelled
     * sessions, where to fetch from, and the certificate when it has changed.
     */
    public function report(): void
    {
        $header = $_SERVER['HTTP_AUTHORIZATION'] ?? '';
        $body = json_decode((string) file_get_contents('php://input'), true);
        $reply = (str_starts_with($header, 'Bearer ') && is_array($body))
            ? (new EdgeService())->report(substr($header, 7), $body)
            : null;
        header('Cache-Control: no-store');
        if ($reply === null) {
            $this->error('Unknown edge or wrong secret.', 401, 'UNAUTHORIZED');
            return;
        }
        $this->json($reply, 200);
    }
}
