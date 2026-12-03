# Atividade 4 -- Containerizar a aplicação

**Aluno:** Gustavo Henrique Moraes Filho (@GustavoHMFilho)
**Ambiente:** Ubuntu 24.04 no WSL2 + Docker Desktop (amd64)

Entregáveis: `Dockerfile` (multi-stage, `python:3.12-alpine` nos dois estágios, usuário
`loja` UID 10001, `CMD` em forma exec, `HEALTHCHECK` em `/health`) e `.dockerignore`.

## 1. Antes e depois

`v1` é a primeira versão que funcionou; `v2` é o passo intermediário; `1.0` é a entrega.

```
$ docker images ufla-shop
IMAGE           ID             DISK USAGE   CONTENT SIZE   EXTRA
ufla-shop:1.0   b91e10b917b9        117MB         26.8MB
ufla-shop:v1    a405ba2072d2        276MB         71.8MB
ufla-shop:v2    25ea19498138        254MB         60.1MB
```

| Versão | O que é | Tamanho em disco |
|---|---|---|
| **v1** -- antes | `FROM python:3.12-slim`, `COPY . .`, `pip install`, sem `.dockerignore`, rodando como root | **276 MB** |
| v2 | multi-stage em `slim` + `.dockerignore` (só `app/`, `static/` e o venv chegam ao estágio final) | 254 MB |
| **1.0** -- depois | multi-stage em `alpine`, sem `pip`/`setuptools`/`__pycache__` no venv, não-root, HEALTHCHECK | **117 MB** |

O Docker Desktop deste computador usa o *containerd image store*, e por isso o
`docker images` mostra duas colunas: `DISK USAGE` (descompactado, o que ocupa no disco)
e `CONTENT SIZE` (as camadas comprimidas). O `docker image inspect --format '{{.Size}}'`
nesse modo devolve o tamanho comprimido (`27M`). A meta de 150 MB é cumprida pelos dois
critérios: **117 MB descompactada**, 27 MB comprimida.

A v1 com `COPY . .` levou para dentro da imagem tudo o que estava na pasta -- `.git`,
`tests`, `docs`, `alunos`, `analises`, `ambiente.txt`, o próprio `Dockerfile`:

```
$ docker run --rm ufla-shop:v1 ls -a /app
.
..
.dockerignore
.git
.github
.gitignore
Dockerfile
README.md
alunos
ambiente.txt
analises
app
docs
pyproject.toml
requirements-dev.txt
requirements.txt
scripts
static
tests
```

A final só tem o que roda:

```
$ docker run --rm ufla-shop:1.0 ls -a
.
..
app
static
```

## 2. O que mudou, e quanto cada mudança economizou

Camadas relevantes (`docker history`, tamanho descompactado):

| Camada | v1 | v2 | 1.0 |
|---|---|---|---|
| Sistema base (Debian `trixie` → Alpine 3.24) | 87,7 MB | 87,7 MB | 9,1 MB |
| Dependências de sistema da imagem `python` | 4,9 MB | 4,9 MB | 2,8 MB |
| CPython 3.12 | 41,4 MB | 41,4 MB | 44,1 MB |
| Dependências Python | 69,5 MB (`pip install` direto) | 59,8 MB (venv) | 33,8 MB (venv) |
| Código (`COPY`) | 823 kB (`COPY . .`) | 78 kB (`app/` + `static/`) | 78 kB |
| Usuário `loja` + `/dados` | -- | -- | 37 kB |

1. **Multi-stage + venv + `.dockerignore` (v1 → v2: 276 → 254 MB).** O `pip install` passa a
   rodar num estágio de build com `--no-cache-dir`, e só o `/opt/venv` pronto é copiado
   para o estágio final: as dependências caíram de 69,5 para 59,8 MB (~10 MB eram cache e
   metadados do pip). O `.dockerignore` tirou o `.git`, os testes e as entregas das outras
   atividades: o `COPY` caiu de 823 kB para 78 kB. **Pouco**, e é a lição do enunciado:
   o grosso do peso está na base, não no código.
