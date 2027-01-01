# roles/compose/files/app/Dockerfile — the app's image: Ubuntu 24.04 with the
# same three packages the app role installs on a server, and one release of the
# app. Built on the server by "docker compose", which passes BASE and RELEASE
# (compose.yaml.j2).
ARG BASE
FROM ${BASE}

# One layer for the packages. It is built once and reused for every release,
# because nothing above this line changes from one release to the next.
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3-flask python3-psycopg2 gunicorn \
 && rm -rf /var/lib/apt/lists/*

# An account of its own, as on the servers: the app does not run as root.
RUN useradd --system --no-create-home --shell /usr/sbin/nologin visits

WORKDIR /opt/visits
ARG RELEASE
COPY releases/${RELEASE}/visits.py ./visits.py

USER visits
EXPOSE 8000
# The same command as in the app role's service unit (visits.service.j2).
CMD ["gunicorn", "--workers", "2", "--bind", "0.0.0.0:8000", "--access-logfile", "-", "visits:app"]
