-- =============================================================================
-- NUIST Database Systems Course Project: Electronic Database File
-- Project: CUVA Campus Event Management & Digital Ticket Verification System
-- Student: Shariff Omar Hassan Omar (ID: 202453080043)
-- Target DBMS: MySQL 8.0+ (InnoDB Engine)
-- =============================================================================

DROP DATABASE IF EXISTS cuva_event_db;
CREATE DATABASE cuva_event_db 
    CHARACTER SET utf8mb4 
    COLLATE utf8mb4_0900_ai_ci;

USE cuva_event_db;

-- -----------------------------------------------------------------------------
-- 1. Table: user_roles
-- -----------------------------------------------------------------------------
CREATE TABLE user_roles (
    role_id TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    role_name VARCHAR(30) NOT NULL UNIQUE,
    description VARCHAR(255) NULL
) ENGINE=InnoDB;

INSERT INTO user_roles (role_name, description) VALUES
('STUDENT', 'Ordinary university student participant'),
('ORGANIZER', 'CUVA event coordinator / ticket scanner'),
('SUPER_ADMIN', 'Platform administrative director');

-- -----------------------------------------------------------------------------
-- 2. Table: users
-- -----------------------------------------------------------------------------
CREATE TABLE users (
    user_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    student_id VARCHAR(20) NOT NULL UNIQUE,
    full_name VARCHAR(100) NOT NULL,
    email VARCHAR(100) NOT NULL UNIQUE,
    phone VARCHAR(20) NOT NULL,
    password_hash CHAR(60) NOT NULL,
    role_id TINYINT UNSIGNED NOT NULL DEFAULT 1,
    status ENUM('ACTIVE', 'SUSPENDED', 'PENDING') NOT NULL DEFAULT 'ACTIVE',
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    CONSTRAINT fk_users_role FOREIGN KEY (role_id) 
        REFERENCES user_roles(role_id) ON UPDATE CASCADE,
    INDEX idx_users_student_id (student_id),
    INDEX idx_users_email (email)
) ENGINE=InnoDB;

-- -----------------------------------------------------------------------------
-- 3. Table: event_categories
-- -----------------------------------------------------------------------------
CREATE TABLE event_categories (
    category_id TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    category_name VARCHAR(50) NOT NULL UNIQUE,
    description VARCHAR(255) NULL
) ENGINE=InnoDB;

INSERT INTO event_categories (category_name, description) VALUES
('Debate Competition', 'Campus intellectual debate leagues and public speaking events'),
('Game Night', 'Two-hour student leisure, e-sports, and board gaming activities'),
('Volunteer Workshop', 'Community outreach, orientation, and civic engagement training');

-- -----------------------------------------------------------------------------
-- 4. Table: events
-- -----------------------------------------------------------------------------
CREATE TABLE events (
    event_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    category_id TINYINT UNSIGNED NOT NULL,
    title VARCHAR(150) NOT NULL,
    description TEXT NULL,
    venue VARCHAR(100) NOT NULL,
    start_time DATETIME NOT NULL,
    end_time DATETIME NOT NULL,
    registration_deadline DATETIME NOT NULL,
    total_capacity INT UNSIGNED NOT NULL,
    available_seats INT UNSIGNED NOT NULL,
    status ENUM('DRAFT', 'PUBLISHED', 'ACTIVE', 'COMPLETED', 'CANCELLED') 
        NOT NULL DEFAULT 'PUBLISHED',
    created_by_user_id BIGINT UNSIGNED NOT NULL,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    CONSTRAINT fk_events_category FOREIGN KEY (category_id) 
        REFERENCES event_categories(category_id) ON UPDATE CASCADE,
    CONSTRAINT fk_events_creator FOREIGN KEY (created_by_user_id) 
        REFERENCES users(user_id) ON UPDATE CASCADE,
    CONSTRAINT chk_events_capacity CHECK (total_capacity > 0),
    CONSTRAINT chk_events_available CHECK (available_seats <= total_capacity),
    INDEX idx_events_status_time (status, start_time),
    INDEX idx_events_cat_status (category_id, status)
) ENGINE=InnoDB;

