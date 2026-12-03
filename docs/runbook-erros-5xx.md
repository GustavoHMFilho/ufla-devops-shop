# Runbook — `UflaShopErros5xxAltos`

**Severidade:** critical · **Serviço:** ufla-shop · **Dono:** plantão da loja

## O que o alerta quer dizer

Mais de **5%** das respostas da API são 5xx há mais de **1 minuto**, com pelo menos 0,5 req/s de tráfego de usuário. As probes `/health` e `/ready` ficam fora da conta.

Nessa situação, usuários estão recebendo erro agora. A regra está em `charts/ufla-shop/templates/prometheusrule.yaml`, e o limiar em `values.yaml` (`observabilidade.alerta5xx`).

## Primeiros 5 minutos

1. **Confirme no painel**: Grafana → *ufla-shop — Golden signals* → ambiente certo.
   - **Erros 5xx por rota:** mostra se o erro está numa rota só ou em todas.
   - **Tráfego por status:** mostra se o volume total mudou (pico de acesso? bot?).
   - **Réplicas prontas** e **Saturação:** mostram se faltam pods ou se há CPU/memória no limite.
2. **Houve mudança recente?**
   - `git log --oneline -10` na branch que o ArgoCD segue;
   - `kubectl -n <ns> rollout history deploy/ufla-shop`.
3. **A dependência está de pé?**
   - `kubectl -n <ns> get pods` (postgres-0 Ready?);
   - `curl http://<host>/ready`.

## Mitigar antes de investigar

| Se... | Faça |
|---|---|
| começou depois de um deploy | `git revert <commit>` e push: o ArgoCD volta a versão (ver Checkpoint 2) |
| o erro está concentrado numa rota/funcionalidade | desligue a funcionalidade, ou corte o tráfego para a rota no Ingress, por commit |
| o banco está fora | veja `kubectl -n <ns> describe pod postgres-0` e o PVC. Não apague o PVC |
| pods sem CPU/memória (saturação no limite) | aumente `recursos`/`hpa.max` nos values, por commit |

Toda mudança no cluster é **por commit**: o `selfHeal` desfaz `kubectl edit`.

## Depois

- Confirme que o alerta voltou a `inactive` e que o webhook recebeu o `RESOLVED`.
- Abra o postmortem (modelo em `docs/postmortem-2026-12-03-erros-5xx.md`) em até 2 dias úteis, sem culpados.
