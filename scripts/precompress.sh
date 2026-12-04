#!/usr/bin/env bash
# Gera .gz nível 9 ao lado de cada arquivo comprimível, para o gzip_static do nginx.
# Uso: scripts/precompress.sh [dir ...]                      (padrão: files/)
#      MIN_SAVINGS=5 scripts/precompress.sh files/astraldev  # % mínima para manter o .gz
# Idempotente: pula quando o .gz é mais novo que a origem; descarta .gz que não compensa.
# Só cria arquivo novo (gzip -c > x.gz), nunca reescreve a origem — seguro em hardlinks.
set -euo pipefail

MIN_SAVINGS=${MIN_SAVINGS:-5}
dirs=("${@:-files}")

made=0; kept=0; dropped=0; saved=0

compressible() {
  case "${1,,}" in
    *.html|*.htm|*.css|*.js|*.mjs|*.cjs|*.json|*.svg|*.xml|*.txt|*.vtt|*.wasm|*.webmanifest|*.ttf|*.otf)
      return 0 ;;
  esac
  return 1
}

for dir in "${dirs[@]}"; do
  [[ -d "$dir" ]] || { echo "precompress: diretório inexistente: $dir" >&2; continue; }
  while IFS= read -r -d '' src; do
    compressible "$src" || continue
    gz="$src.gz"
    if [[ -f "$gz" && "$gz" -nt "$src" ]]; then kept=$((kept+1)); continue; fi
    orig=$(stat -c %s "$src")
    tmp="$(mktemp "$src.gz.XXXXXX")"
    if ! gzip -9 -c "$src" > "$tmp"; then rm -f "$tmp"; continue; fi
    new=$(stat -c %s "$tmp")
    if [[ $orig -gt 0 ]] && (( (orig - new) * 100 >= orig * MIN_SAVINGS )); then
      chmod 0644 "$tmp"   # mktemp cria 0600; o worker do nginx (user nginx) precisa ler
      mv "$tmp" "$gz"
      made=$((made+1)); saved=$((saved + orig - new))
    else
      rm -f "$tmp" "$gz"   # não compensa: sem .gz o nginx cai no gzip dinâmico
      dropped=$((dropped+1))
    fi
  done < <(find "$dir" -type f ! -name '*.gz' -print0 2>/dev/null)
done

echo "precompress: gerados=$made mantidos=$kept descartados=$dropped economia=$((saved/1024))KB"
