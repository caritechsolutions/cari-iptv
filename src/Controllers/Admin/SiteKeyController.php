<?php
/**
 * CARI-IPTV Site Key Management Controller
 * Create, revoke and delete the per-site keys used by /api/v1/site/*.
 */

namespace CariIPTV\Controllers\Admin;

use CariIPTV\Core\Response;
use CariIPTV\Core\Session;
use CariIPTV\Services\AdminAuthService;
use CariIPTV\Services\SiteKeyService;

class SiteKeyController
{
    private AdminAuthService $auth;
    private SiteKeyService $keys;

    public function __construct()
    {
        $this->auth = new AdminAuthService();
        $this->keys = new SiteKeyService();
    }

    public function index(): void
    {
        $error = null;
        try {
            $keys = $this->keys->all();
        } catch (\Throwable $e) {
            $keys = [];
            $error = 'The site key table is missing. Run the database migrations (update.sh) and reload.';
        }

        Response::view('admin/site-keys/index', [
            'pageTitle' => 'Site Keys',
            'keys' => $keys,
            'loadError' => $error,
            'csrf' => Session::csrf(),
        ], 'admin');
    }

    /** Create a key (AJAX). The key is returned once and never again. */
    public function store(): void
    {
        if (!Session::validateCsrf($_POST['_token'] ?? '')) {
            $this->sendJson(['success' => false, 'message' => 'Invalid request']);
            return;
        }
        try {
            $created = $this->keys->create((string) ($_POST['name'] ?? ''));
        } catch (\InvalidArgumentException $e) {
            $this->sendJson(['success' => false, 'message' => $e->getMessage()]);
            return;
        } catch (\Throwable $e) {
            error_log('Site key create failed: ' . $e->getMessage());
            $this->sendJson(['success' => false, 'message' => 'Could not create the key.']);
            return;
        }
        $this->auth->logActivity($this->auth->id(), 'create', 'site_keys', 'site_key', $created['id']);
        $this->sendJson(['success' => true, 'key' => $created['key'], 'name' => trim($_POST['name'])]);
    }

    /** Revoke or re-enable a key (AJAX). */
    public function toggle(string $id): void
    {
        if (!Session::validateCsrf($_POST['_token'] ?? '')) {
            $this->sendJson(['success' => false, 'message' => 'Invalid request']);
            return;
        }
        $row = $this->keys->find((int) $id);
        if (!$row) {
            $this->sendJson(['success' => false, 'message' => 'Key not found']);
            return;
        }
        $active = !$row['is_active'];
        $this->keys->setActive((int) $id, $active);
        $this->auth->logActivity($this->auth->id(), $active ? 'enable' : 'revoke', 'site_keys', 'site_key', (int) $id);
        $this->sendJson(['success' => true, 'is_active' => $active]);
    }

    /** Delete a key (AJAX). */
    public function delete(string $id): void
    {
        if (!Session::validateCsrf($_POST['_token'] ?? '')) {
            $this->sendJson(['success' => false, 'message' => 'Invalid request']);
            return;
        }
        if (!$this->keys->delete((int) $id)) {
            $this->sendJson(['success' => false, 'message' => 'Key not found']);
            return;
        }
        $this->auth->logActivity($this->auth->id(), 'delete', 'site_keys', 'site_key', (int) $id);
        $this->sendJson(['success' => true]);
    }

    private function sendJson(array $data): void
    {
        while (ob_get_level()) {
            ob_end_clean();
        }
        header('Content-Type: application/json');
        header('Cache-Control: no-store');
        echo json_encode($data);
        exit;
    }
}
