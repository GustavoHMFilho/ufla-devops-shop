# Segurança da plataforma

Este documento descreve o que está protegido, onde e como verificar. O comando `bash plataforma.sh verificar` confere os controles de runtime (seção "Seguranca"), e o CI confere os de código e de imagem.

## Segredos

| Segredo | Como nasce | Onde fica | Nunca |
|---|---|---|---|
| Senha do PostgreSQL (staging e production) | `plataforma.sh` gera 32 caracteres hexadecimais de `/dev/urandom`, **um por ambiente e por instalação** | Secret `ufla-shop-secret` no namespace | no Git, em log ou em variável de ambiente do shell |
| Senha do admin do Grafana | idem | Secret `grafana-admin` em `monitoring` (o chart usa `existingSecret`) | a senha padrão `prom-operator` do chart |
| Senha inicial do Argo CD | o próprio Argo CD | Secret `argocd-initial-admin-secret` | — |

- A API recebe a senha por `secretKeyRef`. `DATABASE_URL` é montada pelo Kubernetes, e a senha não aparece no manifesto.
- O chart **não cria** o Secret (`segredo.modo: existente`): o Argo CD não tem segredo nenhum para versionar.
- Para um cluster persistente, o chart aceita `segredo.modo: selado`, que cria um `SealedSecret` a partir de `encryptedData` versionado (selado com `kubeseal --cert`). Esse fluxo foi provado no Checkpoint 2 ([checkpoint-02.md](checkpoint-02.md)).
- Na plataforma descartável não há chave do controller para compartilhar com quem clona. Gerar a senha na instalação é a forma de não depender de nenhum segredo externo.
- `.gitignore` bloqueia `.env*`, `*.pem`, `*.key`, `*.tfstate*` e `*.tfvars`.
- O CI roda o **Trivy secret scan** no repositório inteiro e falha se encontrar uma credencial.
- O `verificar` confere que não existe `kind: Secret` versionado em `charts/`, `gitops/` ou `plataforma/`.

## Imagem

- Base `python:3.12-slim`, dependências fixadas em `requirements.txt`, sem ferramentas de build na imagem final.
- Roda como **`appuser` (uid 10001)**, não root.
- O CI faz **Trivy**: vulnerabilidade `CRITICAL` com correção disponível **reprova o PR**, e `HIGH` aparece no log. Também gera um **SBOM CycloneDX** de cada imagem, publicado como artefato.
- **hadolint** no Dockerfile.
- Tag **imutável derivada do conteúdo** (`src-<hash>`):
  - o mesmo código gera a mesma tag;
  - o CI nunca sobrescreve uma tag publicada;
  - o cluster usa `IfNotPresent`, não `latest`.

## Runtime (Kubernetes)

| Controle | Valor | Por quê |
|---|---|---|
| `runAsNonRoot` / `runAsUser` | `true` / `10001` | o kubelet recusa iniciar se a imagem tentar rodar como root |
| `readOnlyRootFilesystem` | `true` (só `/tmp`, um `emptyDir` de 64 Mi, é gravável) | quem invadir não consegue alterar o código nem instalar nada |
| `allowPrivilegeEscalation` | `false` | `setuid` não ganha privilégio |
| `capabilities` | `drop: [ALL]` | a API não precisa de nenhuma |
| `seccompProfile` | `RuntimeDefault` | bloqueia as syscalls perigosas |
| `automountServiceAccountToken` | `false` | a API não fala com o Kubernetes; um invasor não ganha um token |
| `resources` | requests e limits em todos os containers | um pod não derruba o nó (QoS Burstable) |
| NetworkPolicy `postgres` | só pods `app=ufla-shop` do mesmo namespace, porta 5432 | o banco não é alcançável por nenhum outro pod |
| Pod Security Admission | `enforce=baseline`, `warn/audit=restricted` em staging e production | o namespace recusa pod privilegiado, com hostPath ou hostNetwork |

O PostgreSQL usa a imagem oficial, que inicia como root e desce para o usuário `postgres`. Por isso o namespace exige `baseline`, e não `restricted`. A API cumpre `restricted`, e é ela que fica exposta.

## Rede e acesso

- O kind publica a porta **só em `127.0.0.1`**: Grafana, Prometheus, Alertmanager e Argo CD não ficam visíveis na rede local.
- Grafana e Argo CD exigem login. Prometheus e Alertmanager são somente leitura e locais.
- Nenhum `NodePort` nem `LoadBalancer`: toda entrada é pelo ingress-nginx.

## Cadeia de suprimentos da plataforma

- Todas as versões estão travadas em `plataforma/versoes.env`:
  - kind, kubectl e helm;
  - a imagem do nó do kind, por **digest**;
  - os manifests do ingress-nginx, metrics-server e Argo CD, por tag de release;
  - o chart do kube-prometheus-stack.
- kind, kubectl e helm são baixados dos sites oficiais, com o **SHA-256 conferido** contra o arquivo de checksum publicado. Se não bater, o `subir` para.
- Nada é instalado com `sudo`: os binários ficam em `.ferramentas/` (fora do Git), e o kubeconfig é separado do `~/.kube/config`.

## GitOps como controle

- A `main` é protegida: merge só por PR, com os checks `lint e testes` verdes e sem bypass.
- O cluster só muda por commit. O `selfHeal` do Argo CD desfaz `kubectl edit`/`scale` em segundos, e toda mudança tem autor, revisão e `git revert`.

## Limitações conhecidas (e o que eu faria num ambiente real)

| Limitação | Num ambiente real |
|---|---|
| HTTP sem TLS (só local) | cert-manager + Let's Encrypt no ingress |
| Senha inicial do Argo CD e Grafana com usuário local | SSO (OIDC) e RBAC por equipe |
| PostgreSQL sem backup nem réplica | operador (CloudNativePG) com backup contínuo |
| Imagem não assinada | `cosign sign` no CI e política de admissão exigindo assinatura |
| Secret em base64 no etcd do kind | criptografia do etcd em repouso / Sealed Secrets ou External Secrets |
