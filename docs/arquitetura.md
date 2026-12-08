# Arquitetura

O mapa da infra dos apps Acerola: as máquinas, o caminho de uma release até o ar, quem escuta o quê e onde
ficam os segredos. O como fazer de cada app está no [README](../README.md).

## Visão geral

```mermaid
flowchart LR
  user([Usuários]) -->|DNS only| cf[Cloudflare DNS]
  you([Você]) -.->|VPN NetBird| nb

  subgraph oracle[Oracle · vivy]
    nb[NetBird server]
    caddy[Caddy de borda]
  end

  subgraph hetzner[Hetzner · nostradamus · k3s]
    nginx[NGINX Ingress<br/>+ cert-manager]
    argo[Argo CD<br/>+ Image Updater]
    vault[Vault + ESO]
    zot[zot<br/>espelho do GHCR]
    apps[namespace acerola]
  end

  subgraph github[GitHub]
    code[repos dos apps]
    actions[Actions]
    ghcr[GHCR]
    gitops[acerola-gitops]
    config[vinicius-gpl/config]
  end

  cf -->|*.acerola.app| nginx --> apps
  nb -.->|admin: *.nostradamus| hetzner
  code -->|tag| actions --> ghcr
  ghcr -->|pull| zot --> apps
  gitops -->|webhook| argo
  config -->|webhook| argo
  argo --> apps
  vault -->|Secret| apps
```

- **Hetzner** roda tudo do Acerola num k3s de um nó (3,5 GB, sem Docker).
- **Oracle** roda só o NetBird e o Caddy de borda.
- **Painéis** (`argo`, `vault`, `headlamp` em `*.nostradamus.vinicius-gpl.com`) só abrem pela VPN. Só o
  `/api/webhook` do Argo é público.

## Uma release até o ar

Exemplo com o hub indo de `0.6.0` para `0.7.0`. Você só cria a tag. Ninguém edita manifest na mão.

```mermaid
sequenceDiagram
  autonumber
  actor V as Você
  participant A as Actions
  participant G as GHCR
  participant IU as Image Updater
  participant GO as acerola-gitops
  participant AR as Argo CD
  participant C as containerd
  participant Z as zot

  V->>A: tag v0.7.0
  A->>G: push :0.7.0 (amd64 + arm64)
  G->>IU: webhook package: 0.7.0 (na hora)
  IU->>GO: commit newTag 0.6.0 → 0.7.0 (main)
  GO->>AR: webhook do push (na hora)
  AR->>C: Deployment com :0.7.0
  C->>Z: pull ghcr.io/acerola-labs/acerola:0.7.0
  Z->>G: não tenho: busco
  G-->>Z: imagem (o zot guarda)
  Z-->>C: imagem
  Note over C: pod novo pronto, o antigo sai
```

**Dois webhooks em sequência.** Quando a imagem sai, o GitHub manda o evento `package` da org para o Image
Updater, que transforma "saiu imagem nova" em um commit. **Esse commit** dispara o webhook `push` do Argo. Os
dois pollings (~2 min no Image Updater, ~3 min no Argo) ficam só de reserva.

| Quem | Escuta | Como fica sabendo | Faz |
|---|---|---|---|
| GitHub Actions | a tag no repo do app | evento de push da tag | testa, builda e publica a imagem |
| Image Updater | os pacotes da org no GHCR | webhook `package` da org na hora; polling de ~2 min como reserva | commit do `newTag` neste repo |
| Argo CD | a `main` deste repo e do `config` | webhook na hora; polling de ~3 min como reserva | deixa o cluster igual ao git |
| containerd | o Deployment do nó | o kubelet manda subir o pod | pede a imagem ao zot |
| zot | os pedidos do containerd | pedido (onDemand) e uma conferência a cada 6 h | busca no GHCR o que não tem e guarda |

- **Só entra `X.Y.Z` estável.** `-beta`, `-amd64`, `-arm64` e `buildcache-*` são ignoradas.
- **Voltar uma versão:** reverter o commit do Image Updater, ou trocar o `newTag` por PR.
- **Pacote novo nasce privado no GHCR.** Na primeira release de um app, marque o pacote como público em
  *Package settings*, senão o Image Updater e o zot recebem `denied`.
- **Uma release gera vários avisos `package`:** um por tag publicada (`-amd64`, `-arm64`, `buildcache-*` e
  `X.Y.Z`). Todos respondem 200, e só a `X.Y.Z` vira commit.
