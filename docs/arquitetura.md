# Arquitetura

O mapa da infra dos apps Acerola: as máquinas, o caminho de uma release até o ar, quem escuta o quê e onde
ficam os segredos. O como fazer de cada app está no [README](../README.md).

## Visão geral

```mermaid
%%{init: {"theme": "base", "flowchart": {"curve": "basis", "nodeSpacing": 40, "rankSpacing": 55}, "themeVariables": {"fontFamily": "IBM Plex Sans, Segoe UI, sans-serif", "fontSize": "15px", "lineColor": "#8a948f", "textColor": "#7d8783", "tertiaryTextColor": "#3f3e3a", "edgeLabelBackground": "#ecebe6", "clusterBkg": "transparent", "clusterBorder": "#8a948f", "titleColor": "#8a948f", "signalColor": "#8a948f", "signalTextColor": "#8a948f", "labelTextColor": "#8a948f", "loopTextColor": "#8a948f", "actorBkg": "#ecebfd", "actorBorder": "#5a50c0", "actorTextColor": "#3a3290", "actorLineColor": "#8a948f", "noteBkgColor": "#fdf3d8", "noteBorderColor": "#a8740a", "noteTextColor": "#6b4700", "sequenceNumberColor": "#ffffff", "primaryColor": "#1a7a5e"}}}%%
flowchart TB
  subgraph github[" GitHub "]
    direction LR
    code["<b>repos dos apps</b><br/>tag de release"]:::git
    ghcr[("<b>GHCR</b><br/>imagens")]:::git
    gitops["<b>acerola-gitops</b><br/>manifests"]:::git
  end

  user(["<b>Usuários</b><br/>internet"]):::ext
  you(["<b>Você</b><br/>PC na VPN"]):::vpn

  subgraph oracle[" Oracle · vivy "]
    direction LR
    nb["<b>NetBird server</b><br/>a VPN"]:::vpn
    caddy["<b>Caddy de borda</b>"]:::ext
  end

  subgraph hetzner[" Hetzner · nostradamus · k3s "]
    direction TB
    iu["<b>Image Updater</b>"]:::k8s
    zot[("<b>zot</b><br/>espelho do GHCR")]:::k8s
    argo["<b>Argo CD</b>"]:::k8s
    vault[("<b>Vault</b><br/>+ External Secrets")]:::vault
    nginx["<b>NGINX Ingress</b><br/>80/443 · cert-manager"]:::k8s
    apps["<b>namespace acerola</b><br/>hub · brand · reader-docs<br/>reader-relay · sync · Postgres"]:::k8s
  end

  code -->|Actions| ghcr
  ghcr ==>|1 · webhook package| iu
  iu -->|2 · commit newTag| gitops
  gitops ==>|3 · webhook push| argo
  argo -->|4 · aplica| apps
  ghcr -->|pull| zot -->|imagem| apps
  vault -->|Secret| apps
  you -.->|VPN| nb -.->|"painéis *.nostradamus"| nginx
  user -->|"*.acerola.app"| nginx --> apps
  classDef ext fill:#ecebe6,stroke:#8a8880,color:#3f3e3a,stroke-width:1.5px
  classDef git fill:#ecebfd,stroke:#5a50c0,color:#3a3290,stroke-width:1.5px
  classDef k8s fill:#e2f3ec,stroke:#1a7a5e,color:#0d4f3c,stroke-width:1.5px
  classDef vault fill:#fdf3d8,stroke:#a8740a,color:#6b4700,stroke-width:1.5px
  classDef vpn fill:#e4eefb,stroke:#2f64b3,color:#1d4683,stroke-width:1.5px
  style oracle fill:transparent,stroke:#8a8880,stroke-dasharray:6 4
  style hetzner fill:transparent,stroke:#1a7a5e,stroke-dasharray:6 4
  style github fill:transparent,stroke:#5a50c0,stroke-dasharray:6 4
```

- **Hetzner** roda tudo do Acerola num k3s de um nó (3,5 GB, sem Docker).
- **Oracle** roda só o NetBird e o Caddy de borda.
- **Painéis** (`argo`, `vault`, `headlamp` em `*.nostradamus.vinicius-gpl.com`) só abrem pela VPN. Só o
  `/api/webhook` do Argo é público.

