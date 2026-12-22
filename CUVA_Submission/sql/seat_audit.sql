-- Seat-invariant audit: must return zero rows
USE cuva_event_db;
SELECT e.event_id, e.total_capacity, e.available_seats,
       COUNT(r.registration_id) AS active_registrations
FROM events e
LEFT JOIN registrations r
       ON r.event_id = e.event_id AND r.registration_status <> 'CANCELLED'
GROUP BY e.event_id, e.total_capacity, e.available_seats
HAVING e.available_seats <> e.total_capacity - COUNT(r.registration_id);
