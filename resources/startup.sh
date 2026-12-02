#!/bin/bash
set -o errexit
set -o nounset
set -o pipefail

echo "                                     ./////,                    "
echo "                                 ./////==//////*                "
echo "                                ////.  ___   ////.              "
echo "                         ,**,. ////  ,////A,  */// ,**,.        "
echo "                    ,/////////////*  */////*  *////////////A    "
echo "                   ////'        \VA.   '|'   .///'       '///*  "
echo "                  *///  .*///*,         |         .*//*,   ///* "
echo "                  (///  (//////)**--_./////_----*//////)   ///) "
echo "                   V///   '°°°°      (/////)      °°°°'   ////  "
echo "                    V/////(////////\. '°°°' ./////////(///(/'   "
echo "                       'V/(/////////////////////////////V'      "

# shellcheck disable=SC1091
source "${STARTUP_DIR}/util.sh"

pendingUpgradeFile() {
  local staging="$1" id_pattern guard="${1}/source-read-only.cnf" options="${MYSQL_VOLUME}/.my.cnf"
  [[ -e "${staging}" || -L "${staging}" ]] || return 0
  if [[ "$2" == empty || -L "${staging}" || ! -d "${staging}" ]]; then
    printf '%s\n' "${staging}"
    return
  fi
  # A matching source version may encounter an empty directory before its identity link is installed.
  # Without that link no staged file, including a partial dump, is safe to ignore.
  if [[ -L "${staging}/source" || ! "${staging}/source" -ef "${MYSQL_VOLUME}/auto.cnf" ]]; then
    find "${staging}" -mindepth 1 -print -quit
    return
  fi

  if [[ -e "${guard}" || -L "${guard}" ]]; then
    if [[ -L "${guard}" || ! -f "${guard}" || -L "${options}" || ( -e "${options}" && ! "${options}" -ef "${guard}" ) ]] ||
      ! cmp -s "${guard}" <(printf '[mysqld]\nsuper_read_only=ON\n'); then
      printf '%s\n' "${guard}"
      return
    fi
  fi

  # A replacement may leave earlier dumps on disk. Only recognize them on their original server.
  local -a exports=()
  local dir
  for dir in "${staging}"/*; do
    if [[ "${dir##*/}" =~ ^[a-zA-Z0-9]{12}$ && ! -L "${dir}" && ! -L "${dir}/source" && "${dir}/source" -ef "${MYSQL_VOLUME}/auto.cnf" ]]; then
      exports+=(-o \( -type d -path "${dir}" \) -o \( -type f \(
        -path "${dir}/source" -o -path "${dir}/alldb.sql" -o -path "${dir}/versions" -o -path "${dir}/prepared" \) \))
    fi
  done
  printf -v id_pattern '[a-zA-Z0-9]%.0s' {1..12}
  local work_pattern="${staging}/pending.${id_pattern}"
  LC_ALL=C find "${staging}" -mindepth 1 ! \( \
    \( -type d -path "${work_pattern}" \) -o \
    \( -type f \( -path "${staging}/source" -o -path "${guard}" -o -path "${work_pattern}/alldb.sql" -o \
    -path "${work_pattern}/versions" -o -path "${work_pattern}/source" -o -path "${work_pattern}/prepared" -o \
    -path "${work_pattern}/source-read-only.cnf" \) \) "${exports[@]}" \) -print -quit
}

sourceExportState() {
  local version
  [[ "$1" == exporting:* && -f "${MYSQL_VOLUME}/auto.cnf" && ! -L "${MYSQL_VOLUME}/auto.cnf" ]] || return 1
  version=$(jq -er .Version "${STARTUP_DIR}/mysql-dogu.json") || return 1
  [[ "$1" == "exporting:${version}" ]]
}

startupState() {
  local state selection
  state=$(doguctl config local_state -d empty) || { echo 'cannot read local_state'; return 1; }
  if [[ "${state}" == empty ]]; then
    selection=$(doguctl config upgrade_dump_id -d none) || { echo 'cannot read upgrade_dump_id'; return 1; }
    case "${selection}" in
      exporting:*) state="${selection}" ;;
      pending.*) echo "export ${selection} is reserved but the source version is unknown"; return 1 ;;
    esac
  fi
  printf '%s\n' "${state}"
}

function runMain() {
  removeSocketIfExists
  renderConfigFile

  local state pending staging="${MYSQL_VOLUME}/.mysql-upgrade" recovery="${WORKDIR:-}/var/ces/config/mysql-upgrade"
  while true; do
    pending=''
    if ! state=$(startupState); then
      echo "Waiting: ${state}"
    elif [[ "${state}" != empty ]] && ! sourceExportState "${state}"; then
      echo "Waiting: upgrade state=${state}"
    elif ! pending=$(pendingUpgradeFile "${staging}" "${state}"); then
      echo "Waiting: cannot inspect ${staging}"
    elif [[ -n "${pending}" ]]; then
      echo "Waiting: pending upgrade file ${pending}"
    elif [[ -e "${recovery}" || -L "${recovery}" ]]; then
      echo "Waiting: unfinished restore in ${recovery}"
    else
      break
    fi
    sleep 3
  done

  initializeMySql
  startMysql
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  runMain
fi