## Uma release até o ar

Exemplo com o hub indo de `0.6.0` para `0.7.0`. Você só cria a tag. Ninguém edita manifest na mão.

```mermaid
%%{init: {"theme": "base", "flowchart": {"curve": "basis", "nodeSpacing": 40, "rankSpacing": 55}, "themeVariables": {"fontFamily": "IBM Plex Sans, Segoe UI, sans-serif", "fontSize": "15px", "lineColor": "#8a948f", "textColor": "#7d8783", "tertiaryTextColor": "#3f3e3a", "edgeLabelBackground": "#ecebe6", "clusterBkg": "transparent", "clusterBorder": "#8a948f", "titleColor": "#8a948f", "signalColor": "#8a948f", "signalTextColor": "#8a948f", "labelTextColor": "#8a948f", "loopTextColor": "#8a948f", "actorBkg": "#ecebfd", "actorBorder": "#5a50c0", "actorTextColor": "#3a3290", "actorLineColor": "#8a948f", "noteBkgColor": "#fdf3d8", "noteBorderColor": "#a8740a", "noteTextColor": "#6b4700", "sequenceNumberColor": "#ffffff", "primaryColor": "#1a7a5e"}}}%%
sequenceDiagram
  autonumber
  actor V as Você
  box rgba(90,80,192,0.10) GitHub
    participant A as Actions
    participant G as GHCR
    participant GO as acerola-gitops
  end
  box rgba(26,122,94,0.10) k3s · Hetzner
    participant IU as Image Updater
    participant AR as Argo CD
    participant C as containerd
    participant Z as zot
  end

  V->>A: tag v0.7.0
  rect rgba(90,80,192,0.08)
    Note over A,G: build (5–15 min)
    A->>G: push 0.7.0-amd64, 0.7.0-arm64, 0.7.0
  end
  rect rgba(26,122,94,0.08)
    Note over G,AR: segundos
    G-)IU: webhook package · 0.7.0
    IU->>GO: commit newTag 0.6.0 → 0.7.0
    GO-)AR: webhook push
    AR->>C: Deployment com 0.7.0
  end
  rect rgba(168,116,10,0.08)
    Note over C,Z: imagem
    C->>Z: pull ghcr.io/acerola-labs/acerola:0.7.0
    Z->>G: não tenho: busco
    G-->>Z: imagem (o zot guarda)
    Z-->>C: imagem
  end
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

```mermaid
%%{init: {"theme": "base", "flowchart": {"curve": "basis", "nodeSpacing": 40, "rankSpacing": 55}, "themeVariables": {"fontFamily": "IBM Plex Sans, Segoe UI, sans-serif", "fontSize": "15px", "lineColor": "#8a948f", "textColor": "#7d8783", "tertiaryTextColor": "#3f3e3a", "edgeLabelBackground": "#ecebe6", "clusterBkg": "transparent", "clusterBorder": "#8a948f", "titleColor": "#8a948f", "signalColor": "#8a948f", "signalTextColor": "#8a948f", "labelTextColor": "#8a948f", "loopTextColor": "#8a948f", "actorBkg": "#ecebfd", "actorBorder": "#5a50c0", "actorTextColor": "#3a3290", "actorLineColor": "#8a948f", "noteBkgColor": "#fdf3d8", "noteBorderColor": "#a8740a", "noteTextColor": "#6b4700", "sequenceNumberColor": "#ffffff", "primaryColor": "#1a7a5e"}}}%%
flowchart LR
  push["<b>git push</b><br/>na main"]:::git
  gh["<b>GitHub</b><br/>POST + X-Hub-Signature-256"]:::git
  nginx["<b>NGINX</b><br/>só /api/webhook é público"]:::k8s
  argo{"<b>argocd-server</b><br/>assinatura confere?"}:::k8s
  drop["descarta"]:::ext
  apps["<b>Applications</b><br/>deste repo e branch"]:::k8s
  push --> gh --> nginx --> argo
  argo -->|não| drop
  argo -->|sim| apps
  apps -->|relê o git agora| apps
  classDef ext fill:#ecebe6,stroke:#8a8880,color:#3f3e3a,stroke-width:1.5px
  classDef git fill:#ecebfd,stroke:#5a50c0,color:#3a3290,stroke-width:1.5px
  classDef k8s fill:#e2f3ec,stroke:#1a7a5e,color:#0d4f3c,stroke-width:1.5px
  classDef vault fill:#fdf3d8,stroke:#a8740a,color:#6b4700,stroke-width:1.5px
  classDef vpn fill:#e4eefb,stroke:#2f64b3,color:#1d4683,stroke-width:1.5px
