# Atividade 5 -- A stack completa

**Aluno:** Gustavo Henrique Moraes Filho (@GustavoHMFilho)
**Ambiente:** Ubuntu 24.04 no WSL2 + Docker Desktop (Compose v5)

| Serviço | Imagem | O que tem |
|---|---|---|
| `banco` | `postgres:16-alpine` | `POSTGRES_DB`/`POSTGRES_PASSWORD` do `.env`, volume nomeado `dados-banco` em `/var/lib/postgresql/data`, healthcheck `pg_isready` |
| `cache` | `redis:7-alpine` | healthcheck `redis-cli ping` |
| `api` | `ghcr.io/gustavohmfilho/ufla-shop:1.0.0` | `DATABASE_URL` → `banco`, `REDIS_URL` → `cache` (pelo nome do serviço), `depends_on` com `service_healthy` nos dois, **nenhuma porta publicada** |
| `nginx` | `nginx:1.27-alpine` | `nginx/default.conf` montado, `proxy_pass http://api:8000`, **única porta publicada (80:80)** |

Os quatro com `restart: unless-stopped`. A senha do banco existe **só no `.env`**
(fora do Git); no `compose.yaml` ela aparece apenas como `${POSTGRES_PASSWORD:?...}`,
e a `DATABASE_URL` da API é montada a partir dela -- sem o `.env`, o compose se recusa
a subir. O `.env.example` versionado tem só valores de exemplo.

```
$ git status --short          # .env nao aparece
?? ambiente.txt
$ git check-ignore -v .env
.gitignore:28:.env	.env
```

## (a) `docker compose ps` -- tudo healthy

```
$ docker compose ps
NAME                IMAGE                                    COMMAND                  SERVICE   CREATED          STATUS                    PORTS
ufla-shop-api-1     ghcr.io/gustavohmfilho/ufla-shop:1.0.0   "uvicorn app:api --h…"   api       19 seconds ago   Up 12 seconds (healthy)   8000/tcp
ufla-shop-banco-1   postgres:16-alpine                       "docker-entrypoint.s…"   banco     19 seconds ago   Up 18 seconds (healthy)   5432/tcp
ufla-shop-cache-1   redis:7-alpine                           "docker-entrypoint.s…"   cache     19 seconds ago   Up 18 seconds (healthy)   6379/tcp
ufla-shop-nginx-1   nginx:1.27-alpine                        "/docker-entrypoint.…"   nginx     19 seconds ago   Up 5 seconds (healthy)    0.0.0.0:80->80/tcp, [::]:80->80/tcp
```

Só o `nginx` tem porta publicada no host (`0.0.0.0:80->80/tcp`); `8000/tcp`, `5432/tcp`
e `6379/tcp` são só portas expostas dentro da rede do compose. Confirmação:

```
$ curl -s -m 3 http://localhost:8000/health
sem resposta em :8000 -- ok, so o nginx publica porta
$ curl -s http://localhost/ready
{"status":"ok","banco":"ok","cache":"ok"}
```

## (b) Roteiro de persistência

```
$ cp .env.example .env        # e troquei a senha por uma aleatoria (openssl rand -hex 16)
$ docker compose up -d --wait
 ...
 Container ufla-shop-cache-1 Healthy
 Container ufla-shop-banco-1 Healthy
 Container ufla-shop-api-1 Starting
 Container ufla-shop-api-1 Started
 Container ufla-shop-api-1 Healthy
 Container ufla-shop-nginx-1 Starting
 Container ufla-shop-nginx-1 Started
 ...
 Container ufla-shop-nginx-1 Healthy

$ curl -I http://localhost
HTTP/1.1 200 OK
Server: nginx/1.27.5
Date: Thu, 03 Dec 2026 01:35:29 GMT
Content-Type: text/html; charset=utf-8
Content-Length: 1262
Connection: keep-alive
accept-ranges: bytes
last-modified: Thu, 03 Dec 2026 00:21:58 GMT
etag: "bc8d292f61b8b3120de1788dfb4ecd10"

$ curl -s http://localhost/api/info
{"aplicacao":"ufla-devops-shop","versao":"1.0.0","banco":"postgresql","cache":"redis","instancia":"7b3950bbd3a2"}

$ curl -s -X POST http://localhost/api/produtos -H 'Content-Type: application/json' -d '{"nome":"Prova de persistencia","preco":9.9,"estoque":1}'
{"id":13,"nome":"Prova de persistencia","descricao":"","preco":9.9,"estoque":1,"criado_em":"2026-12-03T01:35:29.893140+00:00"}

$ docker compose down
 Container ufla-shop-nginx-1 Removed
 Container ufla-shop-api-1 Removed
 Container ufla-shop-cache-1 Removed
 Container ufla-shop-banco-1 Removed
 Network ufla-shop_default Removed

$ docker volume ls --filter name=ufla-shop
DRIVER    VOLUME NAME
local     ufla-shop_dados-banco

$ docker compose up -d --wait
 ...
 Container ufla-shop-nginx-1 Healthy

$ curl -s 'http://localhost/api/busca?q=persistencia'
{"termo":"persistencia","total":1,"resultados":[{"id":13,"nome":"Prova de persistencia","descricao":"","preco":9.9,"estoque":1,"criado_em":"2026-12-03T01:35:29.893140+00:00"}]}
```

