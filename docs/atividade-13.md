# Atividade 13 — Provisionar com código

**Aluno:** Gustavo Henrique Moraes Filho — branch `atividade-13`

A stack local inteira está descrita em Terraform com o provider `kreuzwerker/docker` (v3.9.0, travado no `.terraform.lock.hcl`), em `infra/terraform/`. Ela é composta por:
- rede e volume;
- PostgreSQL e Redis;
- N réplicas da API, a partir da imagem construída do `Dockerfile`;
- um nginx balanceando entre as réplicas.

Todos os containers saem do mesmo **módulo reutilizável**. O workflow `.github/workflows/atividade-13.yml` roda `fmt`, `validate` e `plan` em todo Pull Request e comenta o resultado no PR. Num push, prova a reprodutibilidade: `apply` → `destroy` → `apply`.

- Run verde da prova: [47121816752](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47121816752). O log completo está no artifact `evidencias-atividade-13-<sha>`.
- `fmt`/`validate`/`plan` comentados num Pull Request: [GustavoHMFilho/ufla-devops-shop#2](https://github.com/GustavoHMFilho/ufla-devops-shop/pull/2), um PR interno do fork, porque os workflows de PR vindos de fork não rodam no repositório do professor sem aprovação.

## Estrutura

```
infra/terraform/
  versions.tf              terraform >= 1.6, providers docker ~> 3.0 e random ~> 3.6
  variables.tf             8 variaveis, todas com validation
  main.tf                  rede, volume, senha aleatoria, imagens e 5 chamadas ao modulo
  outputs.tf               url, rede, volume, imagem, containers (nome -> id), senha (sensitive)
  nginx.conf.tftpl         upstream gerado com uma linha por replica da API
  terraform.tfvars.example
  .terraform.lock.hcl      versoes e hashes exatos dos providers (gerado pelo CI)
  modules/servico/         MODULO: um container na rede da stack
    variables.tf  main.tf  outputs.tf  versions.tf
```

```
                      http://localhost:<porta_publica>
                                    |
                          ufla-shop-<amb>-nginx            (modulo servico)
                       upstream gerado pelo template
                     /                  |                  \
           ufla-shop-<amb>-api-1 ... api-N                 (modulo servico, count = replicas_api)
               |                         |
     banco: ufla-shop-<amb>-postgres   cache: ufla-shop-<amb>-redis   (modulo servico)
               |
     volume ufla-shop-<amb>-pgdata          todos na rede ufla-shop-<amb>-rede
```

## O módulo `servico`

O módulo cria **um container** ligado à rede da stack, com:
- variáveis de ambiente (`env`, um mapa marcado como `sensitive`);
- portas e volumes;
- arquivos gravados antes de iniciar (`arquivos`, usado para entregar o `nginx.conf`);
- `comando`, limite de memória e labels;
- `healthcheck` opcional. Quando existe, o módulo liga `wait = true`, e o `apply` só termina com o container *healthy*.

Ele é chamado **5 vezes com 4 papéis diferentes**: PostgreSQL, Redis, cada réplica da API (`count = var.replicas_api`) e o nginx. As validações do módulo protegem quem o reutiliza:
- `nome` precisa ser um nome de container válido;
- a porta externa fica entre 1024 e 65535;
- o caminho de volume é absoluto;
- o limite de memória é de pelo menos 32 MB.

## Variáveis com `validation`

| Variável | Padrão | Regra |
|---|---|---|
| `ambiente` | `dev` | `dev`, `staging` ou `ci` (entra no nome de tudo) |
| `docker_host` | `unix:///var/run/docker.sock` | começa com `unix://`, `tcp://`, `ssh://` ou `npipe://` |
| `porta_publica` | `8080` | inteiro de 1024 a 65535 |
| `replicas_api` | `2` | inteiro de 1 a 5 |
| `versao_app` | `tf-local` | tag Docker válida (minúsculas, `.`, `_`, `-`) |
| `versao_postgres` | `16-alpine` | 14 a 17, com `.minor` e `-alpine` opcionais |
| `cache_ttl` | `30` | 0 a 3600 s |
| `memoria_api_mb` | `256` | 128 a 2048 |

As validações barram valores errados **antes de criar qualquer coisa**:

```
$ terraform plan -var replicas_api=9
    Error: Invalid value for variable
    var.replicas_api is 9
    replicas_api deve ser um inteiro de 1 a 5.
$ terraform plan -var porta_publica=80
    var.porta_publica is 80
    porta_publica deve ser um inteiro entre 1024 e 65535 (portas abaixo de 1024 ...
$ terraform plan -var ambiente=producao
    var.ambiente is "producao"
    ambiente deve ser "dev", "staging" ou "ci".
$ terraform plan -var versao_app=Versao_Com_Maiuscula
    var.versao_app is "Versao_Com_Maiuscula"
    versao_app deve ser uma tag Docker valida: minusculas, digitos, '.', '_' ou ...
--- nenhum recurso foi criado pelas tentativas acima:
containers:
redes:
volumes:
```

## Segredo e outputs

A senha do PostgreSQL nasce num `random_password`. Ela **não está no código nem em nenhum `.tfvars`**: só no state, que o `.gitignore` já exclui (`*.tfstate`). Acrescentei `infra/` e `*.tfstate*` ao `.dockerignore`, para o state nunca entrar no contexto do `docker build`.

O output `senha_postgres` é `sensitive`: aparece como `<sensitive>` e só sai com `terraform output -raw senha_postgres`.

```
containers = {
  "ufla-shop-ci-api-1"    = "9833727dfa64"
  "ufla-shop-ci-api-2"    = "a024d326a377"
  "ufla-shop-ci-nginx"    = "2f2a6880b5f4"
  "ufla-shop-ci-postgres" = "f7d67cc6cfda"
  "ufla-shop-ci-redis"    = "dad8b6be5a0f"
}
imagem_api = "ufla-shop:tf-ci (sha256:f24661001b6aea04db98e2d7a70f3dc537ee6974528bde4860db05a7b6b47c1c)"
rede = "ufla-shop-ci-rede"
senha_postgres = <sensitive>
url = "http://localhost:8080"
volume_postgres = "ufla-shop-ci-pgdata"
```

A imagem da API tem um `trigger` com o hash de `app/`, `static/`, `Dockerfile` e `requirements.txt`: mudou o código, o Terraform reconstrói a imagem e recria os containers que a usam.

## `fmt`, `validate` e `plan` no Pull Request

O job **`terraform fmt, validate e plan`** roda em todo PR que mexe em `infra/terraform/`:
1. `terraform fmt -check -recursive -diff` (falha se o código não estiver formatado);
2. `terraform init`;
3. `terraform validate`;
4. `terraform plan -out=tfplan`.

O resultado vai para o resumo do job e para um **comentário no PR**, atualizado a cada push. O comentário traz uma tabela com o resultado de cada passo, a lista de recursos do plano e o plan completo num bloco recolhível. Exemplo: [PR #2 do fork](https://github.com/GustavoHMFilho/ufla-devops-shop/pull/2).

```
Plan: 12 to add, 0 to change, 0 to destroy.
```

São 12 recursos: rede, volume, `random_password`, 4 imagens e 5 containers (postgres, redis, api-1, api-2, nginx).

## Prova de reprodutibilidade

O job **`apply, destroy e apply de novo`** executa `scripts/atividade-13.sh` num runner limpo. Resultado do run [47121816752](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47121816752):

**1. `apply` do zero: 25 s, e a loja responde pelo nginx, que alterna entre as réplicas.**

```
Apply complete! Resources: 12 added, 0 changed, 0 destroyed.
[14:01:26] apply #1 levou 25s
$ curl -s http://localhost:8080/ready
{"status":"ok","banco":"ok","cache":"ok"}
{"aplicacao":"ufla-devops-shop","versao":"tf-ci","banco":"postgresql","cache":"redis","instancia":"9833727dfa64"}
{"aplicacao":"ufla-devops-shop","versao":"tf-ci","banco":"postgresql","cache":"redis","instancia":"a024d326a377"}
{"aplicacao":"ufla-devops-shop","versao":"tf-ci","banco":"postgresql","cache":"redis","instancia":"9833727dfa64"}
{"aplicacao":"ufla-devops-shop","versao":"tf-ci","banco":"postgresql","cache":"redis","instancia":"a024d326a377"}
--- dado gravado antes do destroy:
{"id":13,"nome":"Criado antes do destroy",...}
ufla-shop-ci-api-1     9833727dfa64  Up 12 seconds (healthy)
ufla-shop-ci-api-2     a024d326a377  Up 13 seconds (healthy)
ufla-shop-ci-nginx     2f2a6880b5f4  Up 6 seconds (healthy)
ufla-shop-ci-postgres  f7d67cc6cfda  Up 20 seconds (healthy)
ufla-shop-ci-redis     dad8b6be5a0f  Up 20 seconds (healthy)
```

**2. Idempotência: um `plan` logo depois do `apply` não tem nada a mudar.**

```
No changes. ... found no differences, so no changes are needed.
exit code 0: o codigo e o mundo real estao iguais (nada a mudar)
```

Na primeira tentativa este passo **falhou de propósito**. O Docker preenche `memory_swap` sozinho (2× a memória), e o plan seguinte queria "corrigir" os 5 containers (`5 to change`). A correção foi declarar `memory_swap = memory` no módulo. Sem essa checagem, o drift passaria despercebido e todo `apply` mexeria nos containers.

**3. `destroy`: 6 s, e não sobra nada.**

```
Destroy complete! Resources: 12 destroyed.
--- o que sobrou no Docker:
containers:
redes:
volumes:
recursos no state: 0
$ curl http://localhost:8080/ready
(sem resposta: a stack nao existe mais)
```

**4. `apply` de novo: 22 s, e a aplicação responde outra vez, com containers novos e volume novo.**

```
Apply complete! Resources: 12 added, 0 changed, 0 destroyed.
[14:01:57] apply #2 levou 22s
$ curl -s http://localhost:8080/ready
{"status":"ok","banco":"ok","cache":"ok"}
{"aplicacao":"ufla-devops-shop","versao":"tf-ci","banco":"postgresql","cache":"redis","instancia":"a796d2afd960"}
{"aplicacao":"ufla-devops-shop","versao":"tf-ci","banco":"postgresql","cache":"redis","instancia":"351de81b2545"}
--- containers novos (ids antes -> depois):
  ufla-shop-ci-api-1: 9833727dfa64 -> a796d2afd960
  ufla-shop-ci-api-2: a024d326a377 -> 351de81b2545
  ufla-shop-ci-nginx: 2f2a6880b5f4 -> c3a17dcbccfa
  ufla-shop-ci-postgres: f7d67cc6cfda -> 4b5e411388fb
  ufla-shop-ci-redis: dad8b6be5a0f -> af7b38cfc252
--- o volume tambem foi recriado do zero (o produto de antes nao existe mais):
{"termo":"destroy","total":0,"resultados":[]}
plan final: sem mudancas
```

Tudo saiu do código: os containers são outros, o banco é outro (o produto gravado antes não existe mais) e a loja está de pé de novo em 22 s, sem nenhum passo manual. Num destroy de verdade em produção, o volume ficaria de fora (`prevent_destroy` ou um volume externo). Aqui, apagar tudo é justamente o que prova a reprodutibilidade.

## Como rodar na sua máquina (WSL)

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars    # ajuste se quiser (nao vai para o Git)
terraform init
terraform plan
terraform apply
curl "$(terraform output -raw url)/api/info"
terraform destroy
```

Ou rode a prova completa, da raiz do repositório: `bash scripts/atividade-13.sh`.
