"""Cancellation and privilege tests. Run after loading the three SQL scripts."""
import collections, random, time, pymysql
exec(open(__file__.replace("run_extra_tests", "run_tests")).read().split('q("SET GLOBAL')[0])

def cancel(c, user, event):
    with c.cursor() as cur:
        cur.execute("CALL sp_cancel_registration(%s,%s,@s,@m)", (user, event))
        cur.execute("SELECT @s,@m")
        return cur.fetchone()

def seats(e): return q("SELECT available_seats FROM events WHERE event_id=%s", (e,))[0][0]

q("SET GLOBAL max_connections=1100")
for i in range(100):
    q("INSERT IGNORE INTO users (student_id,full_name,email,phone,password_hash) VALUES (%s,%s,%s,'0','x')",
      (f"X{i:05d}", f"Extra {i}", f"x{i}@test.local"))
users = [r[0] for r in q("SELECT user_id FROM users WHERE student_id LIKE %s ORDER BY user_id", ("X%",))]

e = new_event(5)
register(db, "sp_register_student_event", users[0], e)
print("first cancel:", cancel(db, users[0], e), "seats", seats(e))
print("repeat cancel:", cancel(db, users[0], e), "seats", seats(e))
print("re-register:", register(db, "sp_register_student_event", users[0], e)[:2])

# cancellation and check-in race on the same 100 tickets
for run in range(1, 6):
    e = new_event(100)
    codes = [register(db, "sp_register_student_event", u, e)[2] for u in users]
    def work(c, i):
        u = i // 2
        time.sleep(random.random() * 0.5)
        if i % 2 == 0:
            s = cancel(c, users[u], e)[0]
            if s == 503:                  # deadlock victim: retry once
                retries.append(1); s = cancel(c, users[u], e)[0]
            return ("cancel", s)
        with c.cursor() as cur:
            cur.execute("CALL sp_verify_checkin(%s,2,'race',@s,@m)", (codes[u],))
            cur.execute("SELECT @s")
            return ("scan", cur.fetchone()[0])
    retries = []
    res = burst(200, work)
    print("  deadlock retries:", len(retries))
    print(f"race {run}:", dict(collections.Counter(res)))
    states = q("SELECT t.ticket_status,r.registration_status,COUNT(*) FROM tickets t JOIN registrations r USING(registration_id) WHERE r.event_id=%s GROUP BY 1,2", (e,))
    print("  final", states, "seats", seats(e))

app = pymysql.connect(host="127.0.0.1", user="cuva_app", password="change_me", database="cuva_event_db", autocommit=True)
for label, sql in [("app SELECT", "SELECT COUNT(*) FROM events"),
                   ("app UPDATE", "UPDATE events SET available_seats=0"),
                   ("app DELETE", "DELETE FROM check_in_logs")]:
    try:
        with app.cursor() as c: c.execute(sql)
        print(label, "allowed")
    except pymysql.err.OperationalError as x:
        print(label, "denied, error", x.args[0])
e = new_event(5)
print("app CALL register:", register(app, "sp_register_student_event", users[1], e)[:2])
