"""CUVA verification tests. Load the SQL scripts first. Needs: pip install pymysql
Connection settings come from MYSQL_HOST, MYSQL_USER, MYSQL_PASSWORD.
The server needs max_connections >= 1100."""
import os, threading, collections, pymysql

def connect():
    return pymysql.connect(host=os.getenv("MYSQL_HOST", "127.0.0.1"),
        user=os.getenv("MYSQL_USER", "root"), password=os.getenv("MYSQL_PASSWORD", ""),
        database="cuva_event_db", autocommit=True, connect_timeout=120)

db = connect()
def q(sql, args=()):
    with db.cursor() as c:
        c.execute(sql, args or None)
        return c.fetchall()

def register(conn, proc, user, event):
    with conn.cursor() as c:
        c.execute(f"CALL {proc}(%s,%s,@t,@s,@m)", (user, event))
        c.execute("SELECT @s,@m,@t")
        return c.fetchone()

def new_event(seats, status="PUBLISHED", days=30):
    q("INSERT INTO events (category_id,title,venue,start_time,end_time,registration_deadline,"
      "total_capacity,available_seats,status,created_by_user_id) VALUES (1,'Test event','Test hall',"
      "NOW()+INTERVAL 60 DAY,NOW()+INTERVAL 61 DAY,NOW()+INTERVAL %s DAY,%s,%s,%s,1)",
      (days, seats, seats, status))
    return q("SELECT LAST_INSERT_ID()")[0][0]

def burst(n, work):
    """Open n connections, then release all clients at the same moment."""
    conns = [connect() for _ in range(n)]
    gate, out = threading.Barrier(n), [None] * n
    def run(i):
        gate.wait()
        for attempt in (1, 2):           # retry a deadlock once
            try:
                out[i] = work(conns[i], i); return
            except pymysql.err.OperationalError as e:
                out[i] = (e.args[0], "database error", None)
                if e.args[0] != 1213: return
    ts = [threading.Thread(target=run, args=(i,)) for i in range(n)]
    for t in ts: t.start()
    for t in ts: t.join()
    for c in conns: c.close()
    return out

q("SET GLOBAL max_connections=1100")
for i in range(1000):
    q("INSERT IGNORE INTO users (student_id,full_name,email,phone,password_hash) VALUES (%s,%s,%s,'0','x')",
      (f"T{i:05d}", f"Test {i}", f"t{i}@test.local"))
users = [r[0] for r in q("SELECT user_id FROM users WHERE student_id LIKE 'T%' ORDER BY user_id")]
procs = [("A", "sp_register_student_event"), ("B", "sp_register_student_event_v2")]

print("== A1 rejected and valid requests")
for name, p in procs:
    e = new_event(1)
    cases = [("Valid request, seat free", users[0], e), ("Same student, event full", users[0], e),
             ("Other student, event full", users[1], e),
             ("Same student, seats free", users[2], new_event(5)),
             ("Deadline passed", users[0], new_event(5, days=-1)),
             ("Draft event", users[0], new_event(5, "DRAFT")), ("Unknown event", users[0], 999999)]
    for label, u, ev in cases:
        if label == "Same student, seats free": register(db, p, u, ev)
        s, m, _ = register(db, p, u, ev)
        print(f"{name}|{label}|{s}|{m}")

print("== A2 overbooking: 1000 clients, 150 seats")
for name, p in procs:
    for run in range(1, 6):
        e = new_event(150)
        res = burst(1000, lambda c, i: register(c, p, users[i], e))
        codes = dict(collections.Counter(r[0] for r in res))
        regs = q("SELECT COUNT(*) FROM registrations WHERE event_id=%s", (e,))[0][0]
        tk = q("SELECT COUNT(*) FROM tickets t JOIN registrations r USING(registration_id) WHERE r.event_id=%s", (e,))[0][0]
        left = q("SELECT available_seats FROM events WHERE event_id=%s", (e,))[0][0]
        print(f"{name}|run {run}|codes {codes}|regs {regs}|tickets {tk}|seats {left}")

print("== A3 duplicates")
for name, p in procs:
    e = new_event(150)
    res = burst(200, lambda c, i: register(c, p, users[0], e))
    regs = q("SELECT COUNT(*) FROM registrations WHERE event_id=%s", (e,))[0][0]
    left = q("SELECT available_seats FROM events WHERE event_id=%s", (e,))[0][0]
    print(f"{name}|{dict(collections.Counter(r[0] for r in res))}|regs {regs}|seats {left}")

e = new_event(5)
code = register(db, procs[0][1], users[0], e)[2]
def scan(c, i):
    with c.cursor() as cur:
        cur.execute("CALL sp_verify_checkin(%s,2,'test',@s,@m)", (code,))
        cur.execute("SELECT @s,@m")
        return cur.fetchone()
res = burst(100, scan)
print("scan", dict(collections.Counter(r[0] for r in res)))
print("logs", q("SELECT l.verification_result,COUNT(*) FROM check_in_logs l JOIN tickets t USING(ticket_id) WHERE t.ticket_code=%s GROUP BY 1", (code,)))
print("states", q("SELECT t.ticket_status,r.registration_status FROM tickets t JOIN registrations r USING(registration_id) WHERE ticket_code=%s", (code,)))

audit = open(os.path.join(os.path.dirname(__file__), "..", "sql", "seat_audit.sql")).read()
audit = audit[audit.index("SELECT e.event_id"):].rstrip().rstrip(";")
print("audit rows:", len(q(audit)))