-- -----------------------------------------------------------------------------
-- 5. Table: registrations
-- -----------------------------------------------------------------------------
CREATE TABLE registrations (
    registration_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    user_id BIGINT UNSIGNED NOT NULL,
    event_id BIGINT UNSIGNED NOT NULL,
    registration_status ENUM('CONFIRMED', 'CANCELLED', 'ATTENDED') 
        NOT NULL DEFAULT 'CONFIRMED',
    registered_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    CONSTRAINT fk_reg_user FOREIGN KEY (user_id) 
        REFERENCES users(user_id) ON UPDATE CASCADE,
    CONSTRAINT fk_reg_event FOREIGN KEY (event_id) 
        REFERENCES events(event_id) ON UPDATE CASCADE,
    CONSTRAINT uq_reg_user_event UNIQUE (user_id, event_id),
    INDEX idx_reg_event_status (event_id, registration_status)
) ENGINE=InnoDB;

-- -----------------------------------------------------------------------------
-- 6. Table: tickets
-- -----------------------------------------------------------------------------
CREATE TABLE tickets (
    ticket_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    registration_id BIGINT UNSIGNED NOT NULL UNIQUE,
    ticket_code VARCHAR(36) NOT NULL UNIQUE,
    qr_payload_hash CHAR(64) NOT NULL,
    ticket_status ENUM('VALID', 'USED', 'REVOKED') NOT NULL DEFAULT 'VALID',
    issued_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    CONSTRAINT fk_tickets_reg FOREIGN KEY (registration_id) 
        REFERENCES registrations(registration_id) ON DELETE CASCADE,
    INDEX idx_tickets_code_status (ticket_code, ticket_status, registration_id),
    INDEX idx_tickets_hash (qr_payload_hash)
) ENGINE=InnoDB;

-- -----------------------------------------------------------------------------
-- 7. Table: check_in_logs
-- -----------------------------------------------------------------------------
CREATE TABLE check_in_logs (
    log_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    ticket_id BIGINT UNSIGNED NOT NULL,
    scanned_by_user_id BIGINT UNSIGNED NOT NULL,
    checkin_time DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    scanner_device_info VARCHAR(100) NULL,
    verification_result ENUM('SUCCESS', 'DUPLICATE_ATTEMPT', 'INVALID_TICKET') NOT NULL,
    CONSTRAINT fk_checkin_ticket FOREIGN KEY (ticket_id) 
        REFERENCES tickets(ticket_id) ON UPDATE CASCADE,
    CONSTRAINT fk_checkin_scanner FOREIGN KEY (scanned_by_user_id) 
        REFERENCES users(user_id) ON UPDATE CASCADE,
    INDEX idx_checkin_time (checkin_time)
) ENGINE=InnoDB;

-- -----------------------------------------------------------------------------
-- 8. Table: certificates
-- -----------------------------------------------------------------------------
CREATE TABLE certificates (
    certificate_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    registration_id BIGINT UNSIGNED NOT NULL UNIQUE,
    certificate_number VARCHAR(50) NOT NULL UNIQUE,
    issue_date DATE NOT NULL,
    digital_signature VARCHAR(255) NOT NULL,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_cert_reg FOREIGN KEY (registration_id) 
        REFERENCES registrations(registration_id) ON UPDATE CASCADE,
    INDEX idx_cert_number (certificate_number)
) ENGINE=InnoDB;

