#!/usr/bin/env bash
# server-report.sh: write down what is on a server that nobody wrote down.
#
#   sudo server-report.sh             a report for a person to read
#   sudo server-report.sh --compare   a longer one for diff: run it on two
#                                     servers and compare the two outputs
#
# Read-only. Plain tools that are on every Debian and Ubuntu server: the
# package manager's own records, systemd, find. (Written for and tested on
# Ubuntu. A Red Hat family server needs the same questions asked of rpm.) It prints what people
# added or changed since the machine's first boot. The --compare form leaves
# out what two servers may differ in (names, addresses, keys) and adds long
# lists (every package name, every kernel setting), so that a diff of two
# reports shows only real differences.
#
# Without root it still runs, and says which parts it could not read.
#
# REPORT_DIRS names the directories searched for files no package owns. The
# default suits a server. On one that holds much data, name fewer: every file
# found is listed, and the --compare form reads each one to take its checksum.
# REPORT_DATA_DIRS names the directories whose files are only counted.
set -u
export LC_ALL=C
compare=0
[ "${1:-}" = "--compare" ] && compare=1
root=1; [ "$(id -u)" -eq 0 ] || root=0
read -r -a dirs <<< "${REPORT_DIRS:-/etc /usr/local /opt /srv /var/www /root /home}"
read -r -a datadirs <<< "${REPORT_DATA_DIRS:-/var/www /srv /var/lib/postgresql /var/lib/mysql /home}"
section() { printf '\n## %s\n' "$1"; }
list() { local out; out=$(cat); if [ -n "$out" ]; then printf '%s\n' "$out"; else echo "(none)"; fi; }

command -v dpkg-query >/dev/null || { echo "server-report: needs dpkg (Debian, Ubuntu)" >&2; exit 2; }

# "Since first boot": cloud-init writes this file once, at the end of the first
# boot. A server without cloud-init has no such file; its machine-id is as old
# as the installation.
ref=""
for f in /var/lib/cloud/instance/sem/config_scripts_user /etc/machine-id; do
  [ -e "$f" ] && { ref="$f"; break; }
done

if [ "$compare" -eq 0 ]; then
  section "identity"
  echo "hostname   $(hostname)"
  echo "addresses  $(hostname -I 2>/dev/null | xargs)"
  echo "first boot $(date -u -r "$ref" '+%Y-%m-%d %H:%M UTC' 2>/dev/null)"
  [ "$root" -eq 1 ] || echo "NOT ROOT: crontabs, the firewall and some files could not be read"
fi

section "operating system"
( . /etc/os-release; echo "$PRETTY_NAME" )
[ "$compare" -eq 1 ] || echo "kernel $(uname -r)"
echo "time zone $(timedatectl show -p Timezone --value 2>/dev/null)"

if [ "$compare" -eq 0 ]; then
section "packages: what people typed"
# History, not state: it says how the server got here. The --compare form
# prints every package by name instead.
# apt keeps every command line. Upgrades by the nightly job are left out.
zcat -f /var/log/apt/history.log* 2>/dev/null | sed -n 's/^Commandline: //p' | grep -v -e unattended-upgrade -e '^/usr/bin/unattended' | sort -u | list
fi

section "packaged configuration files that were edited"
# dpkg keeps the checksum each configuration file shipped with. A file that
# no longer matches was edited; one that is gone was deleted.
dpkg-query -W -f='${Conffiles}\n' 2>/dev/null | awk 'NF >= 2 && $NF != "obsolete" {print $2 "  " $1}' | sort -u -k2 \
  | while read -r sum path; do
      if [ ! -e "$path" ]; then echo "deleted  $path"
      elif [ ! -r "$path" ]; then [ "$root" -eq 1 ] && echo "unreadable  $path"
      elif [ "$(md5sum < "$path" | cut -d' ' -f1)" != "$sum" ]; then echo "edited   $path"
      fi
    done | list

