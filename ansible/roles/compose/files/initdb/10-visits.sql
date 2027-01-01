-- roles/compose/files/initdb/10-visits.sql — the app's login and the table it
-- writes to: the same three columns the db role creates on a server.
-- The postgres image runs the files in /docker-entrypoint-initdb.d ONCE, as the
-- administrator, when it finds its data directory empty. A change made here
-- later does not reach a database that already exists.

-- The name and the password come from the container's environment (db.env).
-- :"login" and :'password' put them in as a quoted name and a quoted string.
\getenv login VISITS_DB_USER
\getenv password VISITS_DB_PASSWORD

-- A login that is nobody's administrator: it cannot create logins or
-- databases, and it cannot read files on the server.
create role :"login" login password :'password';

create table visits (
    id bigserial primary key,
    at timestamptz not null default now(),
    server text not null
);
-- The table is the login's own, and with it the counter behind "id".
alter table visits owner to :"login";
