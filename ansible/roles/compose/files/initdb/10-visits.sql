-- roles/compose/files/initdb/10-visits.sql — the table the app writes to: the
-- same three columns the db role creates on a server.
-- The postgres image runs the files in /docker-entrypoint-initdb.d ONCE, when it
-- finds its data directory empty. A change made here later does not reach a
-- database that already exists.
create table visits (
    id bigserial primary key,
    at timestamptz not null default now(),
    server text not null
);
