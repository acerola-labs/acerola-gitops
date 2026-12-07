#!/usr/bin/env bash
# Sela um Secret para o git: lê as variáveis de um .env local (fora do git), gera o SealedSecret com a chave
# pública do controller do cluster e o lista no kustomization.yaml do app.
#
#   scripts/seal.sh <app> <secret> <arquivo.env>
#   scripts/seal.sh acerola-sync acerola-sync secrets/acerola-sync.env
#
# Precisa de kubectl e kubeseal apontando para o cluster (o kubeconfig do k3s, pela VPN). Só o controller
# (kube-system/sealed-secrets-controller) abre o resultado, então o .yaml pode ir para o repositório público.
# O .env não: secrets/*.env está no .gitignore. Os nomes de cada Secret estão em secrets/*.env.example.
set -euo pipefail

app="$1"
secret="$2"
envfile="$3"
dir="apps/$app"
out="$dir/$secret.sealed.yaml"

[ -d "$dir" ] || { echo "App não existe: $dir" >&2; exit 1; }
[ -f "$envfile" ] || { echo "Arquivo não existe: $envfile" >&2; exit 1; }

kubectl create secret generic "$secret" --namespace acerola --from-env-file="$envfile" \
  --dry-run=client -o yaml \
  | kubeseal --controller-namespace kube-system --controller-name sealed-secrets-controller \
      --format yaml > "$out"

# Lista o arquivo em resources, logo depois da última entrada, se ainda não estiver lá.
if ! grep -q "  - $secret.sealed.yaml" "$dir/kustomization.yaml"; then
  awk -v line="  - $secret.sealed.yaml" '
    /^resources:/ { inres = 1; print; next }
    inres && !/^  - / { print line; inres = 0 }
    { print }
    END { if (inres) print line }
  ' "$dir/kustomization.yaml" > "$dir/kustomization.yaml.tmp"
  mv "$dir/kustomization.yaml.tmp" "$dir/kustomization.yaml"
fi

echo "Selado: $out"