O `down` removeu os quatro containers e a rede, mas **não** o volume nomeado
`ufla-shop_dados-banco` -- só `down -v` apagaria. No `up` seguinte, o PostgreSQL abriu o
mesmo diretório de dados e o produto 13 continuava lá (`"total":1`).

## (c) Imagem no GHCR

**`ghcr.io/gustavohmfilho/ufla-shop:1.0.0`** (pública) --
<https://github.com/users/GustavoHMFilho/packages/container/package/ufla-shop>

```
$ docker build --provenance=false --sbom=false -t ghcr.io/gustavohmfilho/ufla-shop:1.0.0 .
$ docker push ghcr.io/gustavohmfilho/ufla-shop:1.0.0
1.0.0: digest: sha256:2c8ec87c391be752de81f0847fd039611d225bdd5d20907c220e015a882732dc size: 2068
```

Prova de que é pública -- `pull` com uma configuração do Docker vazia, sem login:

```
$ DOCKER_CONFIG=$(mktemp -d) docker pull ghcr.io/gustavohmfilho/ufla-shop:1.0.0
1.0.0: Pulling from gustavohmfilho/ufla-shop
Digest: sha256:2c8ec87c391be752de81f0847fd039611d225bdd5d20907c220e015a882732dc
Status: Image is up to date for ghcr.io/gustavohmfilho/ufla-shop:1.0.0
```

Três coisas que aprendi no caminho:

- **O nome no GHCR é em minúsculas.** O usuário no GitHub é `GustavoHMFilho`, mas
  referência de imagem não aceita maiúsculas: o caminho é `ghcr.io/gustavohmfilho/...`.
- **O primeiro `push` falhou no fim** (`error from registry: denied`): as camadas subiram,
  mas o registro recusou o índice. O Docker Desktop, por padrão, anexa *attestations*
  (proveniência/SBOM) à imagem e empurra um índice OCI em vez de um manifesto simples.
  Reconstruir com `--provenance=false --sbom=false` gerou um manifesto único, e o push
  passou -- as camadas já estavam lá (`Layer already exists`).
- **Tag SemVer, não `latest`.** O `compose.yaml` fixa `1.0.0`: quem lê sabe exatamente o
  que está rodando, e um rollback tem para onde voltar.

O token (classic, escopo `write:packages`) foi usado só no `docker login` via
`--password-stdin` e não está em arquivo nenhum do repositório.

## (d) Por que `depends_on` sozinho não resolve a ordem de subida?

`depends_on` sozinho só garante que o container do banco seja **iniciado** antes do da
API -- e "iniciado" quer dizer que o processo começou, não que o PostgreSQL já está
aceitando conexões (ele ainda leva alguns segundos inicializando o diretório de dados), e
por isso a API pode subir e tomar `connection refused`. O `condition: service_healthy`
faz o compose **esperar o healthcheck** do banco (`pg_isready`) e do cache (`redis-cli
ping`) passar antes de iniciar a API: a ordem deixa de ser "quem começa primeiro" e passa
a ser "quem está pronto primeiro" -- dá para ver isso no log do `up`, em que a API só
aparece como `Starting` depois de `banco` e `cache` estarem `Healthy`.
