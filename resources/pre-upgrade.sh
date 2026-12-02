#!/bin/bash
set -o errexit
set -o nounset
set -o pipefail

function run_preupgrade() (
  FROM_VERSION="${1}"
  TO_VERSION="${2}"

  if [ "${FROM_VERSION}" = "${TO_VERSION}" ]; then
    echo "FROM and TO versions are the same; Exiting..."
    exit 0
  fi

  # Older Dogu versions only mount the data volume.
  local data_volume="${MYSQL_VOLUME:-/var/lib/mysql}"
  if ! mountpoint -q "${data_volume}"; then
    echo "ERROR: MySQL data volume ${data_volume} is not mounted" >&2
    return 1
  fi
  local dump_dir="${data_volume}/.mysql-upgrade"
  # Both hooks lock the same inode even while post-upgrade removes the staging directory.
  exec 9>>"${data_volume}/.mysql-upgrade.lock"
  if ! flock -n 9; then
    echo "ERROR: Another MySQL upgrade hook is running" >&2
    return 1
  fi
  if [[ "${FROM_VERSION}" == 5.7.* ]]; then
    local options="${data_volume}/.my.cnf"
    if [[ -L "${options}" || ( -e "${options}" && ! "${options}" -ef "${dump_dir}/source-read-only.cnf" ) ]]; then
      echo "ERROR: Cannot install the upgrade write guard over ${options}" >&2
      return 1
    fi
  elif [[ "$(mysql -uroot -NBe 'SELECT @@GLOBAL.persisted_globals_load')" != 1 ]]; then
    echo 'ERROR: Cannot guarantee a read-only source after restart without persisted globals' >&2
    return 1
  fi
  if (( ${TO_VERSION%%.*} >= 9 )); then
    checkAuthenticationPlugins "${TO_VERSION}"
  fi

  local state dump_id attempt_dir read_only selection
  local versions="${FROM_VERSION} ${TO_VERSION}" source_id="${data_volume}/auto.cnf"
  local recovery="${WORKDIR:-}/var/ces/config/mysql-upgrade"
  if [[ ! -f "${source_id}" || -L "${source_id}" || -e "${recovery}" || -L "${recovery}" ]]; then
    echo 'ERROR: Missing original MySQL server identity or unfinished restore; refusing to export' >&2
    return 1
  fi
  state="$(doguctl config local_state -d empty)"
  selection="$(doguctl config upgrade_dump_id -d none)"
  if [[ "${state}" == empty && "${selection}" == exporting:* ]]; then state="${selection}"; fi
  dump_id="${selection#pending.}"
  if [[ "${state}" != empty && "${state}" != upgrading && "${state}" != "exporting:${FROM_VERSION}" ]]; then
    echo "ERROR: Unknown MySQL upgrade state ${state}" >&2
    return 1
  fi
  attempt_dir="${dump_dir}/${dump_id}"
  if [[ "${state}" == upgrading && ( ! "${selection}" =~ ^[a-zA-Z0-9]{12}$ || ! -d "${attempt_dir}" ) ]]; then
    echo 'ERROR: No selected export for cutover; refusing to change upgrade state' >&2
    return 1
  fi
  if ! verifyExportSource "${dump_dir}" "${source_id}" "${dump_id}"; then
    echo "ERROR: Cannot identify the original MySQL data directory for ${dump_dir}; refusing to change upgrade state" >&2
    return 1
  fi
  if [[ "${dump_id}" =~ ^[a-zA-Z0-9]{12}$ && -d "${attempt_dir}" ]]; then
    if [[ ( "${state}" == upgrading || -f "${attempt_dir}/prepared" ) && -f "${attempt_dir}/alldb.sql" &&
          -f "${attempt_dir}/versions" && "$(<"${attempt_dir}/versions")" == "${versions}" ]]; then
      read_only="$(mysql -uroot -NBe 'SELECT @@GLOBAL.super_read_only')"
      if [[ "${read_only}" == 1 ]]; then
        if [[ "${state}" != upgrading ]]; then publishExport "${attempt_dir}"; fi
        echo "Reusing completed MySQL export ${dump_id}"
        return 0
      fi
    fi
    # Never resume a superseded preparation, even if reservation fails and the source restarts read-only.
    if [[ -e "${attempt_dir}/prepared" ]]; then
      rm -- "${attempt_dir}/prepared"
      sync -f "${attempt_dir}"
    fi
  fi

  # Released sources clear local_state on restart. Reserve the source version before staging exists.
  # A committed cutover already has a complete dump: keep its ID until cutover has been revoked.
  if [[ "${state}" != upgrading ]]; then
    doguctl config upgrade_dump_id "exporting:${FROM_VERSION}"
  fi
  doguctl config local_state "exporting:${FROM_VERSION}"
  install -d -m 700 "${dump_dir}"
  # Keep the source identity even if the first export dies or its partial files are reclaimed.
  if [[ ! -e "${dump_dir}/source" ]]; then ln -T "${source_id}" "${dump_dir}/source"; fi
  sync -f "${dump_dir}"
  # With no other export running, reclaim files left by an interrupted attempt.
  local pending
  for pending in "${dump_dir}"/pending.*; do
    if [[ ! -L "${pending}" && -d "${pending}" && "${pending##*/}" =~ ^pending\.[a-zA-Z0-9]{12}$ ]]; then
      rm -f -- "${pending}/alldb.sql" "${pending}/versions" "${pending}/source" "${pending}/prepared" "${pending}/source-read-only.cnf"
      rmdir -- "${pending}"
    fi
  done

  attempt_dir="$(mktemp -d "${dump_dir}/pending.XXXXXXXXXXXX")"
  trap 'rm -rf -- "${attempt_dir}"' EXIT
  dump_id="${attempt_dir##*.}"
  if [[ -e "${dump_dir}/${dump_id}" || -L "${dump_dir}/${dump_id}" ]]; then
    echo "ERROR: MySQL export ID ${dump_id} already exists" >&2
    return 1
  fi
  doguctl config upgrade_dump_id "pending.${dump_id}"
  install -m 600 /dev/null "${attempt_dir}/alldb.sql"
  fenceSourceWrites "${FROM_VERSION}" "${data_volume}" "${attempt_dir}"
  # Users may have changed since the preflight; verify the frozen source before exporting.
  checkAuthenticationPlugins "${TO_VERSION}"
  dumpData "${FROM_VERSION}" "${attempt_dir}/alldb.sql"
  ln -T "${source_id}" "${attempt_dir}/source"
  touch "${attempt_dir}/prepared"
  printf '%s\n' "${versions}" > "${attempt_dir}/versions"
  sync -d "${attempt_dir}/alldb.sql" "${attempt_dir}/versions"
  mv -T -- "${attempt_dir}" "${dump_dir}/${dump_id}"
  trap - EXIT

  publishExport "${dump_dir}/${dump_id}"
  echo "Mysql pre-upgrade done"
)

