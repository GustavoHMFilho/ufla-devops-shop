# Atividade 10 — Produção de verdade

**Aluno:** Gustavo Henrique Moraes Filho — branch `atividade-10`

Este trabalho evolui o cluster da Atividade 9. Ele roda num **kind de verdade (1 control-plane + 2 workers) dentro do GitHub Actions**, no workflow `.github/workflows/atividade-10.yml`. O workflow:

1. constrói a imagem `ufla-shop:sha-atividade-10`;
2. sobe o kind com as portas 80/443 mapeadas;
3. instala o ingress-nginx e o metrics-server;
4. roda `scripts/atividade-10.sh`, que executa cada item do enunciado e grava tudo em `evidencias/atividade-10.log` (publicado como artifact).

As saídas abaixo foram copiadas do run verde [47033249285](https://github.com/GustavoHMFilho/ufla-devops-shop/actions/runs/47033249285), commit `94a1928`.

## Arquivos

| Arquivo | O que faz |
|---|---|
| `k8s/configmap.yaml` | toda a configuração não sensível (`APP_VERSION`, `CACHE_TTL`, `POSTGRES_DB/USER/HOST/PORT`) |
| `k8s/secret.example.yaml` | só um **modelo**; o Secret real é criado no cluster com senha aleatória e não está no Git |
| `k8s/postgres.yaml` | Service headless + **StatefulSet** com `volumeClaimTemplates` (PVC `dados-postgres-0`, 1Gi) |
| `k8s/deployment.yaml` | API sem nenhum `value:` fixo de configuração: `envFrom` ConfigMap + `secretKeyRef`; 3 probes; requests/limits; sem `replicas` (quem manda é o HPA) |
| `k8s/ingress.yaml` | host `loja.local`, rotas `/api` e `/` |
| `k8s/hpa.yaml` | `autoscaling/v2`, 2 a 6 réplicas, alvo de 50% de CPU |
| `k8s/kind-config.yaml` | control-plane com label `ingress-ready=true` e portas 80/443 no host |

## 1. ConfigMap e Secret — nada de valor fixo no Deployment

```
data:
  APP_VERSION: v1
  CACHE_TTL: "30"
  POSTGRES_DB: loja
  POSTGRES_HOST: postgres
  POSTGRES_PORT: "5432"
  POSTGRES_USER: postgres
--- Secret: so as chaves (o valor nunca aparece no log)
Data
====
POSTGRES_PASSWORD:  32 bytes
--- env do container api: nenhum valor fixo, so referencias
envFrom: ufla-shop-config
POSTGRES_PASSWORD: ufla-shop-secret
DATABASE_URL: ***$(POSTGRES_HOST):$(POSTGRES_PORT)/$(POSTGRES_DB)
```

`DATABASE_URL` é **montada pelo Kubernetes** a partir das variáveis do ConfigMap e do Secret, com a sintaxe `$(VAR)`. A senha existe só no Secret. O próprio GitHub mascarou o trecho `usuário:senha@` (`***`) no log.

O Secret é criado com `openssl rand -hex 16` antes do `kubectl apply -k`, e por isso o `kustomization.yaml` não o inclui. Em produção, o lugar dele seria um Sealed Secret ou External Secrets.

## 2. PostgreSQL em StatefulSet — os dados sobrevivem a `delete pod`

```
$ curl -s -X POST http://loja.local/api/produtos ...
{"id":13,"nome":"Prova de persistencia k8s",...}
--- PVC e pod ANTES
dados-postgres-0   453c9ba9-f9c2-4591-a132-1b6aa2bcf772   Bound   pvc-453c9ba9-...   1Gi
postgres-0         b84b6746-36ae-4ee9-b61e-fd63648569f7   atividade-10-worker2
$ kubectl -n ufla-shop delete pod postgres-0
pod "postgres-0" deleted
--- PVC e pod DEPOIS (pod novo, mesmo PVC)
dados-postgres-0   453c9ba9-f9c2-4591-a132-1b6aa2bcf772   Bound   pvc-453c9ba9-...   1Gi
postgres-0         d0bc983c-001a-4272-8c01-9af4a3510ec7   atividade-10-worker2
$ curl -s 'http://loja.local/api/busca?q=persistencia'
{"termo":"persistencia","total":1,"resultados":[{"id":13,"nome":"Prova de persistencia k8s",...}]}
```

O pod mudou de UID (`b84b…` → `d0bc…`), mas manteve o nome `postgres-0` e o **mesmo PVC** (UID `453c…`). O produto gravado antes do delete continua lá.

Isso acontece porque o `volumeClaimTemplates` cria um PVC por identidade (`dados-postgres-0`), e apagar o pod não apaga o PVC. O `PGDATA` aponta para um subdiretório porque a raiz do volume tem `lost+found` e, nesse caso, o `initdb` recusa inicializar.

## 3. Ingress com host local `loja.local`

```
Rules:
  Host        Path  Backends
  loja.local
              /api   ufla-shop:http (10.244.2.5:8000,10.244.1.3:8000)
              /      ufla-shop:http (10.244.2.5:8000,10.244.1.3:8000)
$ curl -s -D - -o /dev/null http://loja.local/
HTTP/1.1 200 OK
Content-Type: text/html; charset=utf-8
$ curl -s http://loja.local/api/info
{"aplicacao":"ufla-devops-shop","versao":"v1","banco":"postgresql","cache":"memoria","instancia":"ufla-shop-7c4f65cdcb-ls29x"}
```

No runner, `loja.local` aponta para `127.0.0.1` em `/etc/hosts`. A porta 80 do host vai para o control-plane do kind, onde roda o ingress-nginx.

Problema encontrado no primeiro run: o manifesto atual do ingress-nginx para kind **não fixa mais o controller no nó `ingress-ready`**. O controller caiu num worker, a porta 80 do host não tinha ninguém ouvindo e o curl falhou com exit 56 (connection reset). A correção foi um `patch` com `nodeSelector: ingress-ready=true` no workflow.

## 4. As três probes — por que cada endpoint, por que cada tempo

```
Startup:    http-get http://:http/health delay=0s timeout=1s period=2s #success=1 #failure=30
Readiness:  http-get http://:http/ready  delay=0s timeout=2s period=5s #success=1 #failure=2
Liveness:   http-get http://:http/health delay=0s timeout=2s period=10s #success=1 #failure=3
```

| Probe | Endpoint | Por que esse endpoint | Por que esses tempos |
|---|---|---|---|
| **startup** | `/health` | Responde apenas "o processo subiu"; não toca banco. O objetivo é saber quando o app terminou de iniciar. | `period 2s × failure 30` = até **60 s** para subir. Enquanto ela não passa, liveness e readiness ficam desligadas: um boot lento não vira `CrashLoopBackOff` e não preciso de `initialDelaySeconds` chutado. Checar a cada 2 s faz o pod ficar pronto logo que sobe. |
| **readiness** | `/ready` | Devolve 200 só se **banco e cache** respondem. Pod sem banco não deve receber tráfego, mas também não deve ser reiniciado: reiniciar não conserta o banco. | `period 5s`, `failure 2`: em **~10 s** o pod sai do Service se o banco cair, e volta sozinho quando o banco volta (`success 1`). `timeout 2s`: a consulta ao banco pode demorar um pouco mais que um `/health`. |
| **liveness** | `/health` | Mede só se o **processo** está vivo. Se usasse `/ready`, uma queda do PostgreSQL faria o kubelet reiniciar **todas** as réplicas da API em cascata, sem resolver nada. | `period 10s × failure 3` = **~30 s** travado antes do restart. É mais tolerante que a readiness, de propósito: um pico de CPU (como no teste do HPA) não pode causar restart. |

O PostgreSQL também tem probes, com `pg_isready`. A readiness começa em 5 s; a liveness começa em 30 s e tolera 6 falhas, para não matar o banco durante o `initdb` ou um checkpoint.

Evidência indireta: durante o `delete pod postgres-0`, a API não reiniciou (`RESTARTS 0` no estado final), porque a liveness não depende do banco.

## 5. Requests, limits e classe de QoS

```
POD                          CPU_REQ   CPU_LIM   MEM_REQ   MEM_LIM   QOS
postgres-0                   100m      500m      256Mi     512Mi     Burstable
ufla-shop-7c4f65cdcb-8q9z9   100m      500m      128Mi     256Mi     Burstable
ufla-shop-7c4f65cdcb-ls29x   100m      500m      128Mi     256Mi     Burstable
```

Todos os containers têm requests e limits, e a classe resultante é **Burstable**: requests < limits. Seria Guaranteed com requests = limits e BestEffort sem nenhum dos dois.

A escolha foi consciente:
- **request de CPU de 100m** é a base do cálculo do HPA: 50% = 50m por pod.
- **limit de 500m** deixa a API absorver picos enquanto o HPA cria réplicas.
- Na memória, o limit é o teto que dispara o OOMKill.
- Para o PostgreSQL em produção eu iria para **Guaranteed** (requests = limits). Em pressão de memória no nó, Burstable é despejado antes de Guaranteed, e banco é o último que eu quero perder.

## 6. HPA em ação

```
[04:13:48] $ hey -z 60s -c 50 http://loja.local/api/produtos
[hpa 04:13:48] ufla-shop   cpu: 3%/50%     2  6  2
[hpa 04:14:13] ufla-shop   cpu: 373%/50%   2  6  2
[hpa 04:14:28] ufla-shop   cpu: 493%/50%   2  6  6     <- subiu para 6
[hpa 04:14:43] ufla-shop   cpu: 394%/50%   2  6  6
  Requests/sec: 2267.4931   (136.080 requisicoes em 60 s)
[04:14:48] carga encerrada
[hpa 04:15:13] ufla-shop   cpu: 118%/50%   2  6  6
[hpa 04:15:28] ufla-shop   cpu: 3%/50%     2  6  6
[hpa 04:16:28] ufla-shop   cpu: 3%/50%     2  6  2     <- voltou para 2
[04:16:34] replicas finais: 2

Events:
  Normal  SuccessfulRescale  New size: 6; reason: cpu resource utilization (percentage of request) above target
  Normal  SuccessfulRescale  New size: 2; reason: All metrics below target
```

Como se lê:
- **Subida:** cerca de 40 s depois do início da carga, a CPU média chegou a 493% do request, e o HPA foi direto ao `maxReplicas` 6. O cálculo dá 2 × 4,93 / 0,5 ≈ 20, limitado a 6. Isso é possível porque `scaleUp.stabilizationWindowSeconds: 0`.
- **Volta:** a CPU caiu para 3% às 04:15:28, e o HPA esperou a janela de estabilização (`scaleDown.stabilizationWindowSeconds: 60`) antes de voltar para 2 às 04:16:28. O padrão do Kubernetes é 300 s; reduzi para a volta caber no roteiro. Em produção eu manteria um valor maior, para evitar *flapping*.
- O aviso `FailedGetResourceMetric` no começo dos eventos é do primeiro minuto. O metrics-server ainda não tinha amostras dos pods recém-criados, por isso aparece `<unknown>` antes do teste.

## Como reproduzir

Basta um push na branch `atividade-10` (ou *Run workflow* em Actions). O log completo fica no artifact `evidencias-atividade-10-<sha>`.

Localmente, com kind, kubectl e hey:

```bash
kind create cluster --config k8s/kind-config.yaml --name atividade-10
docker build -t ufla-shop:sha-atividade-10 . && kind load docker-image ufla-shop:sha-atividade-10 --name atividade-10
# ingress-nginx (com o patch de nodeSelector) e metrics-server: ver o workflow
echo "127.0.0.1 loja.local" | sudo tee -a /etc/hosts
bash scripts/atividade-10.sh
```
