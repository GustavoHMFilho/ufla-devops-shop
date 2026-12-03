# Atividade 3 -- Automatizar de verdade

**Aluno:** Gustavo Henrique Moraes Filho (@GustavoHMFilho)
**Ambiente:** Ubuntu 24.04 no WSL2, com systemd ligado (`/etc/wsl.conf` -> `[boot] systemd=true`)

| Artefato | O que faz |
|---|---|
| `scripts/deploy.sh` | instala pacotes que faltam, cria usuário `ufla-shop`, `/etc/ufla-shop.env` (senha aleatória), papel e banco `loja`, copia o código para `/opt/ufla-shop`, cria o venv, gera o certificado, instala Nginx e units, reinicia e faz healthcheck em `/ready` (10 tentativas, 1 s) |
| `scripts/backup.sh` | `pg_dump` -> `/var/backups/ufla-shop/loja-AAAA-MM-DD-HHMM.sql.gz`, mantém os 7 mais recentes, `logger -t backup` com arquivo e tamanho; `set -euo pipefail` faz a falha do `pg_dump` derrubar o script mesmo com o `\| gzip` |
| `systemd/ufla-shop.service` | `User=ufla-shop`, `EnvironmentFile=/etc/ufla-shop.env`, uvicorn em `127.0.0.1:8000`, `Restart=on-failure`, `After=postgresql.service` |
| `systemd/ufla-shop-backup.service` / `.timer` | `Type=oneshot` rodando o `backup.sh`; timer `OnCalendar=*-*-* 03:00:00`, `Persistent=true` |
| `systemd/ufla-shop.env.example` | modelo do EnvironmentFile, **sem senha real** -- o arquivo verdadeiro só existe em `/etc` |
| `nginx/loja.conf` | 80 -> `301 https://`, 443 com TLS e HTTP/2, `proxy_pass` para `127.0.0.1:8000` com `X-Real-IP`, `X-Forwarded-For` e `X-Forwarded-Proto` |

Nenhum segredo nem certificado está versionado: a senha é gerada pelo `deploy.sh`
em `/etc/ufla-shop.env` (dono `root:ufla-shop`, modo 640) e o certificado fica em
`/etc/nginx/ssl/` (`*.pem`/`*.key` já estão no `.gitignore`).

## (a) Como rodar numa máquina limpa

Ubuntu/Debian com systemd (no WSL2, ligue o systemd e rode `wsl --shutdown` antes).

```bash
git clone https://github.com/GustavoHMFilho/ufla-devops-shop.git
cd ufla-devops-shop
git switch atividade-03
sudo bash scripts/deploy.sh
```

O script instala sozinho `python3-venv postgresql redis-server nginx openssl rsync curl`
se faltarem. Pode ser rodado quantas vezes quiser. (Os arquivos foram criados pela
interface web do GitHub, que não grava o bit de execução -- por isso `sudo bash
scripts/deploy.sh`; com `chmod +x` antes, `sudo ./scripts/deploy.sh` também funciona.)

Backup manual: `sudo systemctl start ufla-shop-backup.service`.

## (b) `systemctl status ufla-shop` depois do `kill -9`

Processo rodando como `ufla-shop` (não-root) e ouvindo só em `127.0.0.1:8000`;
de fora, só o Nginx (80 e 443):

```
$ ps -o user=,pid=,cmd= -p $(systemctl show -p MainPID --value ufla-shop)
ufla-sh+   22510 /opt/ufla-shop/.venv/bin/python3 /opt/ufla-shop/.venv/bin/uvicorn app:api --host 127.0.0.1 --port 8000 --proxy-headers --forwarded-allow-ips 127.0.0.1

$ sudo ss -ltn | grep -E ':(80|443|8000)\b'
LISTEN 0      511           0.0.0.0:443       0.0.0.0:*
LISTEN 0      511           0.0.0.0:80        0.0.0.0:*
LISTEN 0      2048        127.0.0.1:8000      0.0.0.0:*
```

```
$ sudo kill -9 22510
$ sleep 5; systemctl status ufla-shop
● ufla-shop.service - ufla-devops-shop (API FastAPI)
     Loaded: loaded (/etc/systemd/system/ufla-shop.service; enabled; preset: enabled)
     Active: active (running) since Wed 2026-12-02 21:59:51 -03; 2s ago
       Docs: https://github.com/rdurelli/ufla-devops-shop/blob/main/docs/aplicacao.md
   Main PID: 22575 (uvicorn)
      Tasks: 1 (limit: 4639)
     Memory: 42.0M (peak: 42.3M)
        CPU: 780ms
     CGroup: /system.slice/ufla-shop.service
             └─22575 /opt/ufla-shop/.venv/bin/python3 /opt/ufla-shop/.venv/bin/uvicorn app:api --host 127.0.0.1 --port 8000 --proxy-headers --forwarded-allow-ips 127.0.0.1

Dec 02 21:59:48 DESKTOP-DBRCPBF systemd[1]: ufla-shop.service: Failed with result 'signal'.
PID antes: 22510  |  PID depois: 22575
```

O systemd registrou a morte por sinal (`Failed with result 'signal'`) e, pelo
`Restart=on-failure` com `RestartSec=2`, subiu um processo novo (PID 22575) sozinho.

## (c) `curl -kI https://localhost` e `curl -I http://localhost`

```
$ curl -kI https://localhost
HTTP/2 200
server: nginx/1.24.0 (Ubuntu)
date: Thu, 03 Dec 2026 01:06:29 GMT
content-type: text/html; charset=utf-8
content-length: 1262
accept-ranges: bytes
last-modified: Thu, 03 Dec 2026 00:21:58 GMT
etag: "c080c87fa03a86be093bd0aede7e380b"
```

