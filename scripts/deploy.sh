#!/usr/bin/env bash
#
# deploy.sh -- Atividade 3, DevOps na Pratica (DCC/UFLA)
#
# Deixa o ufla-devops-shop no ar como servico Linux: usuario de sistema,
# codigo em /opt/ufla-shop, venv, PostgreSQL + Redis, units do systemd,
# timer de backup e Nginx com TLS na frente.
#
#   Uso (a partir da raiz do repositorio):  sudo ./scripts/deploy.sh
#
# Idempotente: rodar de novo nao duplica usuario, banco, certificado nem
# configuracao -- so sincroniza o codigo e reinicia o servico.
# Alvo: Ubuntu/Debian com systemd (inclusive WSL2 com systemd ligado).
set -euo pipefail

# --- precisa de root -------------------------------------------------------
if [ "$(id -u)" -ne 0 ]; then
    exec sudo bash "$0" "$@"
fi

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_USER="ufla-shop"
APP_DIR="/opt/ufla-shop"
ENV_FILE="/etc/ufla-shop.env"
ENV_EXAMPLE="/etc/ufla-shop.env.example"
BACKUP_DIR="/var/backups/ufla-shop"
SSL_DIR="/etc/nginx/ssl"
DB_NAME="loja"
DB_USER="loja"

log() { printf '[deploy] %s\n' "$*"; }

# --- 1. pacotes do sistema (so instala o que falta) ------------------------
PACOTES=(python3-venv postgresql redis-server nginx openssl rsync curl)
FALTANDO=()
for p in "${PACOTES[@]}"; do
    dpkg -s "$p" >/dev/null 2>&1 || FALTANDO+=("$p")
done
if [ "${#FALTANDO[@]}" -gt 0 ]; then
    log "instalando pacotes: ${FALTANDO[*]}"
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${FALTANDO[@]}"
else
    log "pacotes do sistema ja instalados"
fi
systemctl enable --now postgresql redis-server >/dev/null 2>&1

# --- 2. usuario de sistema -------------------------------------------------
if id -u "$APP_USER" >/dev/null 2>&1; then
    log "usuario $APP_USER ja existe"
else
    useradd --system --home-dir "$APP_DIR" --shell /usr/sbin/nologin "$APP_USER"
    log "usuario $APP_USER criado"
fi

# --- 3. segredos: /etc/ufla-shop.env (nunca no repositorio) ---------------
install -m 644 "$REPO_DIR/systemd/ufla-shop.env.example" "$ENV_EXAMPLE"
if [ ! -f "$ENV_FILE" ]; then
    senha="$(openssl rand -hex 16)"
    sed "s/TROQUE-ESTA-SENHA/$senha/" "$ENV_EXAMPLE" > "$ENV_FILE"
    log "$ENV_FILE criado a partir do exemplo, com senha aleatoria"
else
    log "$ENV_FILE ja existe -- mantido"
fi
chown root:"$APP_USER" "$ENV_FILE"
chmod 640 "$ENV_FILE"

# a senha e lida do proprio EnvironmentFile: ele e a unica fonte de verdade
DB_PASS="$(sed -n "s|^DATABASE_URL=postgresql://$DB_USER:\([^@]*\)@.*|\1|p" "$ENV_FILE")"
if [ -z "$DB_PASS" ]; then
    log "ERRO: DATABASE_URL invalida em $ENV_FILE"
    exit 1
fi

# --- 4. banco: papel e base (cria se faltar, alinha a senha sempre) --------
psql_pg() { (cd / && sudo -u postgres psql -v ON_ERROR_STOP=1 -qtAc "$1"); }
if [ "$(psql_pg "SELECT 1 FROM pg_roles WHERE rolname='$DB_USER'")" = "1" ]; then
    log "papel $DB_USER ja existe"
else
    psql_pg "CREATE ROLE $DB_USER LOGIN"
    log "papel $DB_USER criado"
