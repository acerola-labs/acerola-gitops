# acerola-gitops

Manifests Kubernetes dos apps Acerola, aplicados pelo Argo CD no k3s do hetzner. Os repositórios de código
só publicam a imagem no GHCR. Tudo o que é de servidor fica aqui: deploy, domínio, banco e backup. Os
segredos ficam no Vault, e aqui fica só qual segredo cada app recebe.

```mermaid
%%{init: {"theme": "base", "flowchart": {"curve": "basis", "nodeSpacing": 40, "rankSpacing": 55}, "themeVariables": {"fontFamily": "IBM Plex Sans, Segoe UI, sans-serif", "fontSize": "15px", "lineColor": "#8a948f", "textColor": "#7d8783", "tertiaryTextColor": "#3f3e3a", "edgeLabelBackground": "#ecebe6", "clusterBkg": "transparent", "clusterBorder": "#8a948f", "titleColor": "#8a948f", "signalColor": "#8a948f", "signalTextColor": "#8a948f", "labelTextColor": "#8a948f", "loopTextColor": "#8a948f", "actorBkg": "#ecebfd", "actorBorder": "#5a50c0", "actorTextColor": "#3a3290", "actorLineColor": "#8a948f", "noteBkgColor": "#fdf3d8", "noteBorderColor": "#a8740a", "noteTextColor": "#6b4700", "sequenceNumberColor": "#ffffff", "primaryColor": "#1a7a5e"}}}%%
flowchart TB
  subgraph gh[" GitHub "]
    direction LR
    repo["<b>repo do app</b><br/>tag vX.Y.Z"]:::git
    actions["<b>Actions</b><br/>amd64 + arm64"]:::git
    ghcr[("<b>GHCR</b><br/>imagem:X.Y.Z")]:::git
    gitops["<b>acerola-gitops</b><br/>newTag no kustomization"]:::git
  end
  subgraph k3s[" k3s · Hetzner "]
    direction LR
    iu["<b>Image Updater</b>"]:::k8s
    argo["<b>Argo CD</b>"]:::k8s
    apps["<b>namespace acerola</b><br/>pod novo, sem downtime"]:::k8s
  end
  repo -->|tag| actions -->|push| ghcr
  ghcr ==>|1 · webhook package| iu
  iu -->|2 · commit na main| gitops
  gitops ==>|3 · webhook push| argo
  argo -->|4 · aplica| apps
  classDef ext fill:#ecebe6,stroke:#8a8880,color:#3f3e3a,stroke-width:1.5px
  classDef git fill:#ecebfd,stroke:#5a50c0,color:#3a3290,stroke-width:1.5px
  classDef k8s fill:#e2f3ec,stroke:#1a7a5e,color:#0d4f3c,stroke-width:1.5px
  classDef vault fill:#fdf3d8,stroke:#a8740a,color:#6b4700,stroke-width:1.5px
  classDef vpn fill:#e4eefb,stroke:#2f64b3,color:#1d4683,stroke-width:1.5px
  style gh fill:transparent,stroke:#5a50c0,stroke-dasharray:6 4
  style k3s fill:transparent,stroke:#1a7a5e,stroke-dasharray:6 4
```

O desenho completo (release passo a passo, quem escuta o quê, webhook e segredos) está em
[`docs/arquitetura.md`](docs/arquitetura.md).

## Apps

| App | Imagem | Domínio | Porta | Saúde |
|---|---|---|---|---|
| [`acerola`](apps/acerola/) | `ghcr.io/acerola-labs/acerola` | `acerola.app` | 3000 | `/` |
| [`acerola-brand`](apps/acerola-brand/) | `ghcr.io/acerola-labs/acerola-brand` | `brand.acerola.app` | 3000 | `/` |
| [`acerola-reader-docs`](apps/acerola-reader-docs/) | `ghcr.io/acerola-labs/acerola-reader-docs` | `docs.reader.acerola.app` | 3000 | `/` |
| [`acerola-reader-relay`](apps/acerola-reader-relay/) | `ghcr.io/acerola-labs/acerola-relay` | `relay.reader.acerola.app`, `relay.acerola.app` | 8080 | `/healthz` |
| [`acerola-sync`](apps/acerola-sync/) | `ghcr.io/acerola-labs/acerola-sync-server` | `api.sync.acerola.app` | 3010 | `/health` |

O Crew é app local e não roda aqui.

O `www.acerola.app` não chega ao cluster: uma Redirect Rule da Cloudflare responde 301 para
`https://acerola.app`, mantendo caminho e query (o registro `www` é `AAAA 100::` com proxy).

Cada pasta em `apps/` é um Kustomize com `deployment.yaml`, `service.yaml`, `ingress.yaml` e o
`kustomization.yaml`. O namespace `acerola` tem um `LimitRange` (`argocd/namespace.yaml`): container sem
`limits` ganha 256Mi, e nenhum passa de 1Gi. A tag da imagem fica no `images` do `kustomization.yaml`. Todos rodam sem root, com o
sistema de arquivos só leitura e com `requests`/`limits` de memória. O `acerola-sync` também tem o Postgres
dele (`postgres.yaml`) e o backup diário (`backup.yaml`).

## Como funciona

- **[`argocd/`](argocd/):** uma Application por app (`applications.yaml`) e o `ImageUpdater`
  (`image-updater.yaml`). A Application raiz que aplica esta pasta fica no `vinicius-gpl/config`, que é quem
  instala o k3s, o Argo CD, o Image Updater, o Vault e o External Secrets Operator.
