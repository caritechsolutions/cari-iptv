<?php

namespace CariIPTV\Controllers\Admin;

use CariIPTV\Core\Database;
use CariIPTV\Core\Response;
use CariIPTV\Core\Session;
use CariIPTV\Services\AdminAuthService;
use CariIPTV\Services\EdgeService;
use CariIPTV\Services\GeoService;
use CariIPTV\Services\GeoUpdater;

/**
 * Edges (the servers viewers fetch video from), geo-blocking and delivery settings.
 */
class EdgeController
{
    private const INSTALLER = 'https://raw.githubusercontent.com/caritechsolutions/Caricoder2/claude/caricoder3-stage2/cariedge/install.sh';

    private AdminAuthService $auth;
    private EdgeService $edges;

    public function __construct()
    {
        $this->auth = new AdminAuthService();
        $this->edges = new EdgeService();
    }

    /** Changes need an admin; anyone signed in may look. Answers and stops when the request is not allowed. */
    private function allowed(): bool
    {
        if (!Session::validateCsrf($_POST['_token'] ?? '')) {
            Response::json(['success' => false, 'message' => 'Invalid request. Reload the page and try again.']);
            return false;
        }
        if (!$this->auth->hasRole('admin')) {
            Response::json(['success' => false, 'message' => 'Only an admin can change this.']);
            return false;
        }
        return true;
    }

    private function countries(): array
    {
        $out = [];
        foreach (GeoService::countries() as $cc => $c) {
            $out[$cc] = $c[0];
        }
        asort($out);
        return $out;
    }