# Where people put things. Each line: mode owner:group path.
# The report for a person lists what is newer than the first boot: what people
# added. The --compare form lists every such file whatever its age, with a
# checksum, because the age of a file says nothing about its content.
owned=$(mktemp); found=$(mktemp); trap 'rm -f "$owned" "$found"' EXIT
cat /var/lib/dpkg/info/*.list 2>/dev/null | sort -u > "$owned"
if [ "$compare" -eq 1 ]; then
  section "files no package owns"
  newer=()
else
  section "files no package owns, made or changed since first boot"
  newer=(-newer "$ref")
fi
# Left out: what differs between any two machines (names, addresses, keys,
# accounts, what the first boot wrote) and what programs rewrite by themselves.
find "${dirs[@]}" -xdev \( -type f -o -type l \) "${newer[@]}" 2>/dev/null \
  | grep -v -E '^/etc/(ld\.so\.cache|mtab|resolv\.conf|\.pwd\.lock|(passwd|group|shadow|gshadow|subuid|subgid)-?|machine-id|hostname|hosts|adjtime|ssh/ssh_host_.*|ssl/certs/.*|alternatives/.*|rc[0-9S]\.d/.*|cloud/.*|netplan/.*|ufw/.*\.[0-9_]+|systemd/system/.*\.wants/.*|apparmor\.d/.*|ca-certificates\.conf|shells|environment|sudoers\.d/90-cloud-init-users)$' \
  | grep -v -E '/(\.ansible|\.cache|\.ssh)/|/\.(bash_history|lesshst|viminfo|sudo_as_admin_successful|wget-hsts)$' \
  | sort > "$found"
comm -23 "$found" "$owned" | while read -r p; do
  if [ "$compare" -eq 1 ] && [ -f "$p" ] && [ ! -L "$p" ]; then
    printf '%s %s %s\n' "$(stat -c '%a %U:%G' "$p")" "$(sha256sum "$p" 2>/dev/null | cut -c1-12)" "$p"
  else
    printf '%s %s%s\n' "$(stat -c '%a %U:%G' "$p")" "$p" "$([ -L "$p" ] && printf ' -> %s' "$(readlink "$p")")"
  fi
done | list

section "accounts people added"
awk -F: '$3 >= 1000 && $3 < 60000 {print $1 " uid=" $3 " shell=" $7}' /etc/passwd | sort | list
echo "sudo rules: $(ls /etc/sudoers.d 2>/dev/null | grep -v -e '^README$' | xargs)"

section "scheduled jobs"
echo "cron.d:    $(comm -23 <(ls -d /etc/cron.d/* 2>/dev/null | sort) "$owned" | xargs)"
if [ "$root" -eq 1 ]; then
  jobs=$(for f in /var/spool/cron/crontabs/*; do
    [ -f "$f" ] || continue
    grep -v -e '^#' -e '^$' "$f" | sed "s|^|crontab of $(basename "$f"): |"
  done)
  if [ -n "$jobs" ]; then printf '%s\n' "$jobs"; else echo "crontabs:  (no jobs in any account's own crontab)"; fi
else
  echo "(crontabs need root)"
fi
# A unit a person wrote is a file. What "systemctl enable" leaves behind is a link.
echo "timers people added: $(comm -23 <(find /etc/systemd/system -maxdepth 1 -type f -name '*.timer' 2>/dev/null | sort) "$owned" | xargs)"

section "services"
echo "units people added: $(comm -23 <(find /etc/systemd/system -maxdepth 1 -type f -name '*.service' 2>/dev/null | sort) "$owned" | xargs)"
echo "listening:"
# A port bound to 127.x or ::1 answers only programs on the server itself.
ss -H -tln 2>/dev/null | awk '{n = split($4, a, ":"); port = a[n]; local = ($4 ~ /^127\./ || $4 ~ /^\[::1\]/) ? "  (this server only)" : ""; print "  tcp port " port local}' | sort -u

section "firewall"
if command -v ufw >/dev/null && [ "$root" -eq 1 ]; then
  ufw status 2>/dev/null | grep -v '^$'
else
  echo "(needs root, or ufw is not installed)"
fi

section "data"
# Directories that hold what people put on the server. Code cannot rebuild these: a backup can.
for d in "${datadirs[@]}"; do
  [ -d "$d" ] || continue
  n=$(find "$d" -xdev -type f -not -path '*/.*' 2>/dev/null | wc -l)   # hidden files are settings of an account, not data
  if [ "$compare" -eq 1 ]; then echo "$d  files $n"; else echo "$d  files $n  size $(du -sh "$d" 2>/dev/null | cut -f1)"; fi
done

if [ "$compare" -eq 1 ]; then
  section "every package, by name"
  dpkg-query -W -f='${Package}\n' | sort -u

  section "every enabled unit"
  systemctl list-unit-files --state=enabled --no-legend 2>/dev/null | awk '{print $1}' | sort

  section "every kernel setting that holds still"
  # Counters, random values, names and the sizes the kernel works out from the machine's
  # memory at boot are left out: they differ between any two machines.
  sysctl -a 2>/dev/null | grep -v -E '^(net\.ipv4\.tcp_fastopen_key|kernel\.(random|ns_last_pid|hostname|domainname|pty\.nr|sched_domain|tainted|osrelease|version|bootloader|cad_pid|panic)|fs\.(dentry-state|inode-(nr|state)|file-nr|aio-nr|quota|binfmt_misc|epoll\.max_user_watches)|net\.netfilter\.nf_conntrack_(count|buckets|max|expect_max)|net\.nf_conntrack_max|vm\.(nr_|stat_|lowmem_reserve|min_free|user_reserve|admin_reserve|total)|dev\.|user\.|net\.ipv[46]\.(conf|neigh)\.(eth|ens|enp|lo)[^.]*\.|net\.ipv4\.(tcp_mem|udp_mem|ipfrag_|inet_peer|tcp_max_orphans|tcp_max_tw|route\.)|net\.ipv6\.route\.|net\.core\.netdev_rss|kernel\.(threads-max|pid_max|keys|msgmni|shmmni|sem|sched))' | sort
fi