verifyExportSource() {
  local staging="$1" source_id="$2" dump_id="$3" entry
  [[ ! -L "${staging}" && ! -L "${staging}/source" ]] || return 1
  if [[ ! -e "${staging}/source" ]]; then
    # Only a fresh export can lack a source link: no attempt ID or artifacts may predate it.
    [[ ! "${dump_id}" =~ ^[a-zA-Z0-9]{12}$ ]] || return 1
    [[ ! -e "${staging}" ]] && return 0
    entry=$(find "${staging}" -mindepth 1 -maxdepth 1 -print -quit) || return 1
    [[ -d "${staging}" && -z "${entry}" ]]
    return
  fi
  [[ "${staging}/source" -ef "${source_id}" ]] || return 1
  for entry in "${staging}"/*; do
    [[ "${entry##*/}" =~ ^[a-zA-Z0-9]{12}$ ]] || continue
    [[ ! -L "${entry}" && ! -L "${entry}/source" && "${entry}/source" -ef "${source_id}" ]] || return 1
  done
  return 0
}

publishExport() {
  local dir="$1"
  sync -f "${dir}"
  doguctl config upgrade_dump_id "${dir##*/}"
  doguctl config local_state upgrading
  # Cutover is already committed. Marker cleanup must not turn success into a failed pre-hook.
  if ! rm -f -- "${dir}/prepared" || ! sync -f "${dir}"; then
    echo "WARNING: Cutover committed; retain ${dir} and continue with post-upgrade" >&2
  fi
}

