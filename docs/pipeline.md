# Pipeline e fluxo de entrega

## Visão geral

```
branch ──► PR para a main ──► CI ──────────────────────────────┐
                              ├ lint e testes (3.11)  [obrig.] │  todos verdes
                              ├ lint e testes (3.12)  [obrig.] │  ──► merge
                              ├ chart, regras, manifests...    │
                              ├ imagem (Trivy, SBOM, segredos) │
                              └ README em maquina limpa        ┘
merge na main ──► CI de novo ──► publica ghcr.io/gustavohmfilho/ufla-devops-shop:src-<hash>
              ──► Argo CD (em qualquer cluster apontado para a main) sincroniza staging e production
```

## Workflow `CI` (`.github/workflows/ci.yml`)

Roda em todo PR e em todo push na `main`. As permissões são mínimas (`contents: read`), e só o job de imagem ganha `packages: write`. Um push novo no mesmo PR cancela a execução anterior (`concurrency`).

| Job | O que garante |
|---|---|
| **lint e testes (Python 3.11 / 3.12)** | `ruff` + `pytest` com cobertura, em duas versões do Python. São os **checks obrigatórios** da proteção da `main`. |
| **chart, regras, manifests, terraform e scripts** | a tag da imagem nos values corresponde ao código (`plataforma.sh versao --verificar`); `shellcheck`; `hadolint`; `helm lint` e `helm template` dos dois ambientes; **kubeconform** contra o schema do Kubernetes 1.37; **`promtool check rules`** nas regras de SLO renderizadas; JSON dos painéis; `terraform fmt` e `validate` |
| **imagem (build, Trivy, SBOM) e segredos** | Trivy secret scan no repositório; build da imagem; Trivy **reprova** `CRITICAL` com correção; SBOM CycloneDX como artefato; **na `main`**, publica no GHCR sem sobrescrever tag existente |

## Workflow `Reprodutibilidade` (`.github/workflows/reprodutibilidade.yml`)

O critério que "zera sozinho" é testado automaticamente:
1. num runner limpo, extrai **os comandos do bloco "passo a passo" do README**;
2. executa esses comandos literalmente (`git clone`, `cd`, `bash plataforma.sh subir`, `bash plataforma.sh verificar`), testando a revisão do PR;
3. roda `bash plataforma.sh incidente` (o alerta tem que disparar e chegar ao webhook do plantão);
4. destrói o cluster.

Ele roda em PR para a `main`, em push na `main`, manualmente e **toda segunda-feira**. Na segunda-feira, o objetivo é pegar uma dependência externa que tenha saído do ar, como um manifest removido ou uma imagem apagada, antes de alguém clonar o repositório.

## Tag da imagem derivada do código

```bash
bash plataforma.sh versao              # src-202fc4755431
bash plataforma.sh versao --verificar  # o CI roda isto
bash plataforma.sh versao --escrever   # atualiza charts/ufla-shop/values.yaml
```

A tag é o SHA-256 (12 primeiros caracteres) da lista ordenada `hash  caminho` de `Dockerfile`, `requirements.txt`, `app/**` e `static/**`.

**Consequências:**
- O commit que muda o código também muda `imagem.tag`. O Argo CD faz o rollout a partir do Git, sem nenhum robô commitando na `main` protegida.
- Uma mudança só de documentação ou de chart não gera imagem nova.
- A mesma tag sempre aponta para o mesmo conteúdo. O CI nunca sobrescreve uma tag que já existe no GHCR.
- O `plataforma.sh` baixa a tag do GHCR. Se ela ainda não foi publicada (por exemplo, num PR antes do merge), constrói a imagem localmente a partir do mesmo `Dockerfile`, e a plataforma sobe do mesmo jeito.

## Promoção e rollback

- **Staging e production** usam o mesmo chart e a mesma imagem; só os `values-<ambiente>.yaml` mudam:
  - staging: 1 réplica, recursos menores, `staging.localhost`;
  - production: HPA 2–4, `loja.localhost`.
- **Rollback** = `git revert <commit>` + merge. O Argo CD aplica a revisão anterior (prova no [Checkpoint 2](checkpoint-02.md): ~26 s do push à produção servindo a versão anterior).
- **Mudança manual** no cluster é desfeita pelo `selfHeal`.

## Como contribuir

```bash
git switch -c minha-mudanca
# ... editar ...
bash plataforma.sh versao --escrever   # se mexeu em app/, static/, Dockerfile ou requirements.txt
pytest && ruff check app tests
git commit -am "feat: ..." && git push -u origin minha-mudanca
# abrir o PR para a main; o merge libera quando os checks ficam verdes
```
