# Fonctions partagées par les scripts du TP.
CLUSTER_NAME=${CLUSTER_NAME:-webhook-tp}
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

info() { printf '\033[36m==>\033[0m %s\n' "$*"; }
die() { printf '\033[31mErreur :\033[0m %s\n' "$*" >&2; exit 1; }

need() {
  local missing=()
  for b in "$@"; do command -v "$b" >/dev/null 2>&1 || missing+=("$b"); done
  [[ ${#missing[@]} -eq 0 ]] || die "binaire(s) manquant(s) : ${missing[*]}"
}

is_kind() { [[ $(kubectl config current-context 2>/dev/null) == "kind-$CLUSTER_NAME" ]]; }

docker_arch() {
  case $(docker info --format '{{.Architecture}}' 2>/dev/null) in
    aarch64|arm64) echo arm64 ;;
    *) echo amd64 ;;
  esac
}

# Charge des images dans les nœuds kind (une seule plateforme : `kind load
# docker-image` échoue sur les images multi-plateformes du store containerd de Docker).
kind_load() {
  local arch tar img
  arch=$(docker_arch)
  tar=$(mktemp)
  for img in "$@"; do
    docker image inspect "$img" >/dev/null 2>&1 || docker pull -q --platform "linux/$arch" "$img" >/dev/null
    docker save --platform "linux/$arch" "$img" -o "$tar"
    kind load image-archive "$tar" --name "$CLUSTER_NAME" >/dev/null
  done
  rm -f "$tar"
}

# Charge une image locale dans le cluster (kind) ou la pousse vers GCP_IMAGE_REPO.
# Affiche la référence d'image à utiliser dans les manifests.
publish_image() {
  local img=$1
  if is_kind; then
    kind_load "$img"
    echo "$img"
  else
    [[ -n "${GCP_IMAGE_REPO:-}" ]] || die "GCP_IMAGE_REPO doit pointer vers un dépôt Artifact Registry (ex. europe-west1-docker.pkg.dev/<projet>/<dépôt>)"
    docker tag "$img" "$GCP_IMAGE_REPO/$img" && docker push -q "$GCP_IMAGE_REPO/$img" >/dev/null
    echo "$GCP_IMAGE_REPO/$img"
  fi
}

pull_policy() { if is_kind; then echo IfNotPresent; else echo Always; fi; }

# Appelle l'API du validator via le proxy de l'API server (pas de port-forward).
VALIDATOR_PROXY=/api/v1/namespaces/ctf-observer/services/ctf-validator:8080/proxy
validator_get() { kubectl get --raw "$VALIDATOR_PROXY$1"; }
validator_post() { # $1 = chemin, $2 = fichier JSON
  kubectl create --raw "$VALIDATOR_PROXY$1" -f "$2"
}
