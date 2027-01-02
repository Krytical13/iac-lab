#!/usr/bin/env bash
# hand-built.sh: two years of hand work on one server, in one script.
#
# It stands in for the history of a real server: things a colleague typed at a
# prompt or changed in an editor, none of it written down. The Adopt guide then
# takes the server over without this file: it reads the server, not the script.
# Do not read on if you want to do that exercise blind.
#
# Run once, as root, on the hand-built VM (Ubuntu):
#   ansible intranet-01 -b -m script -a ../scripts/adopt/hand-built.sh
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

if id webedit >/dev/null 2>&1; then
  echo "hand-built: this server already has its history. Nothing done."
  exit 0
fi

# "We need a web server."
apt-get update -q
apt-get install -y -q nginx

# A network problem one Friday. The tool stayed.
apt-get install -y -q traceroute

# The site: written in an editor on the server. The default site switched off.
mkdir -p /var/www/intranet/docs
cat > /var/www/intranet/index.html <<'PAGE'
<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>Intranet</title></head>
<body>
<h1>Intranet</h1>
<p>Staff documents are under <a href="/docs/">/docs/</a>.</p>
</body>
</html>
PAGE
cat > /etc/nginx/sites-available/intranet <<'SITE'
server {
    listen 80 default_server;
    server_name intranet.lab.example;
    root /var/www/intranet;
    index index.html;

    location /docs/ {
        autoindex on;
        auth_basic "Staff documents";
        auth_basic_user_file /etc/nginx/intranet.htpasswd;
    }
}
SITE
ln -s ../sites-available/intranet /etc/nginx/sites-enabled/intranet
rm -f /etc/nginx/sites-enabled/default

# "Hide the version number." A file that belongs to the package, edited in place.
sed -i 's/# server_tokens off;/server_tokens off;/' /etc/nginx/nginx.conf

# What people put there over time. This is data, not configuration.
printf 'Office closed: 24 to 26 December.\n' > /var/www/intranet/docs/holidays.txt
printf 'Staff handbook, version 3.\n' > /var/www/intranet/docs/handbook.txt

# A password for the documents, kept in a file on the server.
# LAB VALUE: this password is public. It protects two text files in a lab.
printf 'staff:%s\n' "$(openssl passwd -apr1 -salt labsalt1 'intranet-lab-only')" > /etc/nginx/intranet.htpasswd
chown root:www-data /etc/nginx/intranet.htpasswd
chmod 0640 /etc/nginx/intranet.htpasswd

# An account for the person who edits the page, and the one command they may
# run as root.
useradd --create-home --shell /bin/bash webedit
printf 'webedit ALL=(root) NOPASSWD: /usr/bin/systemctl reload nginx\n' > /etc/sudoers.d/webedit
chmod 0440 /etc/sudoers.d/webedit
chown webedit:www-data /var/www/intranet/index.html

# A nightly copy of the documents. Typed into root's own crontab (crontab -e).
printf '15 2 * * * tar -czf /var/backups/intranet-docs.tgz -C /var/www/intranet docs\n' | crontab -

# The firewall, switched on one afternoon.
ufw allow OpenSSH >/dev/null
ufw allow 80/tcp >/dev/null
ufw --force enable >/dev/null

# The clocks on the wall show Chicago time.
timedatectl set-timezone America/Chicago

# A kernel setting, changed one slow afternoon because a forum post said so.
# Typed once at the prompt. No file holds it: it lives in memory until the
# next restart.
sysctl -q -w vm.swappiness=10

systemctl reload nginx
echo "hand-built: done. This server now has a history nobody wrote down."
