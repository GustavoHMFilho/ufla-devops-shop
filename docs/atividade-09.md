# Atividade 9 — O primeiro cluster

A configuração `k8s/kind-config.yaml` cria um cluster kind com um control plane e dois workers. Os manifestos implantam o `ufla-devops-shop` com três réplicas, tag imutável e Service `ClusterIP`.

O workflow `.github/workflows/atividade-09.yml` cria o cluster e executa `scripts/atividade-09.sh`. O log publicado como artifact contém:

1. os três nós do cluster;
2. o pod apagado, o substituto e `tempo_reconciliacao_ms`;
3. seis pods e os nós escolhidos pelo scheduler;
4. rollout para `sha-atividade-09-v2` e `rollout undo`;
5. STATUS, diagnóstico e correção das três falhas pedidas.

## Comandos principais

```bash
kind create cluster --name atividade-09 --config k8s/kind-config.yaml
kubectl apply -k k8s
kubectl -n ufla-shop get pods -o wide
kubectl -n ufla-shop rollout history deployment/ufla-shop
kubectl -n ufla-shop rollout undo deployment/ufla-shop
```

## Evidência

- Execução automatizada: PENDENTE
- Artifact: `evidencias-atividade-09-<commit>`
