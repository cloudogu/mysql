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
    elif [[ -d "${staging}" ]] && ! pending=$(find "${staging}" ! -type d ! -path "${staging}/export.lock" -print -quit); then
      echo "Waiting: cannot inspect ${staging}"
    elif [[ -n "${pending}" ]]; then
      echo "Waiting: pending upgrade file ${pending}"
    elif [[ -d "${recovery}" ]]; then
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