fenceSourceWrites() {
  local source_version="$1" data_volume="$2" attempt_dir="$3"
  echo 'Making the source MySQL server read-only until cutover...'
  if [[ "${source_version}" == 5.7.* ]]; then
    # 5.7 has no SET PERSIST. Its Dogu runs mysqld as mysql with the data volume as its home.
    local guard="${data_volume}/.mysql-upgrade/source-read-only.cnf" options="${data_volume}/.my.cnf"
    if [[ -L "${guard}" ]]; then
      return 1
    fi
    if [[ ! -e "${guard}" ]]; then
      local pending_guard="${attempt_dir}/source-read-only.cnf"
      printf '[mysqld]\nsuper_read_only=ON\n' > "${pending_guard}"
      chmod 644 "${pending_guard}"
      sync -d "${pending_guard}"
      mv -T -- "${pending_guard}" "${guard}"
    elif [[ ! -f "${guard}" ]] || ! cmp -s "${guard}" <(printf '[mysqld]\nsuper_read_only=ON\n'); then
      echo "ERROR: Invalid MySQL upgrade write guard at ${guard}" >&2
      return 1
    fi
    if [[ ! "${guard}" -ef "${options}" ]]; then
      # Do not replace an operator's option file. The hard link also survives container replacement.
      ln -T "${guard}" "${options}"
    fi
    sync -f "${data_volume}"
    mysql -uroot -e 'SET GLOBAL super_read_only = ON'
  else
    mysql -uroot -e 'SET PERSIST super_read_only = ON'
  fi
}

checkAuthenticationPlugins() {
  local major minor count
  IFS=. read -r major minor _ <<< "$1"
  if (( major < 8 || (major == 8 && minor < 4) )); then
    return 0
  fi
  count=$(mysql -uroot -NBe "SELECT COUNT(*) FROM mysql.user WHERE plugin = 'mysql_native_password'")
  if (( count > 0 )); then
    if (( major >= 9 )); then
      echo 'ERROR: mysql_native_password accounts cannot be imported into MySQL 9 or later' >&2
      return 1
    fi
    echo 'WARNING: mysql_native_password accounts should be migrated' >&2
  fi
}

