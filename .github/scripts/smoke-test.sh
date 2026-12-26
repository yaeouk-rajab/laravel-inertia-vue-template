#!/usr/bin/env bash
# Runs the built production images together (PHP-FPM behind Caddy, plus the
# queue worker) against a real Postgres and Redis: migrates, creates a user, logs
# in through Caddy, then checks every container shuts down cleanly.
#
# usage: smoke-test.sh <app-image> <web-image>
#
# Run from the repository root. Needs only Docker, with port 8080 free. The
# containers talk over a private network under the host name the Caddyfile
# expects (`app`). They are removed on exit, after their logs are printed.
set -euo pipefail

app="${1:?app image}"
web="${2:?web image}"
network=starter-app-smoke
url=http://localhost:8080
export SMOKE_EMAIL=smoke@example.com
export SMOKE_PASSWORD=smoke-test-password-not-for-production
jar="$(mktemp)"

# Database passwords are the local-only ones docker/postgres/init creates.
app_env=(
  -e APP_ENV=production -e APP_DEBUG=false -e APP_NAME=starter_app -e "APP_URL=$url"
  -e "APP_KEY=base64:$(head -c 32 /dev/urandom | base64)" # throwaway, new on every run
  -e DB_CONNECTION=pgsql -e DB_HOST=postgres -e DB_DATABASE=starter_app
  -e DB_USERNAME=starter_app_app -e DB_PASSWORD=starter_app_app_local_only
  -e REDIS_CLIENT=predis -e REDIS_HOST=redis
  -e SESSION_DRIVER=redis -e CACHE_STORE=redis -e QUEUE_CONNECTION=redis
  -e LOG_CHANNEL=stderr
)

cleanup() {
  for c in starter-app-smoke-app starter-app-smoke-web starter-app-smoke-worker; do
    echo "--- $c logs"
    docker logs "$c" 2>&1 || true
  done
  docker rm -fv starter-app-smoke-app starter-app-smoke-web starter-app-smoke-worker \
    starter-app-smoke-db starter-app-smoke-redis >/dev/null 2>&1 || true
  docker network rm "$network" >/dev/null 2>&1 || true
  rm -f "$jar"
}
trap cleanup EXIT

fail() {
  echo "::error::$1"
  exit 1
}

# wait_for <command...>: retries for up to a minute.
wait_for() {
  for _ in $(seq 1 30); do
    if "$@" >/dev/null 2>&1; then return 0; fi
    sleep 2
  done
  return 1
}

docker network create "$network" >/dev/null
docker run -d --name starter-app-smoke-db --network "$network" --network-alias postgres \
  -e POSTGRES_PASSWORD=postgres_superuser_local_only \
  -v "$PWD/docker/postgres/init:/docker-entrypoint-initdb.d:ro" \
  mirror.gcr.io/library/postgres:17 >/dev/null
docker run -d --name starter-app-smoke-redis --network "$network" --network-alias redis \
  mirror.gcr.io/library/redis:7-alpine >/dev/null
# -h forces TCP, which opens only after the init scripts have run.
wait_for docker exec starter-app-smoke-db pg_isready -q -h 127.0.0.1 -U postgres ||
  fail "PostgreSQL never became ready"

# The one-shot migrate job from docker-compose.prod.yml.
docker run --rm --network "$network" --entrypoint php "${app_env[@]}" \
  -e DB_MIGRATOR_HOST=postgres -e DB_MIGRATOR_DATABASE=starter_app \
  -e DB_MIGRATOR_USERNAME=starter_app_migrator \
  -e DB_MIGRATOR_PASSWORD=starter_app_migrator_local_only \
  "$app" artisan migrate --database=pgsql_migrator --force

docker run -d --name starter-app-smoke-app --network "$network" --network-alias app \
  "${app_env[@]}" "$app" >/dev/null
# As in docker-compose.prod.yml, the worker is stopped with SIGTERM.
docker run -d --name starter-app-smoke-worker --network "$network" --stop-signal SIGTERM \
  "${app_env[@]}" "$app" php artisan queue:work --tries=3 >/dev/null
docker run -d --name starter-app-smoke-web --network "$network" -p 8080:80 "$web" >/dev/null
wait_for curl -fsS "$url/up" || fail "the application never became ready"

# There is no registration page, so create the user as an operator would.
# shellcheck disable=SC2016 # PHP code, not shell variables
docker exec --user www-data -e HOME=/tmp -e SMOKE_EMAIL -e SMOKE_PASSWORD starter-app-smoke-app \
  php artisan tinker --execute='App\Models\User::forceCreate(["name" => "Smoke Test",
    "email" => getenv("SMOKE_EMAIL"),
    "password" => Illuminate\Support\Facades\Hash::make(getenv("SMOKE_PASSWORD"))]);'

# xsrf: the CSRF token from the cookie jar, URL-decoded.
xsrf() {
  local token
  token="$(awk '$6 == "XSRF-TOKEN" { print $7 }' "$jar")"
  echo "${token//%3D/=}"
}

# login <password>: prints the status code of a JSON login request.
login() {
  curl -sS -o /dev/null -w '%{http_code}' -b "$jar" -c "$jar" "$url/login" \
    -H "X-XSRF-TOKEN: $(xsrf)" -H 'Accept: application/json' -H 'Content-Type: application/json' \
    --data "{\"email\":\"$SMOKE_EMAIL\",\"password\":\"$1\"}"
}

page="$(curl -fsS -c "$jar" "$url/login")"
asset="$(grep -o '/build/assets/[^"]*\.js' <<<"$page" | head -n1)"
[ -n "$asset" ] || fail "the login page referenced no built script"
curl -fsS -o /dev/null "$url$asset" || fail "Caddy did not serve $asset"
curl -fsS -o /dev/null "$url/widget.js" || fail "Caddy did not serve the widget bundle"

code="$(login wrong-password)"
[ "$code" = 422 ] || fail "a wrong password got $code"
code="$(curl -sS -o /dev/null -w '%{http_code}' -b "$jar" -c "$jar" "$url/dashboard")"
[ "$code" = 302 ] || fail "the dashboard answered $code without a login"

sleep 3 # the failed attempt starts a two-second lockout
code="$(login "$SMOKE_PASSWORD")"
[ "$code" = 200 ] || fail "login got $code"
page="$(curl -fsS -b "$jar" -c "$jar" "$url/dashboard")"
grep -qF "$SMOKE_EMAIL" <<<"$page" || fail "the dashboard did not show the signed-in user"
echo "logged in through Caddy and loaded the dashboard"

[ "$(docker inspect -f '{{.State.Running}}' starter-app-smoke-worker)" = true ] ||
  fail "the queue worker stopped"

for c in starter-app-smoke-web starter-app-smoke-worker starter-app-smoke-app; do
  docker stop --time 20 "$c" >/dev/null
  exit_code=$(docker inspect -f '{{.State.ExitCode}}' "$c")
  [ "$exit_code" = 0 ] || fail "$c exited with code $exit_code on shutdown"
done
