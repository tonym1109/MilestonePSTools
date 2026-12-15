#!/usr/bin/env bash
# Publie un commit de la branche de developpement (DEV) sur la branche "main" (livrable).
#
# Principe (aucune reecriture d'historique, aucun force-push) :
#   1. l'arbre de main = l'arbre du commit DEV, filtre par release-files.txt ;
#   2. un commit "Version X.Y.Z" est cree avec DEUX parents : l'ancien main et le commit DEV.
#      main avance donc toujours "en avance rapide" et le lien avec DEV reste visible ;
#   3. ce commit est pousse sur main (refuse par git si main a bouge entre-temps).
#
# Usage : tools/Publish-ToMain.sh [commit-DEV]    (par defaut : HEAD)
#         DRY_RUN=1 tools/Publish-ToMain.sh       (construit et verifie sans pousser)
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
DEV_COMMIT=$(git rev-parse --verify "${1:-HEAD}^{commit}")
LIST=release-files.txt

[ -n "$(git status --porcelain --untracked-files=no)" ] && echo "Attention : modifications non commitees (ignorees, seul $DEV_COMMIT est publie)." >&2

git fetch --quiet origin main
OLD_MAIN=$(git rev-parse --verify origin/main)

# La liste blanche est lue dans le commit publie (pas dans le dossier de travail)
mapfile -t PATHS < <(git show "$DEV_COMMIT:$LIST" | sed -e 's/\r$//' -e '/^\s*#/d' -e '/^\s*$/d')
[ ${#PATHS[@]} -gt 0 ] || { echo "Liste blanche vide." >&2; exit 1; }

VERSION=$(git show "$DEV_COMMIT:src/Version.ps1" | sed -n "s/^\s*\$script:AppVersion\s*=\s*'\([0-9.]*\)'.*/\1/p")
[ -n "$VERSION" ] || { echo "Version introuvable dans src/Version.ps1." >&2; exit 1; }

# Index temporaire : le dossier de travail et l'index normal ne sont pas touches
TMP_INDEX=$(mktemp)
trap 'rm -f "$TMP_INDEX"' EXIT
export GIT_INDEX_FILE="$TMP_INDEX"
git read-tree --empty
for p in "${PATHS[@]}"; do
  p=${p%/}
  if ! git cat-file -e "$DEV_COMMIT:$p" 2>/dev/null; then
    echo "Absent du commit DEV : $p" >&2; exit 1
  fi
  git ls-tree -r --full-tree "$DEV_COMMIT" -- "$p" |
    while IFS=$'\t' read -r meta path; do
      set -- $meta
      printf '%s %s\t%s\n' "$1" "$3" "$path"
    done | git update-index --index-info
done
TREE=$(git write-tree)
unset GIT_INDEX_FILE

# Release GitHub "v<version>" (installation directe depuis l'application) : on pousse
# seulement le TAG sur le commit de main. Le workflow .github/workflows/release-sha256.yml
# (publie lui aussi sur main) cree alors la release avec les notes du CHANGELOG et
# ajoute l'empreinte "sha256: ..." de l'archive que l'application telechargera.
publish_release() {
  local commit=$1 tag="v$VERSION"
  if git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null 2>&1; then
    echo "Tag $tag deja present : rien a faire."; return 0
  fi
  if [ "${DRY_RUN:-0}" = 1 ]; then echo "DRY_RUN : tag $tag non pousse."; return 0; fi
  git push origin "$commit:refs/tags/$tag"
  echo "Tag $tag pousse : le workflow GitHub cree la release et son empreinte."
}

if [ "$TREE" = "$(git rev-parse "$OLD_MAIN^{tree}")" ]; then
  echo "main contient deja exactement ces fichiers : rien a publier."
  publish_release "$OLD_MAIN"
  exit 0
fi

MSG="Version $VERSION

Publication de la branche de developpement ($DEV_COMMIT) sur main,
limitee aux fichiers utiles sur site (release-files.txt)."
NEW_MAIN=$(git commit-tree "$TREE" -p "$OLD_MAIN" -p "$DEV_COMMIT" -m "$MSG")

# Verifications avant d'envoyer
git merge-base --is-ancestor "$OLD_MAIN" "$NEW_MAIN"
echo "Commit main : $NEW_MAIN (version $VERSION, $(git ls-tree -r "$NEW_MAIN" | wc -l) fichiers)"
git ls-tree -r --name-only "$NEW_MAIN" | sed 's#/.*##' | sort | uniq -c

if [ "${DRY_RUN:-0}" = 1 ]; then echo "DRY_RUN : rien n'est pousse."; publish_release "$NEW_MAIN"; exit 0; fi
git push origin "$NEW_MAIN:refs/heads/main"
echo "main publie en version $VERSION."
publish_release "$NEW_MAIN"
