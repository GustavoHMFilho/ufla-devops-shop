#!/usr/bin/env bash
#
# backup.sh -- Atividade 3, DevOps na Pratica (DCC/UFLA)
#
# pg_dump do banco da loja, comprimido e datado, mantendo os 7 mais recentes.
# Roda pelo ufla-shop-backup.service (usuario ufla-shop), que carrega
# DATABASE_URL de /etc/ufla-shop.env -- nenhuma senha neste arquivo.
#
#   Manual:  sudo systemctl start ufla-shop-backup.service
#
# Saida: 0 se o dump foi gravado; diferente de 0 se qualquer etapa falhou
# (o pipefail impede que o gzip "engula" a falha do pg_dump).
set -euo pipefail

DESTINO="${BACKUP_DIR:-/var/backups/ufla-shop}"
MANTER="${BACKUP_KEEP:-7}"
: "${DATABASE_URL:?DATABASE_URL nao definida (vem de /etc/ufla-shop.env)}"

ARQUIVO="$DESTINO/loja-$(date +%Y-%m-%d-%H%M).sql.gz"
PARCIAL="$ARQUIVO.parcial"

falhou() { logger -t backup -p user.err "FALHOU: backup nao gerado (linha $1)"; }
trap 'falhou $LINENO' ERR
trap 'rm -f -- "${PARCIAL:?}"' EXIT

mkdir -p "$DESTINO"

# grava num arquivo parcial e so renomeia no fim: um dump pela metade
# nunca fica com cara de backup bom
pg_dump --no-owner --no-privileges "$DATABASE_URL" | gzip -9 > "$PARCIAL"
mv "$PARCIAL" "$ARQUIVO"

# rotacao: o nome e datado, entao ordem alfabetica = ordem cronologica
find "$DESTINO" -maxdepth 1 -type f -name 'loja-*.sql.gz' -printf '%f\n' \
    | sort -r \
    | tail -n +"$((MANTER + 1))" \
    | while read -r antigo; do
        rm -f -- "${DESTINO:?}/${antigo:?}"
        logger -t backup "rotacao: removido $antigo"
      done

TAMANHO="$(du -h "$ARQUIVO" | cut -f1)"
logger -t backup "ok: $ARQUIVO ($TAMANHO)"
echo "backup gerado: $ARQUIVO ($TAMANHO)"