- **Se o zot cair,** o containerd vai direto ao GHCR. O `registries.yaml` do k3s só diz "tente o zot antes".

## Webhooks

| Webhook | Onde no GitHub | Evento | Quem recebe |
|---|---|---|---|
| `https://image-updater.nostradamus.vinicius-gpl.com/webhook?type=ghcr.io` | org `acerola-labs` | `package` | Image Updater |
| `https://argo.nostradamus.vinicius-gpl.com/api/webhook` | repos `acerola-gitops` e `config` | `push` | Argo CD |

Os dois só abrem a rota do webhook para a internet; o resto fica na VPN. O segredo do Image Updater fica no
Vault (`platform/image-updater/webhook`), e o do Argo na secret `ARGOCD_WEBHOOK_SECRET` do `config`.

### Como o Argo confere o aviso

```
git push na main ──▶ GitHub: POST /api/webhook + X-Hub-Signature-256 = HMAC-SHA256(corpo, segredo)
                         ──▶ NGINX (só esse caminho é público) ──▶ argocd-server
                               1. recalcula a assinatura; se não bater, descarta
                               2. acha as Applications deste repo e desta branch
                               3. manda reler o git agora
```

- O segredo é o mesmo nos webhooks deste repo e do `config` e na `argocd-secret` do cluster. Ele vem da
  secret `ARGOCD_WEBHOOK_SECRET` do environment `hetzner` do `config`, gravada pelo deploy do Argo.
- O aviso não carrega manifest. Quem busca o conteúdo é o Argo, com as credenciais dele.

## Segredos

Duas casas, com papéis separados. O GitHub guarda só o que o Ansible precisa para montar o servidor. Tudo o
que os apps usam fica no Vault, e as imagens não sabem que ele existe.

```
Vault  secret/<grupo>/<app>/<peça>  ──ESO──▶  Secret  ──envFrom──▶  variáveis do container
```

| Caminho no Vault | Secret | Usa |
|---|---|---|
| `platform/zot/htpasswd` | `zot/zot-htpasswd` | login da UI do zot |
| `platform/image-updater/git` | `argocd/git-creds` | commit do Image Updater neste repo |
| `platform/image-updater/webhook` | `argocd/argocd-image-updater-secret` | assinatura do webhook do GHCR |
| `platform/vault/backup` | `vault/vault-backup` | snapshot diário do Vault no R2 |
| `acerola/sync/server` | `acerola/acerola-sync` | server do Sync |
| `acerola/sync/postgres` | `acerola/acerola-sync-postgres` | Postgres do Sync (e o `DATABASE_URL`) |
| `acerola/sync/backup` | `acerola/acerola-sync-backup` | backup diário do Postgres no R2 |
| `acerola/reader/docs` | `acerola/acerola-reader-docs` | lista de APKs no R2 |

Os caminhos `platform/*` e o `ClusterSecretStore` são do `vinicius-gpl/config`. Os `acerola/*` são deste repo.

## Como cada app responde

| App | Tipo | Quem responde HTTP no pod |
|---|---|---|
| `acerola` (hub) | SSG: HTML pronto no build | Caddy |
| `acerola-brand` | SSG | Caddy |
| `acerola-reader-docs` | SSR: monta a página a cada visita, lê o R2 com chave | Node (SvelteKit adapter-node) |
| `acerola-reader-relay` | servidor | binário Rust (iroh-relay) |
| `acerola-sync` | API | binário Rust (axum) |

O NGINX Ingress só recebe a visita, faz o TLS e repassa ao Service. Ele não enxerga os arquivos de dentro do
pod, por isso cada app precisa de um servidor HTTP próprio.

## Endereços

| Endereço | O que é | Acesso |
|---|---|---|
| `acerola.app` | hub (o `www` faz 301 na Cloudflare) | público |
| `brand.acerola.app` | brand book | público |
| `docs.reader.acerola.app` | docs do Reader | público |
| `relay.acerola.app` | relay iroh | público |
| `api.sync.acerola.app` | API do Sync | público |
| `argo.nostradamus.vinicius-gpl.com` | Argo CD (só o `/api/webhook` é público) | VPN |
| `vault.nostradamus.vinicius-gpl.com` | Vault | VPN |
| `headlamp.nostradamus.vinicius-gpl.com` | Headlamp | VPN |
| `registry.nostradamus.vinicius-gpl.com` | zot (UI) | público com login |
| `image-updater.nostradamus.vinicius-gpl.com` | webhook do Image Updater (só `/webhook`) | público |
