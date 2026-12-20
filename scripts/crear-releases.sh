#!/usr/bin/env bash
# =====================================================================
# ETIQUETAS Y RELEASES DE GITHUB (v0.88.0, MP-C2): una por versión del CHANGELOG, sobre su commit de fusión en main y
# con su apartado del CHANGELOG como texto.
#   · el commit de cada versión: el primer commit de main (primer padre) que añade su «## [x.y.z]» al CHANGELOG
#     (la fusión de su PR; en las versiones sin PR, el commit directo). Varias versiones de una misma PR comparten commit;
#   · se puede ejecutar varias veces: salta las versiones que ya tienen Release;
#   · solo la versión más alta queda como «Latest».
# Lo lanza el flujo «Releases» de GitHub Actions (botón Run workflow). En local necesita git, gh con permiso de
# escritura en el repositorio y python3:
#   scripts/crear-releases.sh                 → de la v0.45.0 a la última del CHANGELOG
#   scripts/crear-releases.sh 0.88.0          → desde esa versión
#   scripts/crear-releases.sh 0.88.0 --prueba → solo enseña lo que haría
# Después de fusionar cada versión se lanza otra vez (salta las que ya existen).
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

desde="${1:-0.45.0}"
[[ "$desde" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Versión no válida: $desde (ejemplo: 0.45.0)"; exit 1; }
prueba="${2:-}"
repo="${GH_REPO:-Diosvely/MiniERP}"

git fetch --quiet origin main
[[ "$(git rev-parse --is-shallow-repository)" == "true" ]] && git fetch --quiet --unshallow origin main || true

# Las versiones del CHANGELOG desde «desde», de menor a mayor
mapfile -t versiones < <(python3 - "$desde" <<'EOF'
import re, sys
k = lambda v: tuple(int(x) for x in v.split('.'))
vs = re.findall(r'^## \[(\d+\.\d+\.\d+)\]', open('CHANGELOG.md', encoding='utf-8').read(), re.M)
for v in sorted({v for v in vs if k(v) >= k(sys.argv[1])}, key=k): print(v)
EOF
)
ultima="$(python3 -c "import re;print(re.search(r'^## \[(\d+\.\d+\.\d+)\]', open('CHANGELOG.md', encoding='utf-8').read(), re.M).group(1))")"

for v in "${versiones[@]}"; do
  tag="v$v"
  if gh api "repos/$repo/releases/tags/$tag" >/dev/null 2>&1; then echo "= $tag ya tiene Release"; continue; fi
  commits="$(git log --first-parent --reverse --format=%H -S"## [$v]" origin/main -- CHANGELOG.md)"   # sin «| head»: con pipefail cortaría el guion
  commit="${commits%%$'\n'*}"
  if [[ -z "$commit" ]]; then echo "✗ $tag: no está en main (¿sin fusionar?)"; continue; fi
  # El apartado del CHANGELOG de esa versión (sin su título)
  cuerpo="$(python3 - "$v" <<'EOF'
import re, sys
t = open('CHANGELOG.md', encoding='utf-8').read()
m = re.search(r'^## \[' + re.escape(sys.argv[1]) + r'\][^\n]*\n(.*?)(?=^## \[|\Z)', t, re.M | re.S)
print(m.group(1).strip())
EOF
)"
  fecha="$(grep -m1 -oP "^## \[$v\] - \K[0-9-]+" CHANGELOG.md || true)"
  latest=false; [[ "$v" == "$ultima" ]] && latest=true
  if [[ "$prueba" == "--prueba" ]]; then echo "→ $tag sobre ${commit:0:7} ($fecha) latest=$latest"; continue; fi
  gh api -X POST "repos/$repo/releases" -f tag_name="$tag" -f target_commitish="$commit" -f name="$tag · $fecha" \
    -f body="$cuerpo" -f make_latest="$latest" >/dev/null
  echo "✓ $tag sobre ${commit:0:7}"
done