-- -----------------------------------------------------------------------------
-- 9. Stored Procedure: Atomic Registration with Pessimistic Locking
-- -----------------------------------------------------------------------------
DELIMITER $$
CREATE PROCEDURE sp_register_student_event(
    IN p_user_id BIGINT UNSIGNED,
    IN p_event_id BIGINT UNSIGNED,
    OUT p_ticket_code VARCHAR(36),
    OUT p_status_code INT,
    OUT p_message VARCHAR(255)
)
proc_label: BEGIN
    DECLARE v_available INT;
    DECLARE v_event_status VARCHAR(20);
    DECLARE v_deadline DATETIME;
    DECLARE v_reg_id BIGINT UNSIGNED;
    DECLARE v_new_ticket_code VARCHAR(36);
    DECLARE v_qr_hash CHAR(64);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET p_status_code = 500;
        SET p_message = 'Internal transaction error. Rollback executed.';
    END;

    START TRANSACTION;

    -- Pessimistic Lock on target event
    SELECT available_seats, status, registration_deadline 
    INTO v_available, v_event_status, v_deadline
    FROM events 
    WHERE event_id = p_event_id 
    FOR UPDATE;

    IF v_event_status IS NULL OR v_event_status != 'PUBLISHED' THEN
        ROLLBACK;
        SET p_status_code = 404;
        SET p_message = 'Event is not open for registration.';
        LEAVE proc_label;
    END IF;

    IF NOW() > v_deadline THEN
        ROLLBACK;
        SET p_status_code = 400;
        SET p_message = 'Registration deadline has passed.';
        LEAVE proc_label;
    END IF;

    IF v_available <= 0 THEN
        ROLLBACK;
        SET p_status_code = 409;
        SET p_message = 'Event capacity reached. No seats available.';
        LEAVE proc_label;
    END IF;

    IF EXISTS (SELECT 1 FROM registrations WHERE user_id = p_user_id AND event_id = p_event_id) THEN
        ROLLBACK;
        SET p_status_code = 409;
        SET p_message = 'User is already registered for this event.';
        LEAVE proc_label;
    END IF;

    -- Decrement inventory atomically
    UPDATE events 
    SET available_seats = available_seats - 1 
    WHERE event_id = p_event_id;

    -- Insert registration
    INSERT INTO registrations (user_id, event_id, registration_status, registered_at)
    VALUES (p_user_id, p_event_id, 'CONFIRMED', NOW(3));
    SET v_reg_id = LAST_INSERT_ID();

    -- Generate UUID code and cryptographic SHA-256 payload
    SET v_new_ticket_code = UUID();
    SET v_qr_hash = SHA2(CONCAT(v_reg_id, ':', p_user_id, ':', p_event_id, ':', v_new_ticket_code), 256);

    -- Insert digital ticket
    INSERT INTO tickets (registration_id, ticket_code, qr_payload_hash, ticket_status, issued_at)
    VALUES (v_reg_id, v_new_ticket_code, v_qr_hash, 'VALID', NOW(3));

    COMMIT;

    SET p_ticket_code = v_new_ticket_code;
    SET p_status_code = 200;
    SET p_message = 'Registration successful. Ticket issued.';
END$$
DELIMITER ;

-- -----------------------------------------------------------------------------
-- 10. Stored Procedure: Low-Latency QR Ticket Verification
-- -----------------------------------------------------------------------------
DELIMITER $$
CREATE PROCEDURE sp_verify_checkin(
    IN p_ticket_code VARCHAR(36),
    IN p_scanner_user_id BIGINT UNSIGNED,
    IN p_device_info VARCHAR(100),
    OUT p_status_code INT,
    OUT p_message VARCHAR(255)
)
proc_label: BEGIN
    DECLARE v_ticket_id BIGINT UNSIGNED;
    DECLARE v_reg_id BIGINT UNSIGNED;
    DECLARE v_current_status VARCHAR(20);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET p_status_code = 500;
        SET p_message = 'Internal check-in transaction error.';
    END;

    START TRANSACTION;

    -- Lock ticket row for validation
    SELECT ticket_id, registration_id, ticket_status 
    INTO v_ticket_id, v_reg_id, v_current_status
    FROM tickets 
    WHERE ticket_code = p_ticket_code 
    FOR UPDATE;

    IF v_ticket_id IS NULL THEN
        ROLLBACK;
        SET p_status_code = 404;
        SET p_message = 'Invalid Ticket: Not found.';
        LEAVE proc_label;
    END IF;

    IF v_current_status = 'USED' THEN
        INSERT INTO check_in_logs (ticket_id, scanned_by_user_id, scanner_device_info, verification_result)
        VALUES (v_ticket_id, p_scanner_user_id, p_device_info, 'DUPLICATE_ATTEMPT');
        COMMIT;
        SET p_status_code = 409;
        SET p_message = 'Duplicate Entry: Ticket has already been used.';
        LEAVE proc_label;
    END IF;

    IF v_current_status != 'VALID' THEN
        ROLLBACK;
        SET p_status_code = 403;
        SET p_message = 'Admission Denied: Ticket is revoked.';
        LEAVE proc_label;
    END IF;

    -- Update Ticket and Registration States
    UPDATE tickets SET ticket_status = 'USED' WHERE ticket_id = v_ticket_id;
    UPDATE registrations SET registration_status = 'ATTENDED' WHERE registration_id = v_reg_id;

    -- Log successful scan
    INSERT INTO check_in_logs (ticket_id, scanned_by_user_id, scanner_device_info, verification_result)
    VALUES (v_ticket_id, p_scanner_user_id, p_device_info, 'SUCCESS');

    COMMIT;
    SET p_status_code = 200;
    SET p_message = 'Check-in confirmed. Admission granted.';
