# tests/stack-containers/ubuntu.Dockerfile — an Ubuntu container that behaves
# enough like a server for a role to run in it. A container image has no init
# system, no Python and no sudo, because a container runs one program. A
# server has all three, and the roles count on them:
#   systemd   the roles install services and start them
#   python3   Ansible's modules run with it; python3-apt is what the apt module uses
#   sudo      "become: true" goes through it
ARG BASE
FROM ${BASE}
# The package lists stay in the image, as they are on a server. The roles ask
# apt to refresh lists that are older than an hour, and lists deleted a minute
# ago would look fresh to it while being empty.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      systemd systemd-sysv python3 python3-apt sudo ca-certificates
# systemd stops cleanly on this signal, not on Docker's default SIGTERM.
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
