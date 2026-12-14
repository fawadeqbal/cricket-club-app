#!/usr/bin/env bash
# A short load test of the API from inside the server, so the internet isn't
# what gets measured:
#   bash load-test.sh                          20 s per path, 50 connections
#   PATHS="/v1/public/..." bash load-test.sh   other paths (GET, no sign-in)
# It runs autocannon in a throwaway Node container on the API's private
# network. Each request comes from a different made-up client address, so the
# per-person rate limit doesn't count the whole test as one person.
set -euo pipefail
DURATION=${DURATION:-20}
CONNECTIONS=${CONNECTIONS:-50}
PATHS=${PATHS:-/health /v1/settings}

echo "Straight to the API: $CONNECTIONS connections, $DURATION s per path"
docker run --rm -i --network cricket-app_app \
  -e DURATION="$DURATION" -e CONNECTIONS="$CONNECTIONS" -e PATHS="$PATHS" \
  node:22-bookworm-slim sh -c 'cd /tmp && npm i -s --no-audit --no-fund autocannon@8 >/dev/null 2>&1 && node --input-type=module -' <<'EOF'
import { createRequire } from 'node:module';
const autocannon = createRequire('/tmp/')('autocannon');
const ip = () => `100.${(Math.random() * 64) | 0}.${(Math.random() * 256) | 0}.${(Math.random() * 256) | 0}`;
for (const path of process.env.PATHS.split(/\s+/).filter(Boolean)) {
  const r = await autocannon({
    url: 'http://cricket-api:3000' + path,
    connections: Number(process.env.CONNECTIONS),
    duration: Number(process.env.DURATION),
    requests: [{ setupRequest: (req) => ({ ...req, headers: { ...req.headers, 'x-forwarded-for': ip() } }) }],
  });
  console.log(
    `${path}: ${Math.round(r.requests.average)} requests/s, ` +
      `latency p50 ${r.latency.p50} ms, p99 ${r.latency.p99} ms, ` +
      `${r.non2xx} not 2xx, ${r.errors} errors, ${r.timeouts} timeouts`,
  );
}
EOF
docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}' cricket-api cricket-postgres