END$$
DELIMITER ;

-- -----------------------------------------------------------------------------
-- 11. View: Organizer Dashboard Event Overview
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW view_event_attendance_stats AS
SELECT 
    e.event_id,
    e.title,
    c.category_name,
    e.venue,
    e.start_time,
    e.total_capacity,
    e.available_seats,
    (e.total_capacity - e.available_seats) AS total_registered,
    COUNT(CASE WHEN r.registration_status = 'ATTENDED' THEN 1 END) AS total_attended,
    ROUND((COUNT(CASE WHEN r.registration_status = 'ATTENDED' THEN 1 END) / NULLIF((e.total_capacity - e.available_seats), 0)) * 100, 2) AS attendance_rate_percent
FROM events e
JOIN event_categories c ON e.category_id = c.category_id
LEFT JOIN registrations r ON e.event_id = r.event_id
GROUP BY e.event_id, c.category_name;

-- -----------------------------------------------------------------------------
-- 12. Seed Data for Evaluation and Course Demonstration
-- -----------------------------------------------------------------------------
INSERT INTO users (student_id, full_name, email, phone, password_hash, role_id) VALUES
('202453080043', 'Shariff Omar Hassan Omar', 'shariff@nuist.edu.cn', '13800000001', '$2b$12$e8Y9jJ7t1m3xQ2W.8Y3v1O...', 3),
('202453080001', 'Zhang Wei', 'zhangwei@nuist.edu.cn', '13800000002', '$2b$12$e8Y9jJ7t1m3xQ2W.8Y3v1O...', 2),
('202453080010', 'Li Na', 'lina@nuist.edu.cn', '13800000003', '$2b$12$e8Y9jJ7t1m3xQ2W.8Y3v1O...', 1),
('202453080020', 'Wang Qiang', 'wangqiang@nuist.edu.cn', '13800000004', '$2b$12$e8Y9jJ7t1m3xQ2W.8Y3v1O...', 1);

INSERT INTO events (category_id, title, description, venue, start_time, end_time, registration_deadline, total_capacity, available_seats, status, created_by_user_id) VALUES
(1, 'NUIST University English Debate Invitational', 'Intramural debate competition regarding AI ethics.', 'Main Auditorium Hall 101', '2026-12-25 18:00:00', '2026-12-25 20:00:00', '2026-12-24 23:59:59', 150, 150, 'PUBLISHED', 1),
(2, 'CUVA Saturday Campus Game Night', 'Two-hour friendly tournament: board games and e-sports.', 'Student Activity Center Rm 302', '2026-12-26 19:00:00', '2026-12-26 21:00:00', '2026-12-26 12:00:00', 80, 80, 'PUBLISHED', 1);

-- Test execution of atomic stored procedure registration
CALL sp_register_student_event(3, 1, @ticket_code, @status_code, @message);
SELECT @ticket_code AS generated_ticket, @status_code AS http_status, @message AS response_text;

-- Verify check-in scanning
CALL sp_verify_checkin(@ticket_code, 2, 'Handheld Scanner Zebra TC21', @chk_status, @chk_msg);
SELECT @chk_status AS checkin_status, @chk_msg AS checkin_message;

-- Query dashboard view
SELECT * FROM view_event_attendance_stats;