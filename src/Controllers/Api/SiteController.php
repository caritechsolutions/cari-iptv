<?php
/**
 * CARI-IPTV Site API Controller
 * Read-only endpoints for site boxes (authenticated by X-Site-Key, not a subscriber login).
 * Used by the ATSC PSIP generator to build on-TV guides.
 */

namespace CariIPTV\Controllers\Api;

use CariIPTV\Core\Database;

class SiteController extends BaseApiController
{
    private Database $db;

    public function __construct()
    {
        $this->db = Database::getInstance();
    }

    /**
     * GET /api/v1/site/channels
     * Active channels, for picking which channel's guide feeds an RF programme.
     */
    public function channels(): void
    {
        $rows = $this->db->fetchAll(
            "SELECT c.id, c.name, c.channel_number,
                    (SELECT COUNT(*) FROM epg_programs p
                      WHERE p.channel_id = c.id AND p.end_time > UTC_TIMESTAMP()) AS upcoming_programmes
             FROM channels c
             WHERE c.is_active = 1
             ORDER BY c.name ASC"
        );
        foreach ($rows as &$r) {
            $r['id'] = (int) $r['id'];
            $r['channel_number'] = $r['channel_number'] !== null ? (int) $r['channel_number'] : null;
            $r['upcoming_programmes'] = (int) $r['upcoming_programmes'];
        }
        unset($r);
        header('Cache-Control: no-store');
        $this->ok($rows, ['total' => count($rows)]);
    }

    /**
     * GET /api/v1/site/epg?channels=5,12,40&hours=30
     * Programmes from 3 hours ago to `hours` ahead for the listed channels.
     * Times are Unix seconds (UTC); stored EPG times are UTC.
     */
    public function epg(): void
    {
        $ids = array_values(array_unique(array_filter(
            array_map('intval', explode(',', (string) $this->query('channels', ''))),
            fn($id) => $id > 0
        )));
        if (!$ids) {
            $this->error('channels parameter is required, e.g. channels=5,12', 400);
            return;
        }
        if (count($ids) > 200) {
            $this->error('Too many channels (maximum 200)', 400);
            return;
        }
        $hours = max(3, min((int) $this->query('hours', 30), 100));

        $in = implode(',', array_fill(0, count($ids), '?'));
        $rows = $this->db->fetchAll(
            "SELECT p.channel_id, p.title, p.description, p.start_time, p.end_time
             FROM epg_programs p
             WHERE p.channel_id IN ({$in})
               AND p.end_time > DATE_SUB(UTC_TIMESTAMP(), INTERVAL 3 HOUR)
               AND p.start_time < DATE_ADD(UTC_TIMESTAMP(), INTERVAL {$hours} HOUR)
             ORDER BY p.channel_id ASC, p.start_time ASC",
            $ids
        );

        $out = [];
        foreach ($rows as $r) {
            $start = strtotime($r['start_time'] . ' UTC');
            $end = strtotime($r['end_time'] . ' UTC');
            if ($start === false || $end === false || $end <= $start) {
                continue;
            }
            $out[] = [
                'channel_id' => (int) $r['channel_id'],
                'start' => $start,
                'duration' => $end - $start,
                'title' => (string) $r['title'],
                'description' => (string) ($r['description'] ?? ''),
            ];
        }
        header('Cache-Control: no-store');
        $this->ok($out, ['total' => count($out), 'hours' => $hours, 'timezone' => 'UTC']);
    }
}
