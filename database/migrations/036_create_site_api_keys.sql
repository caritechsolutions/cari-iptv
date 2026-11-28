-- Migration 036: Site API keys
-- Read-only machine access for site boxes (hotel head-ends) that pull guide data
-- to build ATSC PSIP tables. One key per site; only a SHA-256 hash is stored.
SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS `site_api_keys` (
    `id` INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    `name` VARCHAR(100) NOT NULL COMMENT 'Site name, e.g. the hotel',
    `key_hash` CHAR(64) NOT NULL COMMENT 'SHA-256 of the key',
    `key_prefix` VARCHAR(12) NOT NULL COMMENT 'First characters, to recognise a key in listings',
    `is_active` TINYINT(1) NOT NULL DEFAULT 1,
    `last_used_at` DATETIME DEFAULT NULL,
    `last_used_ip` VARCHAR(45) DEFAULT NULL,
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY `uk_key_hash` (`key_hash`),
    UNIQUE KEY `uk_name` (`name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
