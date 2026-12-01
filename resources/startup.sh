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
  if [[ -L "${staging}" || ( -e "${staging}" && ! -d "${staging}" ) ]]; then
    printf '%s\n' "${staging}"
    return
  fi
  [[ -d "${staging}" ]] || return 0

  if [[ -e "${guard}" || -L "${guard}" ]]; then
    if [[ -L "${guard}" || ! -f "${guard}" || -L "${options}" || ( -e "${options}" && ! "${options}" -ef "${guard}" ) ]] ||
      ! cmp -s "${guard}" <(printf '[mysqld]\nsuper_read_only=ON\n'); then
      printf '%s\n' "${guard}"
      return
    fi
  fi

  # Only the hook's uncommitted work may remain while the source starts.
  printf -v id_pattern '[a-zA-Z0-9]%.0s' {1..12}
  local work_pattern="${staging}/pending.${id_pattern}"
  LC_ALL=C find "${staging}" -mindepth 1 ! \( \
    \( -type d -path "${work_pattern}" \) -o \
    \( -type f \( -path "${guard}" -o -path "${work_pattern}/alldb.sql" -o \
    -path "${work_pattern}/versions" -o -path "${work_pattern}/source-read-only.cnf" \) \) \) -print -quit
}

function runMain() {
  removeSocketIfExists
  renderConfigFile

  local state pending staging="${MYSQL_VOLUME}/.mysql-upgrade" recovery="${WORKDIR:-}/var/ces/config/mysql-upgrade"
  while true; do
    pending=''
    if ! state=$(doguctl config local_state -d empty); then
      echo 'Waiting: cannot read local_state'
    elif [[ "${state}" != empty ]]; then
      echo "Waiting: local_state=${state}"
    elif ! pending=$(pendingUpgradeFile "${staging}"); then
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
