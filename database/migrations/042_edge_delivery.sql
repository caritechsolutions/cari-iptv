-- 042_edge_delivery.sql
-- Edge delivery: the edge servers viewers fetch video from, and per-title
-- country rules. Signing keys, the service-wide country list and the other
-- switches live in the settings table (group 'edge').
SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS `edges` (
    `id` INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    `name` VARCHAR(100) NOT NULL,
    `host` VARCHAR(255) NOT NULL COMMENT 'public name viewers connect to',
    `port` INT UNSIGNED NOT NULL DEFAULT 8843,
    `country` CHAR(2) NOT NULL DEFAULT 'XX',
    `latitude` DECIMAL(8,4) DEFAULT NULL,
    `longitude` DECIMAL(9,4) DEFAULT NULL,
    `parent_id` INT UNSIGNED DEFAULT NULL COMMENT 'the edge this one fetches from (NULL: beside the packager)',
    `max_sessions` INT UNSIGNED NOT NULL DEFAULT 0 COMMENT '0 = no limit',
    `max_mbps` INT UNSIGNED NOT NULL DEFAULT 0 COMMENT '0 = no limit',
    `enabled` TINYINT(1) NOT NULL DEFAULT 1,
    `draining` TINYINT(1) NOT NULL DEFAULT 0 COMMENT 'takes no new viewers',
    `secret_hash` CHAR(64) NOT NULL COMMENT 'sha256 of the secret the edge reports with',
    `last_report_at` DATETIME DEFAULT NULL,
    `sessions` INT UNSIGNED NOT NULL DEFAULT 0,
    `mbps` DECIMAL(10,2) NOT NULL DEFAULT 0,
    `connections` INT UNSIGNED NOT NULL DEFAULT 0,
    `version` VARCHAR(20) DEFAULT NULL,
    `stats` JSON DEFAULT NULL COMMENT 'the last report in full',
    `created_at` DATETIME NOT NULL,
    `updated_at` DATETIME NOT NULL,
    INDEX `idx_edges_enabled` (`enabled`, `last_report_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `geo_rules` (
    `id` INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    `content_type` ENUM('channel','movie','series') NOT NULL,
    `content_id` INT UNSIGNED NOT NULL,
    `mode` ENUM('allow','block') NOT NULL COMMENT 'allow: only these countries; block: everywhere but these',
    `countries` VARCHAR(1000) NOT NULL COMMENT 'two-letter codes separated by commas',
    `created_at` DATETIME NOT NULL,
    `updated_at` DATETIME NOT NULL,
    UNIQUE INDEX `uq_geo_rule` (`content_type`, `content_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