2. **Trocar a base para `python:3.12-alpine` (v2 → 1.0).** A base `slim` é um Debian
   inteiro: 87,7 + 4,9 MB antes do Python. O Alpine (musl + busybox) é 9,1 + 2,8 MB --
   **~80 MB a menos só no sistema operacional**. Todas as dependências têm *wheels*
   para musl, então nada precisa ser compilado.
3. **Limpar o venv no estágio de build (parte do v2 → 1.0).** Depois do `pip install`, o
   mesmo `RUN` desinstala `pip` e `setuptools` do venv (só servem para instalar) e apaga
   os `__pycache__`. Feito no mesmo `RUN`, o que é apagado nunca vira camada. Com as wheels
   musl, as dependências foram de 59,8 para **33,8 MB (−26 MB)**.

Somando: **276 → 117 MB (−159 MB, −58%)**. O que mais pesou foi a base (item 2); o
multi-stage sozinho, ainda em `slim`, parou em 254 MB -- acima da meta, exatamente como o
`docs/aplicacao.md` antecipava.

## 3. Verificação (os comandos da correção)

Executado com o serviço systemd da Atividade 3 **parado**: ele também ouve em
`localhost:8000`, e numa primeira tentativa foi ele -- e não o container -- quem respondeu
ao `curl` (os produtos vieram com a data do deploy da Atividade 3). O `/api/info` abaixo
prova que agora quem responde é o container (`instancia` = hostname do container, banco
`sqlite`, cache `memoria`).

```
$ docker image inspect --format '{{.Size}}' ufla-shop:1.0 | numfmt --to=si
27M
$ docker run -d --name loja -p 8000:8000 ufla-shop:1.0
729e63cbd9cee0a81f2fab2168287660b7dead24923120b86d428f01537f03f4
$ docker run --rm ufla-shop:1.0 id -u
10001
$ sleep 10 && docker inspect --format '{{.State.Health.Status}}' loja
healthy
$ curl -s localhost:8000/health
{"status":"ok","versao":"1.0.0"}
$ curl -s localhost:8000/api/info
{"aplicacao":"ufla-devops-shop","versao":"1.0.0","banco":"sqlite","cache":"memoria","instancia":"729e63cbd9ce"}
$ docker inspect --format '{{.Config.Hostname}}' loja
729e63cbd9ce
$ curl -s localhost:8000/api/produtos | head -c 200
[{"id":1,"nome":"Caneca DevOps na Prática","descricao":"Cerâmica, 350 ml: 'funciona na minha máquina'","preco":39.9,"estoque":25,"criado_em":"2026-12-03 01:21:18"},{"id":2,"nome":"Camiseta UFLA Com
$ curl -s localhost:8000/api/produtos | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))'
12
$ time docker stop loja
loja

real	0m0.832s
user	0m0.014s
sys	0m0.014s
```

O uvicorn é o PID 1 do container (forma exec do `CMD`) e roda como UID 10001:

```
$ docker top loja
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
10001               1218                1195                25                  01:19               ?                   00:00:03            /opt/venv/bin/python /opt/venv/bin/uvicorn app:api --host 0.0.0.0 --port 8000
```

Por isso o `SIGTERM` do `docker stop` chega direto nele, que encerra limpo em **0,83 s**
-- sem os 10 s de espera e o `SIGKILL` que aconteceriam com `CMD uvicorn ...` (forma
shell, PID 1 = `sh`). O SQLite vai para `/dados/loja.db` (`SQLITE_PATH`), único diretório
gravável pelo usuário `loja`; o código em `/app` pertence ao root e o processo só lê.

## 4. Por que o HEALTHCHECK consulta `/health` e não `/ready`?

O `/health` responde se o **processo está vivo** e não toca em nada externo; o `/ready`
responde se ele **pode receber tráfego** agora, e devolve 503 quando o banco ou o cache
caem. Se o HEALTHCHECK usasse o `/ready`, uma queda do PostgreSQL marcaria como
`unhealthy` -- e o orquestrador reiniciaria -- um container que está perfeitamente saudável,
o que não conserta o banco e só multiplica a falha; o `/ready` serve para tirar a instância
do balanceamento (a *readiness probe* da Semana 10), não para matá-la.
