-- Least-privilege application account (change the password before use)
CREATE USER 'cuva_app'@'127.0.0.1' IDENTIFIED BY 'change_me';
GRANT SELECT, EXECUTE ON cuva_event_db.* TO 'cuva_app'@'127.0.0.1';
