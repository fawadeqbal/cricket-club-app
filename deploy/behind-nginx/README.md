# The API on a server that already runs other apps

For a server like pingcrood-server: several apps in Docker, one nginx container
(`chat-nest-nginx`) in front of all of them on ports 80 and 443, certificates
from certbot on the host. The cricket API and its own PostgreSQL join them
without changing anything of the other apps:

```
internet ──443──▶ chat-nest-nginx ──(network chat-nest-backend_default)──▶ cricket-api:3000
                                                                          │ (private network "app")
                                                                          ▼
                                                                   cricket-postgres:5432
```

* **Names**: the API joins nginx's network, where other apps already answer to
  `api`, `postgres` and `redis`, so everything here is `cricket-…`.
* **Limits**: PostgreSQL gets 512 MB and the API 640 MB at most, one CPU each
  (`PG_MEM_LIMIT`, `API_MEM_LIMIT`, `PG_CPUS`, `API_CPUS` in `.env`).
* **No new ports**: nginx reaches the API on the Docker network. PostgreSQL is
  only on `127.0.0.1:5436`, for SSH tunnels.
* **Data**: Docker volumes `cricket-app_postgres` (the database) and
  `cricket-app_storage` (logos, receipts, support files).

| Path | What |
|---|---|
| `/opt/cricket-app/.env` | settings and secrets (mode 600, made by install.sh) |
| `/opt/cricket-app/docker-compose.yml` | copied from here by install.sh |
| `/opt/cricket-app/src/` | the repository (only `backend/`, `deploy/`, `relay/` and `web_public/pub/`) |
| `/var/backups/cricket/` | nightly backups, 14 days |

## First install

1. **DNS**: an A record for the API's name (e.g. `api.cricket.fawadiqbal.dev`)
   to the server's address.
2. **The API and its database** (as `opc`; a few minutes, mostly the build):

   ```sh
   curl -fsSL https://raw.githubusercontent.com/fawadeqbal/cricket-club-app/main/deploy/behind-nginx/install.sh -o /tmp/cricket-install.sh
   API_URL=https://api.cricket.fawadiqbal.dev BRANCH=main bash /tmp/cricket-install.sh
   ```

   It writes `.env` with new random secrets, builds the image, starts
   PostgreSQL, migrates, starts the API, checks `/health/ready` and installs
   the nightly backup (`cricket-backup.timer`).
3. **HTTPS certificate**, the way the server's other certificates are made:
   certbot's standalone mode, which stops nginx for a few seconds (every site
   on the server is down meanwhile). Use the same hooks as the other
   certificates (`grep hook /etc/letsencrypt/renewal/*.conf`), so the nightly
   renewal treats this one like the rest:

   ```sh
   sudo certbot certonly --standalone --non-interactive -d api.cricket.fawadiqbal.dev \
     --pre-hook "docker stop chat-nest-nginx" --post-hook "docker start chat-nest-nginx"
   ```
4. **The nginx site**:

   ```sh
   /opt/cricket-app/src/deploy/behind-nginx/nginx-site.sh add api.cricket.fawadiqbal.dev
   curl -s https://api.cricket.fawadiqbal.dev/health/ready
   ```

   It adds two server blocks between marker lines at the end of
   `/home/opc/chat-nest-backend/nginx/nginx.conf`, tests the whole config
   inside the container before the live file changes, keeps the old file
   beside it (`nginx.conf.before-cricket-…`), then reloads nginx (no
   downtime). `nginx-site.sh remove` takes the site out the same way;
   `nginx-site.sh show <domain>` prints it.

## Updates

```sh
bash /opt/cricket-app/src/deploy/behind-nginx/install.sh            # same branch
BRANCH=main bash /opt/cricket-app/src/deploy/behind-nginx/install.sh  # another branch
```

Pulls the code, rebuilds, migrates and restarts the API (a few seconds of
downtime for the API only). `.env` and the data stay.

## Day to day

```sh
cd /opt/cricket-app
docker compose ps                     # both should say healthy
docker compose logs -f cricket-api    # the API's log (sign-in codes too, with MAIL_DRIVER=log)
docker compose up -d                  # after changing .env
sudo cricket-backup                   # a backup now
bash src/deploy/behind-nginx/load-test.sh   # how many requests a second the API answers here
```

Restore a backup:

```sh
docker exec -i cricket-postgres pg_restore -U cricket -d cricket --clean --if-exists < /var/backups/cricket/cricket-<date>.dump
docker exec -i cricket-api tar -C /data -xzf - < /var/backups/cricket/storage-<date>.tar.gz
```

## Scheduled jobs and the switch

The API's scheduled jobs (match reminders, sweeps, ending stale Facebook
lives) run only once the switch has made it the live backend
(`app_settings.backend = api`). Until then Supabase's own cron jobs do that
work, so copying the data here for a rehearsal never sends anyone a second
reminder.

To copy from Supabase (a rehearsal, or the switch itself), the API needs
Supabase's database address, its secret key and its URL. This asks for the
secret parts without showing them, checks each works, saves them in `.env`
with Supabase's CA certificate beside it, and restarts the API:

```sh
ssh -t pingcrood-server 'bash /opt/cricket-app/src/deploy/behind-nginx/set-supabase.sh'
```

A rehearsal copy (Supabase is only read; scheduled jobs here keep waiting):

```sh
cd /opt/cricket-app
docker compose run --rm -T -v $PWD/supabase-ca.crt:/run/supabase-ca.crt:ro cricket-api node dist/database/copy-from-supabase.js --replace
```

Before the switch, also fill in the other commented lines at the end of
`.env` (GitHub token, relay secret, Facebook, Firebase, SMTP), then use the
one switch from this folder (see `backend/README.md`, "Moving off Supabase"):

```sh
/opt/cricket-app/src/deploy/behind-nginx/switch.sh check https://api.cricket.fawadiqbal.dev
/opt/cricket-app/src/deploy/behind-nginx/switch.sh api https://api.cricket.fawadiqbal.dev
```

A fresh start, when Supabase holds nothing worth keeping (no real users yet):
add `--fresh`. Nothing is copied: the API starts on its own database as it is,
and no Supabase settings are needed. Set `RELAY_URL` in `.env` to the camera
relay's address (a new database has none; `RELAY_STUDIO=0` leaves the
relay's studio off). Supabase is left running as it is unless
`SUPABASE_DB_URL` is set, in which case it is also made read-only and tells
phones to move.

```sh
/opt/cricket-app/src/deploy/behind-nginx/switch.sh check https://api.cricket.fawadiqbal.dev --fresh
/opt/cricket-app/src/deploy/behind-nginx/switch.sh api https://api.cricket.fawadiqbal.dev --fresh
```

People then sign up again on the API (the emailed code needs SMTP in `.env`).
Once you have signed in, make yourself the admin panel's owner:

```sh
cd /opt/cricket-app
docker compose exec -T cricket-postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"' <<'SQL'
insert into platform_admins (user_id, role)
select id, 'owner' from auth.users where email = lower('you@example.com')
on conflict (user_id) do update set role = excluded.role;
SQL
```

The camera relay on this server switches with its own
`/opt/cricket-relay/switch-backend.sh`, which the switch runs; the API's
`.env` needs the relay's `RELAY_SECRET`. For a relay on another server, give
`RELAY_SSH=user@relay-host`, or add `--skip-relay` and switch it there.

## Taking it away

```sh
/opt/cricket-app/src/deploy/behind-nginx/nginx-site.sh remove
cd /opt/cricket-app && docker compose down          # add -v to delete the data too
sudo systemctl disable --now cricket-backup.timer
```
