-- 041_device_link_codes.sql
-- TV / Roku / set-top sign-in: the device shows a short code, the viewer
-- approves it from a phone or computer where they are already signed in
-- (OAuth 2.0 device authorization grant, RFC 8628).
SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS `device_link_codes` (
    `id` INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    `device_code_hash` CHAR(64) NOT NULL COMMENT 'sha256 of the secret the device polls with',
    `user_code` VARCHAR(12) NOT NULL COMMENT 'short code the viewer types, stored without the dash',
    `device_name` VARCHAR(100) DEFAULT NULL,
    `device_type` ENUM('web','mobile','tv','stb') NOT NULL DEFAULT 'tv',
    `status` ENUM('pending','approved','denied','consumed') NOT NULL DEFAULT 'pending',
    `subscriber_id` INT UNSIGNED DEFAULT NULL,
    `ip_address` VARCHAR(45) DEFAULT NULL,
    `created_at` DATETIME NOT NULL,
    `expires_at` DATETIME NOT NULL,
    `approved_at` DATETIME DEFAULT NULL,
    `last_polled_at` DATETIME DEFAULT NULL,
    UNIQUE INDEX `uq_device_code` (`device_code_hash`),
    INDEX `idx_user_code` (`user_code`),
    INDEX `idx_link_expires` (`expires_at`),
    FOREIGN KEY (`subscriber_id`) REFERENCES `subscribers`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Wrong-code attempts per signed-in viewer (brute-force guard on approval)
CREATE TABLE IF NOT EXISTS `device_link_attempts` (
    `id` INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    `subscriber_id` INT UNSIGNED NOT NULL,
    `created_at` DATETIME NOT NULL,
    INDEX `idx_attempt_subscriber` (`subscriber_id`, `created_at`),
    FOREIGN KEY (`subscriber_id`) REFERENCES `subscribers`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