```

- O segredo é o mesmo nos webhooks deste repo e do `config` e na `argocd-secret` do cluster. Ele vem da
  secret `ARGOCD_WEBHOOK_SECRET` do environment `hetzner` do `config`, gravada pelo deploy do Argo.
- O aviso não carrega manifest. Quem busca o conteúdo é o Argo, com as credenciais dele.

## Segredos

Duas casas, com papéis separados. O GitHub guarda só o que o Ansible precisa para montar o servidor. Tudo o
que os apps usam fica no Vault, e as imagens não sabem que ele existe.

```mermaid
%%{init: {"theme": "base", "flowchart": {"curve": "basis", "nodeSpacing": 40, "rankSpacing": 55}, "themeVariables": {"fontFamily": "IBM Plex Sans, Segoe UI, sans-serif", "fontSize": "15px", "lineColor": "#8a948f", "textColor": "#7d8783", "tertiaryTextColor": "#3f3e3a", "edgeLabelBackground": "#ecebe6", "clusterBkg": "transparent", "clusterBorder": "#8a948f", "titleColor": "#8a948f", "signalColor": "#8a948f", "signalTextColor": "#8a948f", "labelTextColor": "#8a948f", "loopTextColor": "#8a948f", "actorBkg": "#ecebfd", "actorBorder": "#5a50c0", "actorTextColor": "#3a3290", "actorLineColor": "#8a948f", "noteBkgColor": "#fdf3d8", "noteBorderColor": "#a8740a", "noteTextColor": "#6b4700", "sequenceNumberColor": "#ffffff", "primaryColor": "#1a7a5e"}}}%%
flowchart LR
  vault[("<b>Vault</b><br/>secret/&lt;grupo&gt;/&lt;app&gt;/&lt;peça&gt;")]:::vault
  eso["<b>External Secrets</b><br/>login Kubernetes"]:::vault
  sec["<b>Secret</b><br/>do namespace"]:::k8s
  pod["<b>container</b><br/>só variáveis de ambiente"]:::k8s
  vault -->|lê| eso -->|cria| sec -->|envFrom| pod
  classDef ext fill:#ecebe6,stroke:#8a8880,color:#3f3e3a,stroke-width:1.5px
  classDef git fill:#ecebfd,stroke:#5a50c0,color:#3a3290,stroke-width:1.5px
  classDef k8s fill:#e2f3ec,stroke:#1a7a5e,color:#0d4f3c,stroke-width:1.5px
  classDef vault fill:#fdf3d8,stroke:#a8740a,color:#6b4700,stroke-width:1.5px
  classDef vpn fill:#e4eefb,stroke:#2f64b3,color:#1d4683,stroke-width:1.5px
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
| `relay.reader.acerola.app` | relay iroh | público |
| `relay.acerola.app` | relay iroh (endereço antigo, dos apps já instalados) | público |
| `api.sync.acerola.app` | API do Sync | público |
| `argo.nostradamus.vinicius-gpl.com` | Argo CD (só o `/api/webhook` é público) | VPN |
| `vault.nostradamus.vinicius-gpl.com` | Vault | VPN |
| `headlamp.nostradamus.vinicius-gpl.com` | Headlamp | VPN |
| `registry.nostradamus.vinicius-gpl.com` | zot (UI) | público com login |
| `image-updater.nostradamus.vinicius-gpl.com` | webhook do Image Updater (só `/webhook`) | público |