```
$ curl -I http://localhost
HTTP/1.1 301 Moved Permanently
Server: nginx/1.24.0 (Ubuntu)
Date: Thu, 03 Dec 2026 01:06:29 GMT
Content-Type: text/html
Content-Length: 178
Connection: keep-alive
Location: https://localhost/
```

```
$ curl -sk https://localhost/ready
{"status":"ok","banco":"ok","cache":"ok"}
```

**O que deu errado no caminho:** na primeira versão, `curl -kI https://localhost`
devolvia `HTTP/2 405` com `allow: GET`. O `-I` manda `HEAD`, e as rotas da API só
declaram `GET`. A correção ficou no Nginx: um `map` troca `HEAD` por `GET` só na
ida para a API (`proxy_method $metodo_upstream`); como a requisição original era
`HEAD`, o Nginx devolve ao cliente só os cabeçalhos.

## (d) `ls -la /var/backups/ufla-shop` depois de três backups

Para provar a rotação, antes dos três backups criei 6 arquivos **fictícios e vazios**
com datas de novembro (`loja-2026-11-01-0300.sql.gz` ... `-06-`). 6 + 3 = 9 > 7, então
os dois mais antigos tinham de sumir:

```
$ for n in 1 2 3; do sudo systemctl start ufla-shop-backup.service; sleep 61; done
$ ls -la /var/backups/ufla-shop
total 20
drwxr-x--- 2 ufla-shop ufla-shop 4096 Dec  2 22:01 .
drwxr-xr-x 3 root      root      4096 Dec  2 21:59 ..
-rw-rw-r-- 1 ufla-shop ufla-shop    0 Dec  2 21:59 loja-2026-11-03-0300.sql.gz
-rw-rw-r-- 1 ufla-shop ufla-shop    0 Dec  2 21:59 loja-2026-11-04-0300.sql.gz
-rw-rw-r-- 1 ufla-shop ufla-shop    0 Dec  2 21:59 loja-2026-11-05-0300.sql.gz
-rw-rw-r-- 1 ufla-shop ufla-shop    0 Dec  2 21:59 loja-2026-11-06-0300.sql.gz
-rw-r--r-- 1 ufla-shop ufla-shop 1590 Dec  2 21:59 loja-2026-12-02-2159.sql.gz
-rw-r--r-- 1 ufla-shop ufla-shop 1592 Dec  2 22:00 loja-2026-12-02-2200.sql.gz
-rw-r--r-- 1 ufla-shop ufla-shop 1593 Dec  2 22:01 loja-2026-12-02-2201.sql.gz
```

```
$ journalctl -t backup -n 8
Dec 02 21:59:54 DESKTOP-DBRCPBF backup[22621]: ok: /var/backups/ufla-shop/loja-2026-12-02-2159.sql.gz (4.0K)
Dec 02 22:00:55 DESKTOP-DBRCPBF backup[22643]: rotacao: removido loja-2026-11-01-0300.sql.gz
Dec 02 22:00:55 DESKTOP-DBRCPBF backup[22647]: ok: /var/backups/ufla-shop/loja-2026-12-02-2200.sql.gz (4.0K)
Dec 02 22:01:57 DESKTOP-DBRCPBF backup[22670]: rotacao: removido loja-2026-11-02-0300.sql.gz
Dec 02 22:01:57 DESKTOP-DBRCPBF backup[22674]: ok: /var/backups/ufla-shop/loja-2026-12-02-2201.sql.gz (4.0K)
```

Timer instalado e ativo:

```
$ systemctl list-timers ufla-shop-backup.timer
NEXT                            LEFT LAST PASSED UNIT                   ACTIVATES
Thu 2026-12-03 03:00:00 -03 4h 57min -         - ufla-shop-backup.timer ufla-shop-backup.service

1 timers listed.
```

## (e) Idempotência: duas execuções seguidas do `deploy.sh`

Final da **1ª execução** (máquina limpa; a saída do `apt-get` foi omitida):

```
[deploy] instalando pacotes: python3-venv postgresql redis-server nginx
...
[deploy] usuario ufla-shop criado
[deploy] /etc/ufla-shop.env criado a partir do exemplo, com senha aleatoria
[deploy] papel loja criado
[deploy] banco loja criado
[deploy] venv criado
[deploy] dependencias Python em dia
[deploy] certificado autoassinado gerado em /etc/nginx/ssl
[deploy] nginx configurado
[deploy] units instaladas; ufla-shop reiniciado; timer de backup ativo
[deploy] tentativa 1: /ready -> 000
[deploy] healthcheck OK na tentativa 2: /ready -> 200
codigo de saida: 0
```

**2ª execução**, logo em seguida -- nada é recriado, e o script termina com 0:

```
[deploy] pacotes do sistema ja instalados
[deploy] usuario ufla-shop ja existe
[deploy] /etc/ufla-shop.env ja existe -- mantido
[deploy] papel loja ja existe
[deploy] banco loja ja existe
[deploy] dependencias Python em dia
[deploy] certificado ja existe -- mantido
[deploy] nginx configurado
[deploy] units instaladas; ufla-shop reiniciado; timer de backup ativo
[deploy] tentativa 1: /ready -> 000
[deploy] healthcheck OK na tentativa 2: /ready -> 200
codigo de saida: 0
```

O `tentativa 1: /ready -> 000` é esperado: o script acabou de reiniciar o serviço e o
uvicorn ainda não abriu a porta; na segunda tentativa, 1 s depois, `/ready` já
responde 200 com banco e cache ok. Uma 3ª execução (depois da correção do Nginx)
também terminou com código 0 e as mesmas linhas "ja existe".