function dumpData(){
    local FROM_VERSION="${1}" dump_file="${2}"

    TABLES="$(mysql -e "SELECT group_concat(schema_name) FROM information_schema.schemata WHERE schema_name NOT IN ('mysql', 'information_schema','performance_schema', 'sys');" | tail -n +2 | sed 's/,/ /g')"
    if [[ "${TABLES}" == "NULL" ]]; then
      echo "TABLES are NULL. No available Data to DUMP."
    else
      # shellcheck disable=SC2086 # Word splitting is intentional here
      mysqldump -u root --flush-privileges --opt --databases ${TABLES} > "${dump_file}"
      if [[ ! -s "${dump_file}" ]]; then
        echo "ERROR: MySQL returned an empty dump for existing schemas" >&2
        return 1
      fi

      local USERS
      USERS="$(mysql -uroot mysql -e "select GROUP_CONCAT(User) FROM user WHERE NOT User LIKE '%mysql.%' AND NOT User='root';" | tail -n +2 | sed 's/,/ /g')"

      # as users may exists within the dump but need to be recreated with all privileges the user must be dropped first
      # otherwise the creation would result in an ERROR 1396 (HY000) - see https://stackoverflow.com/a/6332971
      if [[ "${USERS}" != "NULL" ]]; then
        local user
        for user in ${USERS}
        do
            echo "DROP user IF EXISTS '${user}';" >> "${dump_file}"
        done

        # flush privileges just once instead of once per user
        echo "flush privileges;" >> "${dump_file}"

        FROM_MAJOR_VERSION=$(echo "${FROM_VERSION}" | cut -d '.' -f1)

        # recreate users
        for user in ${USERS}
        do
            local CREATE
            local PRINT_HEX
            PRINT_HEX=""
            if [[ ${FROM_MAJOR_VERSION} -ge 8 ]]; then
              PRINT_HEX="SET @@SESSION.print_identified_with_as_hex = 1; "
            fi
            CREATE="$(mysql --skip-column-names -A mysql -e "${PRINT_HEX}SHOW CREATE USER '${user}'")"
            echo "${CREATE};" >> "${dump_file}"
        done

        echo "flush privileges;" >> "${dump_file}"

        local GRANT
        GRANT="$(mysql --skip-column-names -A -e"SELECT CONCAT('SHOW GRANTS FOR ''',user,'''@''',host,''';') FROM mysql.user WHERE user<>''" | mysql --skip-column-names -A | sed 's/$/;/g')"

        # this is needed for any version from 8.4 and up
        # SET_USER_ID Privilege was removed as deprecated
        # https://dev.mysql.com/doc/refman/8.4/en/mysql-nutshell.html
        GRANT=$(echo "${GRANT}" |  sed 's/SET_USER_ID,/SET_ANY_DEFINER,ALLOW_NONEXISTENT_DEFINER,/g')

        echo "${GRANT};" >> "${dump_file}"
      fi
    fi
}

# versionXLessOrEqualThanY returns true if X is less than or equal to Y; otherwise false
function versionXLessOrEqualThanY() {
  local sourceVersion="${1}"
  local targetVersion="${2}"

  if [[ "${sourceVersion}" == "${targetVersion}" ]]; then
    return 0
  fi

  declare -r semVerRegex='([0-9]+)\.([0-9]+)\.([0-9]+)-([0-9]+)'

   sourceMajor=0
   sourceMinor=0
   sourceBugfix=0
   sourceDogu=0
   targetMajor=0
   targetMinor=0
   targetBugfix=0
   targetDogu=0

  if [[ ${sourceVersion} =~ ${semVerRegex} ]]; then
    sourceMajor=${BASH_REMATCH[1]}
    sourceMinor="${BASH_REMATCH[2]}"
    sourceBugfix="${BASH_REMATCH[3]}"
    sourceDogu="${BASH_REMATCH[4]}"
  else
    echo "ERROR: source dogu version ${sourceVersion} does not seem to be a semantic version"
    exit 1
  fi

  if [[ ${targetVersion} =~ ${semVerRegex} ]]; then
    targetMajor=${BASH_REMATCH[1]}
    targetMinor="${BASH_REMATCH[2]}"
    targetBugfix="${BASH_REMATCH[3]}"
    targetDogu="${BASH_REMATCH[4]}"
  else
    echo "ERROR: target dogu version ${targetVersion} does not seem to be a semantic version"
    exit 1
  fi

  if [[ $((sourceMajor)) -lt $((targetMajor)) ]] ; then
    return 0;
  fi
  if [[ $((sourceMajor)) -le $((targetMajor)) && $((sourceMinor)) -lt $((targetMinor)) ]] ; then
    return 0;
  fi
  if [[ $((sourceMajor)) -le $((targetMajor)) && $((sourceMinor)) -le $((targetMinor)) && $((sourceBugfix)) -lt $((targetBugfix)) ]] ; then
    return 0;
  fi
  if [[ $((sourceMajor)) -le $((targetMajor)) && $((sourceMinor)) -le $((targetMinor)) && $((sourceBugfix)) -le $((targetBugfix)) && $((sourceDogu)) -lt $((targetDogu)) ]] ; then
    return 0;
  fi

  return 1
}

# versionXLessThanY returns true if X is less than Y; otherwise false
function versionXLessThanY() {
  if [[ "${1}" == "${2}" ]]; then
    return 1
  fi

  versionXLessOrEqualThanY "${1}" "${2}"
}

# make the script only run when executed, not when sourced from bats tests
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  run_preupgrade "$@"
fi
