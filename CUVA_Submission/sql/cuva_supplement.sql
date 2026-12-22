-- Run AFTER cuva_event_system.sql
USE cuva_event_db;

-- Composite index for the category-filtered event search (report, Section 5.1)
CREATE INDEX idx_events_cat_status_time ON events (category_id, status, start_time);

-- Registration variant B (report, Listing 2)
DELIMITER $$
CREATE PROCEDURE sp_register_student_event_v2(
    IN p_user_id BIGINT UNSIGNED,
    IN p_event_id BIGINT UNSIGNED,
    OUT p_ticket_code VARCHAR(36),
    OUT p_status_code INT,
    OUT p_message VARCHAR(255)
)
proc_label: BEGIN
    DECLARE v_reg_id BIGINT UNSIGNED;
    DECLARE v_new_ticket_code VARCHAR(36);
    DECLARE v_qr_hash CHAR(64);

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;  -- also restores the seat
        SET p_status_code = 409;
        SET p_message = 'User is already registered for this event.';
    END;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET p_status_code = 500;
        SET p_message = 'Internal transaction error. Rollback executed.';
    END;

    START TRANSACTION;

    -- Conditional update: all checks are folded into the WHERE clause
    UPDATE events
    SET available_seats = available_seats - 1
    WHERE event_id = p_event_id AND status = 'PUBLISHED'
      AND registration_deadline >= NOW() AND available_seats > 0;

    IF ROW_COUNT() = 0 THEN
        ROLLBACK;
        SET p_status_code = 409;
        SET p_message = 'Event full or closed.';
        LEAVE proc_label;
    END IF;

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
