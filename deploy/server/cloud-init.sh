#!/bin/bash
# First-boot setup for a new Oracle VM: paste this file into
# Create instance → Advanced options → Management → Initialization script.
# It runs bootstrap.sh and install.sh as on a manual setup (README.md, step 3),
# so the server comes up with Docker, the firewall, Caddy and Postgres, and the
# API once backend/ is on the branch. Progress: /var/log/cricket-setup.log
# (sudo tail -f /var/log/cricket-setup.log after SSH-ing in).
set -eux
exec > >(tee -a /var/log/cricket-setup.log) 2>&1
BRANCH=main
USER_NAME=ubuntu
REPO_URL=https://github.com/fawadeqbal/cricket-club-app.git
home=$(getent passwd "$USER_NAME" | cut -d: -f6)
[ -d "$home/cricket-club-app/.git" ] || sudo -u "$USER_NAME" git clone --branch "$BRANCH" "$REPO_URL" "$home/cricket-club-app"
LOGIN_USER="$USER_NAME" bash "$home/cricket-club-app/deploy/server/bootstrap.sh"
# sg: the docker group was only just added to this user.
sudo -u "$USER_NAME" -H env BRANCH="$BRANCH" sg docker -c "bash $home/cricket-club-app/deploy/server/install.sh"
echo "cricket setup finished"