- **Versão nova (ninguém edita manifest na mão):**
  1. Uma tag de release no repositório do app publica `X.Y.Z` no GHCR.
  2. O GitHub avisa o Image Updater pelo webhook `package` da org (o polling de ~2 min fica de reserva), e
     ele grava o `newTag` no `kustomization.yaml` do app, com um commit na `main`.
  3. O push desse commit dispara o webhook, e o Argo CD aplica na hora.
  4. Para voltar de versão, reverta esse commit ou troque o `newTag` por PR.
- **Só `X.Y.Z` vale:** as tags por arquitetura (`X.Y.Z-amd64`), de alpha e beta e de cache ficam de fora.
- **Escrita do Image Updater:** usa um token fine-grained do GitHub com escrita **só neste repositório**,
  por HTTPS. Ele fica no Vault (`secret/platform/image-updater/git`), e o ESO o entrega na Secret
  `argocd/git-creds`. O token expira: renove no GitHub e grave o novo no Vault. A `main` aceita o push dessa chave, e o resto entra por PR (`develop` → `main`).
- **TLS:** cert-manager (ClusterIssuer `letsencrypt`, DNS-01 na Cloudflare). O token da Cloudflare do cluster
  precisa da zona `acerola.app`.

## Segredos

**As imagens não sabem que o Vault existe.** Cada app só lê variáveis de ambiente, as mesmas que o `.env` do
`compose.yml` dá quando roda local. Quem busca no Vault é o External Secrets Operator (ESO), do lado do
cluster:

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

- Cada app com segredo tem um `external-secret.yaml`. Ele diz qual caminho do Vault vira qual Secret. As
  chaves do caminho viram os nomes das variáveis, e o git só guarda essa ligação, nenhum valor.
- O `ClusterSecretStore` `vault`, que diz como o ESO entra no Vault (login Kubernetes, KV v2 em `secret/`),
  é da plataforma e fica no `vinicius-gpl/config`.
- Para gravar ou trocar um valor, pela VPN:

  ```bash
  vault kv put secret/acerola/sync/server ENCRYPTION_KEY=… ANILIST_CLIENT_ID=… ALLOWED_ANILIST_USER_ID=…
  ```

  O ESO atualiza a Secret em até 1 h (`refreshInterval`). Variável de ambiente não muda num pod que já
  está rodando, então depois disso rode `kubectl -n acerola rollout restart deployment/<app>`.

| Caminho no Vault | Secret | App | Chaves |
|---|---|---|---|
| `acerola/reader/docs` | `acerola-reader-docs` | acerola-reader-docs | `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` (R2 só leitura) |
| `acerola/sync/server` | `acerola-sync` | acerola-sync | `ENCRYPTION_KEY`, `ANILIST_CLIENT_ID`, `ALLOWED_ANILIST_USER_ID` |
| `acerola/sync/postgres` | `acerola-sync-postgres` | acerola-sync | `POSTGRES_PASSWORD` |
| `acerola/sync/backup` | `acerola-sync-backup` | acerola-sync | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `R2_ENDPOINT`, `BACKUP_BUCKET` |

- **A senha do Postgres fica num lugar só** (`acerola/sync/postgres`). O `DATABASE_URL` do server é montado
  pelo ESO a partir dela.
- **O `ENCRYPTION_KEY` do sync tem que ser o de hoje:** é ele que abre os tokens do AniList já gravados.
- **hub, brand e relay não têm segredo.** O relay é aberto a qualquer cliente (`access = everyone`), porque
  os apps não mandam token.

## Migrar o banco do Sync

O banco hoje é o container `postgres` do `config` no hetzner, e o destino é o StatefulSet
`acerola-sync-postgres`. Com o Sync parado:

```bash
# no hetzner: dump só do banco do Sync
docker exec postgres pg_dump -U postgres -d acerola_sync -Fc > acerola-sync.dump

# no cluster: restore no Postgres novo (o banco e o usuário já existem pelas variáveis da imagem)
kubectl -n acerola cp acerola-sync.dump acerola-sync-postgres-0:/tmp/acerola-sync.dump
kubectl -n acerola exec acerola-sync-postgres-0 -- \
  pg_restore -U acerola_sync -d acerola_sync --no-owner --role=acerola_sync /tmp/acerola-sync.dump
```

O container antigo fica parado, sem ser apagado, até o Sync novo estar validado: ele é o rollback.

## Backup

O CronJob `acerola-sync-backup` roda todo dia às 03:30 (horário de Brasília). Ele faz `pg_dump -Fc` e manda
o arquivo para `s3://$BACKUP_BUCKET/acerola-sync/<data>.dump` no R2. A retenção é uma regra de lifecycle no
bucket. Para restaurar, baixe o `.dump` e rode o mesmo `pg_restore` de cima.

## Primeira subida

Até cada app ter uma release nova, a imagem dele ainda não existe no GHCR. As tags que já existem foram
criadas antes do build da imagem, e o `newTag` de cada `kustomization.yaml` é a versão atual. Até lá, o pod
fica em `ImagePullBackOff`, e a próxima release resolve sozinha. Depois do primeiro push, marque cada
pacote como público em *Package settings*, porque pacote novo de organização nasce privado.