    private function baseUrl(): string
    {
        $https = (($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '') === 'https') || (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off');
        return ($https ? 'https' : 'http') . '://' . preg_replace('/[^A-Za-z0-9.:-]/', '', (string) ($_SERVER['HTTP_HOST'] ?? 'localhost'));
    }

    private function installCommand(array $edge, string $secret): string
    {
        $cmd = 'curl -fsSL "' . self::INSTALLER . '?$(date +%s)" | sudo bash -s -- --middleware ' . $this->baseUrl()
            . ' --id ' . (int) $edge['id'] . ' --secret ' . $secret . ' --port ' . (int) $edge['port']
            . ' --name ' . escapeshellarg(preg_replace('/[^A-Za-z0-9_-]+/', '-', $edge['name']));
        if (empty($edge['parent_id'])) {
            $cmd .= ' --origin http://PACKAGER_ADDRESS:8560';
        }
        return $cmd;
    }

    // ------------------------------------------------------------------ edges
    public function index(): void
    {
        Response::view('admin/edges/index', [
            'pageTitle' => 'Edges',
            'overview' => $this->edges->overview(),
            'countries' => $this->countries(),
            'cert' => $this->edges->certificateInfo(),
            'config' => $this->edges->config(),
            'user' => $this->auth->user(),
            'csrf' => Session::csrf(),
        ], 'admin');
    }

    /** The numbers behind the page, refreshed every few seconds. */
    public function data(): void
    {
        Response::json(['success' => true] + $this->edges->overview());
    }

    public function store(): void
    {
        if (!$this->allowed()) { return; }
        try {
            [$id, $secret] = $this->edges->create($_POST);
            $edge = $this->edges->find($id);
            Response::json(['success' => true, 'id' => $id, 'command' => $this->installCommand($edge, $secret), 'needs_origin' => empty($edge['parent_id'])]);
        } catch (\Throwable $e) {
            Response::json(['success' => false, 'message' => $e->getMessage()]);
        }
    }

    public function update(string $id): void
    {
        if (!$this->allowed()) { return; }
        try {
            $this->edges->update((int) $id, $_POST);
            Response::json(['success' => true]);
        } catch (\Throwable $e) {
            Response::json(['success' => false, 'message' => $e->getMessage()]);
        }
    }

    public function flag(string $id): void
    {
        if (!$this->allowed()) { return; }
        $this->edges->setFlag((int) $id, (string) ($_POST['flag'] ?? ''), !empty($_POST['on']));
        Response::json(['success' => true]);
    }

    /** A new secret (the old one stops working) and the install command that carries it. */
    public function secret(string $id): void
    {
        if (!$this->allowed()) { return; }
        $edge = $this->edges->find((int) $id);
        if (!$edge) {
            Response::json(['success' => false, 'message' => 'That edge no longer exists.']);
            return;
        }
        $secret = $this->edges->newSecret((int) $id);
        Response::json(['success' => true, 'command' => $this->installCommand($edge, $secret), 'secret' => $secret, 'needs_origin' => empty($edge['parent_id'])]);
    }

    public function delete(string $id): void
    {
        if (!$this->allowed()) { return; }
        $this->edges->delete((int) $id);
        Response::json(['success' => true]);
    }

    // ------------------------------------------------------------------ geo-blocking and delivery
    public function geo(): void
    {
        Response::view('admin/edges/geo', [
            'pageTitle' => 'Geo-blocking & Delivery',
            'config' => $this->edges->config(),
            'rules' => $this->edges->rules(),
            'vodServers' => $this->edges->vodServers(),
            'countries' => $this->countries(),
            'geoDb' => (new GeoService())->info(),
            'cert' => $this->edges->certificateInfo(),
            'keys' => array_map(fn($k) => ['kid' => $k['kid'], 'created' => $k['created'] ?? 0], $this->edges->keys()),
            'myIp' => GeoService::clientIp($_SERVER, $this->edges->config()['ip_source']),
            'myCountry' => $this->edges->viewerCountry(),
            'user' => $this->auth->user(),
            'csrf' => Session::csrf(),
        ], 'admin');
    }

    public function saveGeo(): void
    {
        if (!$this->allowed()) { return; }
        $in = $_POST;
        if (isset($in['token_hours'])) {
            $in['token_ttl'] = (string) (int) round(((float) $in['token_hours']) * 3600);
        }
        if (($in['geo_mode'] ?? 'off') !== 'off' && !EdgeService::codes((string) ($in['geo_countries'] ?? ''))) {
            Response::json(['success' => false, 'message' => 'Name at least one country, or choose "No restriction".']);
            return;
        }
        $this->edges->saveConfig($in);
        Response::json(['success' => true]);
    }

    public function saveRule(): void
    {
        if (!$this->allowed()) { return; }
        try {
            $this->edges->saveRule((string) ($_POST['content_type'] ?? ''), (int) ($_POST['content_id'] ?? 0), (string) ($_POST['mode'] ?? ''), (string) ($_POST['countries'] ?? ''));
            Response::json(['success' => true]);
        } catch (\Throwable $e) {
            Response::json(['success' => false, 'message' => $e->getMessage()]);
        }
    }

    public function deleteRule(string $id): void
    {
        if (!$this->allowed()) { return; }
        $this->edges->deleteRule((int) $id);
        Response::json(['success' => true]);
    }

    /** Titles to put a rule on: ?type=channel|movie|series&q=text */
    public function searchTitles(): void
    {
        $type = (string) ($_GET['type'] ?? '');
        $q = '%' . trim((string) ($_GET['q'] ?? '')) . '%';
        $db = Database::getInstance();
        $rows = match ($type) {
            'channel' => $db->fetchAll("SELECT id, name AS title FROM channels WHERE name LIKE ? ORDER BY name LIMIT 20", [$q]),
            'movie' => $db->fetchAll("SELECT id, title FROM movies WHERE title LIKE ? ORDER BY title LIMIT 20", [$q]),
            'series' => $db->fetchAll("SELECT id, title FROM series WHERE title LIKE ? ORDER BY title LIMIT 20", [$q]),
            default => [],
        };
        Response::json(['success' => true, 'items' => $rows]);
    }

    /** The country list: fetched from DB-IP, or built from an uploaded copy. */
    public function updateGeoDb(): void
    {
        if (!$this->allowed()) { return; }
        @set_time_limit(300);
        if (!empty($_FILES['file']['tmp_name']) && is_uploaded_file($_FILES['file']['tmp_name'])) {
            $name = strtolower((string) $_FILES['file']['name']);
            $to = sys_get_temp_dir() . '/cari-geo-' . bin2hex(random_bytes(6)) . (str_ends_with($name, '.gz') ? '.csv.gz' : '.csv');
            if (!move_uploaded_file($_FILES['file']['tmp_name'], $to)) {
                Response::json(['success' => false, 'message' => 'The upload could not be read.']);
                return;
            }
            $r = GeoUpdater::run($to);
            @unlink($to);
        } else {
            $r = GeoUpdater::run();
        }
        Response::json(['success' => $r['ok'], 'message' => $r['message'], 'info' => (new GeoService())->info()]);
    }

    /** Which country an address is taken to be in (for checking the set-up). */
    public function lookup(): void
    {
        $ip = trim((string) ($_GET['ip'] ?? ''));
        if (!filter_var($ip, FILTER_VALIDATE_IP)) {
            Response::json(['success' => false, 'message' => 'That is not an IP address.']);
            return;
        }
        $cc = (new GeoService())->country($ip);
        Response::json(['success' => true, 'country' => $cc, 'name' => GeoService::countryName($cc),
            'service_allowed' => EdgeService::geoAllowed($this->edges->config(), null, $cc)]);
    }

    public function rotateKey(): void
    {
        if (!$this->allowed()) { return; }
        $this->edges->rotateKey();
        Response::json(['success' => true]);
    }

    /** Stops every stream an account has open (they can press play again). By id or email. */
    public function cutOff(): void
    {
        if (!$this->allowed()) { return; }
        $who = trim((string) ($_POST['who'] ?? ''));
        $db = Database::getInstance();
        $row = ctype_digit($who)
            ? $db->fetch("SELECT id, email FROM subscribers WHERE id = ?", [(int) $who])
            : $db->fetch("SELECT id, email FROM subscribers WHERE email = ?", [$who]);
        if (!$row) {
            Response::json(['success' => false, 'message' => 'No subscriber with that id or email.']);
            return;
        }
        $this->edges->revokeUser((int) $row['id']);
        Response::json(['success' => true, 'message' => 'Streams of ' . $row['email'] . ' stop within about ten seconds.']);
    }
}
