#!/usr/bin/env bash
# Vérifie que chaque paquet de package-lock.json a été publié il y a au moins N jours.
# Usage : ./check-release-age.sh [jours=30] [lockfile=package-lock.json]
set -euo pipefail

min_days="${1:-30}"
lockfile="${2:-package-lock.json}"

[[ "$min_days" =~ ^[0-9]+$ ]] || { echo "Usage : $0 [jours] [lockfile]" >&2; exit 2; }
[[ -f "$lockfile" ]] || { echo "Fichier introuvable : $lockfile" >&2; exit 2; }
for cmd in npm jq; do
    command -v "$cmd" >/dev/null || { echo "Commande manquante : $cmd" >&2; exit 2; }
done

# Une ligne « nom␟version␟source » par paquet téléchargé. Le séparateur \x1f
# (et non une tabulation) évite que bash fusionne les champs vides : une version
# absente donne alors un paquet INCONNU au lieu de décaler les colonnes.
# On ignore le projet racine, les workspaces/liens locaux et les dépendances
# embarquées (inBundle) : leur code est figé dans le tarball du paquet parent,
# dont la date est vérifiée.
deps=$(jq -r '
.packages | to_entries[]
| select(.key | contains("node_modules/"))
| select(.value.link != true and .value.inBundle != true)
| [ (.value.name // (.key | split("node_modules/") | last)),
(.value.version // ""),
(.value.resolved // "") ]
| join("\u001f")' "$lockfile" | sort -u)

now=$(date +%s)
checked=0
failed=0

while IFS=$'\x1f' read -r name version resolved; do
    [[ -n "$name" ]] || continue
    checked=$((checked + 1))
    pkg="$name@$version"

    if [[ "$resolved" != https://registry.npmjs.org/* ]]; then
        printf '⚠️  NON-NPM  %-50s %s\n' "$pkg" "${resolved:-(aucune source)}"
        failed=1; continue
    fi

  # Date lue sur le registre officiel (celui d'où vient le tarball), en texte brut
  # même si l'.npmrc contient json=true.
  published=$(npm view "$name" "time[$version]" --registry=https://registry.npmjs.org/ --json=false \
      </dev/null 2>/dev/null) || published=""
  # Date ISO (ex. 2024-05-01T12:34:56.789Z) -> timestamp Unix, via jq pour rester portable (Linux/macOS).
  ts=$(jq -rn --arg d "$published" '$d | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601' 2>/dev/null) || ts=""

  if [[ -z "$ts" ]]; then
      printf '⚠️  INCONNU  %-50s (date de publication introuvable)\n' "$pkg"
      failed=1; continue
  fi

  age=$(( (now - ts) / 86400 ))
  if (( age < min_days )); then
      printf '❌ RÉCENT   %-50s %4d j  (%s)\n' "$pkg" "$age" "$published"
      failed=1
  else
      printf '✅ OK       %-50s %4d j  (%s)\n' "$pkg" "$age" "$published"
  fi
done <<< "$deps"

echo
echo "Paquets vérifiés : $checked (âge minimum : $min_days j)"
if (( failed )); then
    echo "❌ ÉCHEC"
    exit 1
fi
echo "✅ OK"

echo "npm audit signatures"
npm audit signatures
