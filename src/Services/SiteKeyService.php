<?php
/**
 * CARI-IPTV Site Key Service
 * Per-site API keys for machine access to /api/v1/site/* (guide data for site boxes).
 * The key itself is shown once at creation; only its SHA-256 hash is stored.
 */

namespace CariIPTV\Services;

use CariIPTV\Core\Database;

class SiteKeyService
{
    private Database $db;

    public function __construct()
    {
        $this->db = Database::getInstance();
    }

    public function all(): array
    {
        return $this->db->fetchAll(
            "SELECT id, name, key_prefix, is_active, last_used_at, last_used_ip, created_at
             FROM site_api_keys ORDER BY name ASC"
        );
    }

    public function find(int $id): ?array
    {
        return $this->db->fetch("SELECT id, name, is_active FROM site_api_keys WHERE id = ?", [$id]);
    }

    public function findByName(string $name): ?array
    {
        return $this->db->fetch("SELECT id, name, is_active FROM site_api_keys WHERE name = ?", [$name]);
    }

    /**
     * Create a key. Returns ['id' => int, 'key' => string]; the key cannot be recovered later.
     */
    public function create(string $name): array
    {
        $name = trim($name);
        if ($name === '' || mb_strlen($name) > 100) {
            throw new \InvalidArgumentException('Site name is required (100 characters maximum).');
        }
        if ($this->findByName($name)) {
            throw new \InvalidArgumentException("A key named \"{$name}\" already exists.");
        }
        $key = 'site_' . bin2hex(random_bytes(24));
        $this->db->execute(
            "INSERT INTO site_api_keys (name, key_hash, key_prefix) VALUES (?, ?, ?)",
            [$name, hash('sha256', $key), substr($key, 0, 10)]
        );
        $row = $this->findByName($name);
        return ['id' => (int) $row['id'], 'key' => $key];
    }

    public function setActive(int $id, bool $active): bool
    {
        if (!$this->find($id)) {
            return false;
        }
        $this->db->execute("UPDATE site_api_keys SET is_active = ? WHERE id = ?", [$active ? 1 : 0, $id]);
        return true;
    }

    public function delete(int $id): bool
    {
        return $this->db->execute("DELETE FROM site_api_keys WHERE id = ?", [$id]) > 0;
    }
}