fi
psql_pg "ALTER ROLE $DB_USER WITH PASSWORD '$DB_PASS'"
if [ "$(psql_pg "SELECT 1 FROM pg_database WHERE datname='$DB_NAME'")" = "1" ]; then
    log "banco $DB_NAME ja existe"
else
    psql_pg "CREATE DATABASE $DB_NAME OWNER $DB_USER"
    log "banco $DB_NAME criado"
fi

# --- 5. codigo em /opt/ufla-shop + venv ------------------------------------
install -d -o "$APP_USER" -g "$APP_USER" "$APP_DIR" "$APP_DIR/scripts"
rsync -a --delete --exclude '__pycache__' "$REPO_DIR/app/" "$APP_DIR/app/"
rsync -a --delete "$REPO_DIR/static/" "$APP_DIR/static/"
install -m 644 "$REPO_DIR/requirements.txt" "$APP_DIR/requirements.txt"
install -m 755 "$REPO_DIR/scripts/backup.sh" "$APP_DIR/scripts/backup.sh"
chown -R "$APP_USER":"$APP_USER" "$APP_DIR"

if [ ! -x "$APP_DIR/.venv/bin/python" ]; then
    sudo -u "$APP_USER" python3 -m venv "$APP_DIR/.venv"
    log "venv criado"
fi
sudo -u "$APP_USER" "$APP_DIR/.venv/bin/pip" install -q --disable-pip-version-check \
    -r "$APP_DIR/requirements.txt"
log "dependencias Python em dia"

install -d -o "$APP_USER" -g "$APP_USER" -m 750 "$BACKUP_DIR"

# --- 6. certificado autoassinado (so gera se nao existir) ------------------
install -d -m 755 "$SSL_DIR"
if [ ! -f "$SSL_DIR/loja.key" ] || [ ! -f "$SSL_DIR/loja.crt" ]; then
    openssl req -x509 -nodes -newkey rsa:2048 -days 365 \
        -keyout "$SSL_DIR/loja.key" -out "$SSL_DIR/loja.crt" \
        -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
        2>/dev/null
    chmod 600 "$SSL_DIR/loja.key"
    log "certificado autoassinado gerado em $SSL_DIR"
else
    log "certificado ja existe -- mantido"
fi

# --- 7. Nginx ----------------------------------------------------------------
if [ -d /etc/nginx/sites-available ]; then
    install -m 644 "$REPO_DIR/nginx/loja.conf" /etc/nginx/sites-available/loja.conf
    ln -sfn /etc/nginx/sites-available/loja.conf /etc/nginx/sites-enabled/loja.conf
    rm -f /etc/nginx/sites-enabled/default
else
    install -m 644 "$REPO_DIR/nginx/loja.conf" /etc/nginx/conf.d/loja.conf
fi
nginx -t -q
systemctl enable nginx >/dev/null 2>&1
systemctl reload-or-restart nginx
log "nginx configurado"

# --- 8. systemd: servico + backup + timer ------------------------------------
for unit in ufla-shop.service ufla-shop-backup.service ufla-shop-backup.timer; do
    install -m 644 "$REPO_DIR/systemd/$unit" "/etc/systemd/system/$unit"
done
systemctl daemon-reload
systemctl enable ufla-shop.service >/dev/null 2>&1
systemctl restart ufla-shop.service
systemctl enable --now ufla-shop-backup.timer >/dev/null 2>&1
log "units instaladas; ufla-shop reiniciado; timer de backup ativo"

# --- 9. healthcheck: /ready ate 10 vezes, 1s de intervalo ---------------------
for i in $(seq 1 10); do
    codigo="$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8000/ready || true)"
    if [ "$codigo" = "200" ]; then
        log "healthcheck OK na tentativa $i: /ready -> 200"
        exit 0
    fi
    log "tentativa $i: /ready -> ${codigo:-sem resposta}"
    sleep 1
done
log "ERRO: /ready nao respondeu 200 em 10 tentativas"
journalctl -u ufla-shop -n 20 --no-pager || true
exit 1
