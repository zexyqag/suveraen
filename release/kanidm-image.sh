# kanidm-image
# Pins the image each tenant's Kanidm runs to the version of the Kanidm client the servers build, $KANIDM_VERSION,
# which render holds it to: in the Kanidm app's image.env, by the digest that version's tag names when first pinned.
# Kanidm signs no images, so that first digest is all there is to trust, and a version already pinned keeps it. Prints
# the move it makes. Exits 3, changing nothing, while the registry has no image of that version yet.
app=kubernetes/apps/kanidm/app
release='[0-9]+[.][0-9]+[.][0-9]+'
cd "$(git rev-parse --show-toplevel)"
die() {
  echo "$*" >&2
  exit 1
}
[[ $KANIDM_VERSION =~ ^$release$ ]] || die "The servers' Kanidm client is at $KANIDM_VERSION, which is no release."
pin=$(cat "$app/image.env")
[[ $pin =~ ^tag=($release)@sha256:[0-9a-f]{64}$ ]] || die "$app/image.env holds $pin, not tag=<version>@<digest>."
pinned=${BASH_REMATCH[1]}
[ "$pinned" != "$KANIDM_VERSION" ] || exit 0
# Kanidm supports no downgrade, of its domain level or otherwise.
[ "$(printf '%s\n' "$pinned" "$KANIDM_VERSION" | sort -V | tail -n 1)" = "$KANIDM_VERSION" ] ||
  die "The servers' Kanidm client, $KANIDM_VERSION, is older than the image pinned, $pinned."
repository=$(yq -e .spec.values.controllers.kanidm.containers.app.image.repository "$app/helmrelease.yaml")
tags=$(regctl tag ls "$repository")
if ! grep -qxF -- "$KANIDM_VERSION" <<<"$tags"; then
  echo "$repository has no image of $KANIDM_VERSION, the servers' Kanidm client, yet." >&2
  exit 3
fi
digest=$(regctl image digest "$repository:$KANIDM_VERSION")
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || die "$repository:$KANIDM_VERSION has no digest but $digest."
printf 'tag=%s@%s\n' "$KANIDM_VERSION" "$digest" >"$app/image.env"
echo "kanidm: $pinned to $KANIDM_VERSION"
