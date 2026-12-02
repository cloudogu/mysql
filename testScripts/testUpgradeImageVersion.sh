#!/bin/bash
# Exercise the release and development images made by the local build, without importing either into a cluster.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
release=$(jq -er .Version "$repo/dogu.json")
dev="${release%-*}-$(date +%s)"
tag="mysql-upgrade-version-test-$$"
trap 'docker image rm "$tag:$release" "$tag:$dev" >/dev/null 2>&1 || :' EXIT
make -C "$repo" docker-dev-tag STAGE=development RUNTIME_ENV=local "IMAGE=$tag:$release" "IMAGE_DEV=$tag" \
  "DOGU_DEV_VERSION=$dev" "BINARY_YQ=$(command -v yq || echo "$repo/.bin/yq")"

for image_version in "$release" "$dev"; do
  docker run --rm --network none --tmpfs /var/lib/mysql --entrypoint bash "$tag:$image_version" -ceu '
    source /startup.sh
    touch "$MYSQL_VOLUME/auto.cnf"
    doguctl() {
      case "$2" in
        local_state) echo empty ;;
        upgrade_dump_id) echo "exporting:$reserved" ;;
        *) return 1 ;;
      esac
    }
    removeSocketIfExists() { :; }
    renderConfigFile() { :; }
    initializeMySql() { :; }
    startMysql() { exit 42; }
    sleep() { exit 75; }
    for reserved in "$2" "$3"; do
      result=0; (runMain) || result=$?
      expected=75; if [[ "$reserved" == "$1" ]]; then expected=42; fi
      [[ "$result" == "$expected" ]] || { echo "Image $1, reserved source $reserved: expected $expected, got $result" >&2; exit 1; }
    done
  ' _ "$image_version" "$release" "$dev"
done
