"""visits, release 3. BROKEN ON PURPOSE.

Release 2 plus the newest visitor's browser, read from a column named "agent".
Nobody added that column to the table, so every statement that names it fails
and both the page and /healthz answer 500. It is here to be rolled out and
caught: playbooks/release.yml stops after the first server and puts it back.
The settings come from the environment: the service unit reads them from
/etc/visits/visits.env, so the password is in no file of the release.
"""
import os
import socket

import psycopg2
from flask import Flask

RELEASE = "3"
SERVER = socket.gethostname()
TEXT = {"Content-Type": "text/plain; charset=utf-8"}

# What the page reads. /healthz runs the same statement, so a release that
# cannot build its page cannot pass its health check either.
READ = "select server, count(*), max(agent) from visits group by server order by server"

app = Flask(__name__)


def database(statements):
    """Run the statements in one transaction and return the rows of the last one."""
    conn = psycopg2.connect(
        host=os.environ["DB_HOST"],
        dbname=os.environ["DB_NAME"],
        user=os.environ["DB_USER"],
        password=os.environ["DB_PASSWORD"],
        connect_timeout=2,
    )
    try:
        with conn, conn.cursor() as cur:  # commits at the end, rolls back on an error
            for sql, args in statements:
                cur.execute(sql, args)
            return cur.fetchall()
    finally:
        conn.close()


def answer(build):
    """Call build() and turn a database problem into a plain answer."""
    try:
        return build(), 200, TEXT
    except psycopg2.OperationalError:  # no connection: server down, port closed, login refused
        return "The database is not answering.\n", 503, TEXT
    except psycopg2.Error as err:  # connected, but the statement failed
        return f"This release cannot use the database: {type(err).__name__}\n", 500, TEXT


def page_text(rows):
    """The page, from the rows READ returned: one (server, visits, browser) row per server."""
    total = sum(count for _, count, _ in rows)
    shares = ", ".join(f"{server} {count}" for server, count, _ in rows)
    browser = next((agent for _, _, agent in rows if agent), "unknown")
    return (
        f"visits, release {RELEASE}\nserver: {SERVER}\nvisits: {total}\n"
        f"by server: {shares}\nnewest browser: {browser}\n"
    )


@app.get("/")
def page():
    """Record this visit, then show the page."""
    record = ("insert into visits (server) values (%s)", (SERVER,))
    return answer(lambda: page_text(database([record, (READ, ())])))


@app.get("/healthz")
def healthz():
    """Read what the page reads and record nothing."""
    return answer(lambda: page_text(database([(READ, ())])) and "ok\n")
