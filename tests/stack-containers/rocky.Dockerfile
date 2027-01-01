# tests/stack-containers/rocky.Dockerfile — the same for Rocky Linux: systemd
# as the first process, Python for Ansible's modules, sudo for "become".
ARG BASE
FROM ${BASE}
RUN dnf -y install systemd python3 sudo && dnf clean all
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
