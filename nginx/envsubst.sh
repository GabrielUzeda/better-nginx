#!/bin/sh
# ----------------------------------------------------
# Docker Entrypoint Helper: Environment Variable Substitution
# Processes template files in /etc/nginx/templates/ and substitutes
# defined variables (${DOMAIN}, ${DOMAIN_API}, ${LETSENCRYPT_EMAIL})
# into rendered configuration files inside /etc/nginx/conf.d/.
# ----------------------------------------------------
set -e

for f in /etc/nginx/templates/*.template; do
  [ -f "$f" ] || continue
  out="/etc/nginx/conf.d/$(basename "${f%.template}")"

  envsubst '${DOMAIN} ${DOMAIN_API} ${LETSENCRYPT_EMAIL}' \
    < "$f" > "$out"

  echo "Processed $f -> $out"
done