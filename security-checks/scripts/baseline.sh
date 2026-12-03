#!/usr/bin/env bash
# Baseline do `semgrep ci`: o ponto onde o PR saiu da branch de destino (merge-base), não a ponta dela.
# Uso: baseline.sh <raiz-do-repo> <base-sha> <head-sha>
# Saída: sha=<merge-base>.
# Falha (código != 0) se os SHAs forem inválidos, se a base não estiver no clone (fetch-depth: 0?)
# ou se os dois históricos não tiverem ancestral comum: nunca imprime uma baseline nesse caso.
#
# O `semgrep ci` usa SEMGREP_BASELINE_REF direto como merge-base. Com a ponta da base, num PR atrasado
# tudo o que a base mudou depois que o PR saiu vira "mudança do PR", e o PR é cobrado por achados em
# arquivos que não tocou.
set -euo pipefail

root="${1:?}"; base="${2:?}"; head="${3:?}"

for s in "$base" "$head"; do
  [[ "$s" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]] || { echo "::error::SHA inválido" >&2; exit 2; }
done

sha=$(git -C "$root" merge-base --end-of-options "$base" "$head" 2>/dev/null) || {
  echo "::error::sem merge-base entre $base e $head (commit fora do clone ou históricos sem ancestral comum)" >&2
  exit 1
}

echo "sha=$sha"
