#!/usr/bin/env bash
# Deploys the shop: tests, builds, uploads, then checks it answers.
set -euo pipefail

ENVIRONMENT="${1:-staging}"
VERSION="$(git describe --tags --always)"
HOST="shop-${ENVIRONMENT}.example.com"

echo "Deploying ${VERSION} to ${ENVIRONMENT}"

make test
make build VERSION="${VERSION}"

rsync -az --delete build/ "deploy@${HOST}:/srv/shop/releases/${VERSION}/"
ssh "deploy@${HOST}" "ln -sfn /srv/shop/releases/${VERSION} /srv/shop/current && systemctl restart shop"

for attempt in 1 2 3 4 5; do
    if curl -fsS "https://${HOST}/health" > /dev/null; then
        echo "Healthy after ${attempt} attempt(s)"
        exit 0
    fi
    sleep $((attempt * 2))
done

echo "Not healthy, rolling back" >&2
ssh "deploy@${HOST}" "ls -1dt /srv/shop/releases/* | sed -n 2p | xargs -I{} ln -sfn {} /srv/shop/current"
exit 1
