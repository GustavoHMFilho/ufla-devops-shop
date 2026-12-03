# Atividade 6 -- O primeiro pipeline

**Aluno:** Gustavo Henrique Moraes Filho (@GustavoHMFilho)

[![CI](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/workflows/ci.yml/badge.svg)](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/workflows/ci.yml)

Tudo foi feito no fork `GustavoHMFilho/ufla-devops-shop`. A demonstração do gate está
no PR interno do fork: **<https://github.com/GustavoHMFilho/ufla-devops-shop/pull/1>**
(`atividade-06` → `main`).

## 1. `main` protegida

Regra de proteção de branch em **Settings → Branches**, padrão `main`:

| Opção | Valor | Por quê |
|---|---|---|
| Require a pull request before merging | **ligado** | nada entra na `main` sem PR |
| Require approvals | desligado | sou o único colaborador do fork; com 1 aprovação obrigatória, nenhum PR poderia ser mergeado (o GitHub não deixa o autor aprovar o próprio PR) |
| Require status checks to pass before merging | **ligado** | |
| Status checks exigidos | **`lint e testes (Python 3.11)`** e **`lint e testes (Python 3.12)`** | os dois jobs da matriz |
| Do not allow bypassing the above settings | **ligado** | nem o dono do repositório (admin) escapa: sem push direto na `main` |
| Allow force pushes / Allow deletions | desligados | |

Os checks só aparecem para seleção depois de o workflow rodar uma vez -- por isso a
ordem foi: abrir o PR, deixar o CI rodar, e só então criar a regra.

## 2. `.github/workflows/ci.yml`

- **Gatilho:** `pull_request` (todo PR), mais `push` na `main` (para o badge refletir a
  `main`) e `workflow_dispatch` (rodar à mão).
- **Lint:** `ruff check --output-format=github .` -- os erros viram anotações na aba
  *Files changed* do PR.
- **Testes e cobertura:** `pytest --cov=app --cov-report=term-missing --cov-report=xml
  --cov-fail-under=80`. A cobertura atual é **81,56%** (21 testes); se cair abaixo de 80%,
  o job falha. O `coverage.xml` de cada versão sobe como artefato.
- **Higiene:** `permissions: contents: read` (o job não precisa escrever nada),
  `concurrency` com `cancel-in-progress` (push novo no PR cancela a execução antiga),
  `timeout-minutes: 10`.

## 3. Matriz e cache

```yaml
strategy:
  fail-fast: false
  matrix:
    python: ["3.11", "3.12"]
```

`3.11` é o mínimo do `pyproject.toml` (`requires-python = ">=3.11"`) e `3.12` é a versão
da imagem Docker -- testar as duas garante que nem a mais antiga suportada nem a de produção
quebram. `fail-fast: false`: se uma falha, a outra roda até o fim, e dá para saber se o
problema é de uma versão só.

Cache do pip pelo próprio `actions/setup-python` (`cache: pip`), com a chave calculada a
partir de `requirements.txt` e `requirements-dev.txt` -- mudou dependência, muda a chave.
Na segunda execução em diante, o log do job mostra o cache sendo usado:

```
Cache hit for: setup-python-Linux-x64-26.04-Ubuntu-python-3.11.18-pip-cd2bb533541d4f5665ad77cc229598302c54d503f0a586e195f4403dddad999b
Cache restored successfully
```

## 4. Badge

No topo do `README.md` do repositório (e deste arquivo):

```markdown
[![CI](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/workflows/ci.yml/badge.svg)](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/workflows/ci.yml)
```

## 5. O gate funcionando

Tudo no mesmo PR (#1 do fork), em três commits:

| # | Commit | Execução do CI | Resultado | Merge |
|---|---|---|---|---|
| 1 | `docs: badge do CI no README` (`7b7cb3f`) | [run 47014235338](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47014235338) | ✅ verde nas duas versões | -- (regra ainda não existia) |
| 2 | `test: quebra teste do /health de proposito` (`a29afd6`) | [run 47014562386](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47014562386) | ❌ **vermelho** nas duas versões | **bloqueado** |
| 3 | `fix: restaura o teste do /health` (`01161f5`) | [run 47014815622](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47014815622) | ✅ verde nas duas versões | liberado |

**O teste quebrado** (`tests/test_operacao.py`):

```diff
-    assert resp.json()["status"] == "ok"
+    assert resp.json()["status"] == "quebrado"  # quebrado de proposito (Atividade 6)
```

**O build vermelho** -- log do job `lint e testes (Python 3.12)` da execução 2:

```
    def test_health_responde_sem_dependencias(cliente):
        resp = cliente.get("/health")
        assert resp.status_code == 200
>       assert resp.json()["status"] == "quebrado"  # quebrado de proposito (Atividade 6)
E       AssertionError: assert 'ok' == 'quebrado'
E
E         - quebrado
E         + ok

tests/test_operacao.py:4: AssertionError
...
FAILED tests/test_operacao.py::test_health_responde_sem_dependencias - AssertionError: assert 'ok' == 'quebrado'
1 failed, 20 passed in 0.32s
Error: Process completed with exit code 1.
```

**O merge bloqueado** -- caixa de merge do PR #1 depois da execução 2:

```
All checks have failed
2 failing checks
  ✗ CI / lint e testes (Python 3.11) (pull_request)  Failing after 13s   Required
  ✗ CI / lint e testes (Python 3.12) (pull_request)  Failing after 18s   Required
[ Merge pull request ]   <- botão desabilitado
```

Os dois checks aparecem marcados como **Required** -- é a regra da `main` em ação -- e o
botão *Merge pull request* fica desabilitado.

**Corrigido no mesmo PR** -- depois do commit 3:

```
All checks have passed
2 successful checks
No conflicts with base branch
Merging can be performed automatically.
[ Merge pull request ]   <- botão habilitado
```

O que isso mostra: o defeito foi barrado **no PR, antes de chegar à `main`**, sem
depender de alguém lembrar de rodar os testes. É a Segunda Via (feedback curto e perto da
origem) virando regra -- o mesmo tipo de barreira automática que faltava no caso Knight
Capital da Atividade 1.

## Observação

O workflow `atividade-00.yml` do repositório da turma também roda no fork (dispara em
`pull_request_target`) e aparece como falho no PR interno -- ele foi feito para corrigir a
Atividade 0 no repositório do professor, não para PRs do fork. Ele **não** é um check
exigido pela regra da `main` e não interfere no gate.
