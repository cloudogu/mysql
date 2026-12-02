#! /bin/bash
export BATS_TEST_START_TIME="0"
export BATSLIB_FILE_PATH_REM=""
export BATSLIB_FILE_PATH_ADD=""

load '/workspace/target/bats_libs/bats-support/load.bash'
load '/workspace/target/bats_libs/bats-assert/load.bash'
load '/workspace/target/bats_libs/bats-file/load.bash'

setup() {
  export STARTUP_DIR=/workspace/resources
  WORKDIR="$(mktemp -d "${BATS_TMPDIR}/mysql-restore.XXXXXXXX")"
  export WORKDIR
  export MYSQL_VOLUME="${WORKDIR}/data"
  export DATABASE_CONFIG_DIR="${WORKDIR}/mysql-config"
  mkdir -p "${MYSQL_VOLUME}" "${WORKDIR}/var/ces/config" "${DATABASE_CONFIG_DIR}"
  touch "${DATABASE_CONFIG_DIR}/default-config.cnf" "${MYSQL_VOLUME}/original-data" "${MYSQL_VOLUME}/auto.cnf"
  echo empty > "${WORKDIR}/state"

  mountpoint() { [[ -d "${2}" ]]; }
  doguctl() {
    case "$*" in
      'config local_state -d empty')
        [[ ! -f "${WORKDIR}/read-error" ]] || return 1
        echo "${PROBE_STATE:-$(cat "${WORKDIR}/state")}" ;;
      'config local_state upgrading')
        [[ ! -f "${WORKDIR}/fail-cutover" ]] || return 41
        echo upgrading > "${WORKDIR}/state" ;;
      'config local_state exporting:'*) echo "$3" > "${WORKDIR}/state" ;;
      'config upgrade_dump_id -d none')
        [[ ! -f "${WORKDIR}/selection-read-error" ]] || return 1
        cat "${WORKDIR}/dump-id" 2>/dev/null || echo none ;;
      'config upgrade_dump_id '*)
        if [[ "$3" =~ ^[a-zA-Z0-9]{12}$ && -f "${WORKDIR}/fail-selection" ]]; then return 42; fi
        echo "$3" > "${WORKDIR}/dump-id" ;;
      'config --rm upgrade_dump_id') rm -f "${WORKDIR}/dump-id" ;;
      'config --rm first_start_done') ;;
      'state upgrade done') [[ ! -f "${WORKDIR}/fail-status" ]] && touch "${WORKDIR}/done" ;;
      'config --rm local_state') printf 'empty\n' > "${WORKDIR}/state" ;;
      *) return 1 ;;
    esac || return $?
    if [[ "${KILL_AFTER_FIRST_WRITE:-}" == yes && "$1" == config && "$3" != -d ]]; then kill -KILL "${BASHPID}"; fi
  }
  initializeMySql() {
    # mysqld --initialize ignores dot-prefixed entries in the data directory.
    [[ -z "$(find "${MYSQL_VOLUME}" -mindepth 1 -maxdepth 1 ! -name '.*' -print -quit)" ]] || return 94
    touch "${MYSQL_VOLUME}/initialized"
  }
  startMysqlInBackground() { true & }
  mysql() {
    cat > "${MYSQL_VOLUME}/imported"
    [[ ! -e "${WORKDIR}/fail-import" ]]
  }
  mysqladmin() { true; }
  export -f mountpoint doguctl initializeMySql startMysqlInBackground mysql mysqladmin
  stage_dump 'CREATE TABLE test (id INT);'
}

teardown() {
  rm -rf -- "${WORKDIR:?}"
}

stage_dump() {
  DUMP_SQL="$1" bash -c '
    source "$STARTUP_DIR/pre-upgrade.sh"
    mysql() {
      case "$*" in
        *persisted_globals_load*) echo 1 ;;
        *super_read_only*) echo "${SOURCE_READ_ONLY:-1}" ;;
        *mysql_native_password*) echo 0 ;;
        *) return 1 ;;
      esac
    }
    fenceSourceWrites() { :; }
    dumpData() {
      if [[ -e "$WORKDIR/kill-dump" ]]; then kill -KILL "$BASHPID"; fi
      [[ ! -e "$WORKDIR/no-space-for-another-dump" ]] || return 28
      printf "%s" "$DUMP_SQL" > "$2"
    }
    run_preupgrade "${2}" "$1"
  ' _ "${2:-8.4.13-1}" "${3:-8.4.11-2}" || return $?
  local id
  id="$(cat "${WORKDIR}/dump-id")"
  staged="${MYSQL_VOLUME}/.mysql-upgrade/${id}/alldb.sql"
  status_dir="${WORKDIR}/var/ces/config/mysql-upgrade/${id}"
}

post_upgrade() {
  bash -c 'source "$STARTUP_DIR/post-upgrade.sh"; run_postupgrade "$@"' _ "$@"
}

@test "identical versions leave the data untouched" {
  run post_upgrade 1.2.3-1 1.2.3-1
  assert_success
  assert_file_exist "${MYSQL_VOLUME}/original-data"
  assert_file_not_exist "${WORKDIR}/done"
}

@test "failed import retains the dump, retry starts clean, and successful replay does not wipe data" {
  touch "${WORKDIR}/fail-import"
  # The same contents as the upgrade's option file do not make this operator file ours.
  printf '[mysqld]\nsuper_read_only=ON\n' > "${MYSQL_VOLUME}/.mysql-upgrade/source-read-only.cnf"
  cp "${MYSQL_VOLUME}/.mysql-upgrade/source-read-only.cnf" "${MYSQL_VOLUME}/.my.cnf"
  mkdir "${MYSQL_VOLUME}/.operator"
  echo keep > "${MYSQL_VOLUME}/.operator/note"

  run post_upgrade 8.4.11-2 8.4.13-1
  assert_failure
  assert_equal "$(cat "${staged}")" 'CREATE TABLE test (id INT);'
  assert_equal "$(find "${status_dir}" -name '*.sql')" ''
  assert_equal "$(cat "${WORKDIR}/state")" 'upgrading'
  assert_file_not_exist "${WORKDIR}/done"
  assert_file_exist "${MYSQL_VOLUME}/.my.cnf"

  rm "${WORKDIR}/fail-import"
  # A failed sync before a retry must keep the only dump.
  sync() { return 74; }
  export -f sync
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_failure
  assert_equal "$(cat "${staged}")" 'CREATE TABLE test (id INT);'
  unset -f sync

  run post_upgrade 8.4.11-2 8.4.13-1
  assert_success
  assert_equal "$(cat "${MYSQL_VOLUME}/imported")" 'CREATE TABLE test (id INT);'
  assert_file_exist "${MYSQL_VOLUME}/.my.cnf"
  assert_equal "$(cat "${MYSQL_VOLUME}/.operator/note")" keep
  assert_file_not_exist "${staged}"
  assert_file_exist "${WORKDIR}/done"

  touch "${MYSQL_VOLUME}/new-data"
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_success
  assert_file_exist "${MYSQL_VOLUME}/new-data"
}

@test "retrying the active fenced export needs no space for a second dump" {
  touch "${WORKDIR}/no-space-for-another-dump"
  run stage_dump 'unused'
  assert_success
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_success
  assert_equal "$(cat "${MYSQL_VOLUME}/imported")" 'CREATE TABLE test (id INT);'
}

@test "interruption before the first dump ID keeps the target off the source data" {
  local staging="${MYSQL_VOLUME}/.mysql-upgrade" boundary
  for boundary in first-write after-allocation; do
    rm -rf -- "${staging}"
    rm -f "${WORKDIR}/dump-id" "${WORKDIR}/started" "${WORKDIR}/startup-initialized"
    echo empty > "${WORKDIR}/state"
    touch "${MYSQL_VOLUME}/original-data" "${MYSQL_VOLUME}/auto.cnf"

    if [[ "${boundary}" == first-write ]]; then
      KILL_AFTER_FIRST_WRITE=yes run stage_dump 'interrupted'
      assert_dir_not_exist "${staging}"
    else
      mktemp() { command mktemp "$@" && kill -KILL "${BASHPID}"; }
      export -f mktemp
      run stage_dump 'interrupted'
      unset -f mktemp
      assert_dir_exist "$(find "${staging}" -maxdepth 1 -type d -name 'pending.*')"
    fi
    assert_equal "${status}" 137

    # Released 8.4.11-2 clears local_state when the source restarts.
    echo empty > "${WORKDIR}/state"
    IMAGE_VERSION=8.4.13-1 run probe_startup
    assert_equal "${status}" 75
    assert_file_not_exist "${WORKDIR}/startup-initialized"
    run post_upgrade 8.4.11-2 8.4.13-1
    assert_failure
    assert_file_exist "${MYSQL_VOLUME}/original-data"

    run probe_startup
    assert_success
    stage_dump 'rows after source restart'
    run post_upgrade 8.4.11-2 8.4.13-1
    assert_success
    assert_equal "$(cat "${MYSQL_VOLUME}/imported")" 'rows after source restart'
  done
}

@test "another target, a writable source, or an abandoned upgrade requires a fresh export" {
  stage_dump 'different target' 8.4.13-2
  assert_equal "$(cat "${staged}")" 'different target'
  SOURCE_READ_ONLY=0 stage_dump 'writes resumed' 8.4.13-2
  assert_equal "$(cat "${staged}")" 'writes resumed'
  echo empty > "${WORKDIR}/state"
  stage_dump 'new upgrade' 8.4.13-2
  assert_equal "$(cat "${staged}")" 'new upgrade'
}

@test "source can restart if allocating a replacement export fails" {
  mktemp() { return 28; }
  export -f mktemp
  run stage_dump 'replacement' 8.4.13-2
  unset -f mktemp
  assert_equal "${status}" 28

  run probe_startup
  assert_success
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_failure
  assert_file_exist "${MYSQL_VOLUME}/original-data"

  stage_dump 'replacement' 8.4.13-2
  run post_upgrade 8.4.11-2 8.4.13-2
  assert_success
  assert_equal "$(cat "${MYSQL_VOLUME}/imported")" 'replacement'
}

@test "a failed replacement cannot restore or reselect the dump taken before writes resumed" {
  local previous="${staged}"
  touch "${WORKDIR}/kill-dump"
  SOURCE_READ_ONLY=0 run stage_dump 'rows 17,93'
  assert_equal "${status}" 137
  assert_file_exist "${previous}"

  run post_upgrade 8.4.11-2 8.4.13-1
  assert_failure
  assert_file_exist "${MYSQL_VOLUME}/original-data"

  # The replacement fenced the source before its dump failed. Read-only is not proof that the old dump is current.
  run probe_startup
  assert_success
  assert_file_exist "${WORKDIR}/started"
  rm "${WORKDIR}/kill-dump"

  # The released source cleared local_state. The pending reservation no longer selects the old dump.
  echo empty > "${WORKDIR}/state"
  mv "${MYSQL_VOLUME}/auto.cnf" "${WORKDIR}/original-identity"
  cp "${WORKDIR}/original-identity" "${MYSQL_VOLUME}/auto.cnf"
  run stage_dump 'wrong database'
  assert_failure
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_failure
  assert_file_exist "${previous}"
  assert_file_exist "${MYSQL_VOLUME}/original-data"

  mv -f "${WORKDIR}/original-identity" "${MYSQL_VOLUME}/auto.cnf"
  stage_dump 'rows 17,93'
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_success
  assert_equal "$(cat "${MYSQL_VOLUME}/imported")" 'rows 17,93'
}

@test "retry finishes publishing the exact fenced export after a registry error without another dump" {
  local failure
  for failure in fail-cutover fail-selection; do
    # Abandon the previous selection, retaining another completed export for the same versions.
    echo empty > "${WORKDIR}/state"
    touch "${WORKDIR}/${failure}"
    run stage_dump "new rows for ${failure}"
    assert_failure
    run post_upgrade 8.4.11-2 8.4.13-1
    assert_failure
    assert_file_exist "${MYSQL_VOLUME}/original-data"

    run probe_startup
    assert_success
    assert_file_exist "${WORKDIR}/started"
    rm "${WORKDIR}/started"
    # The released 8.4.11-2 startMysql clears local_state before starting the server.
    echo empty > "${WORKDIR}/state"
    rm "${WORKDIR}/${failure}"
    touch "${WORKDIR}/no-space-for-another-dump"
    stage_dump 'must not be exported'
    assert_equal "$(cat "${staged}")" "new rows for ${failure}"
    assert_equal "$(cat "${WORKDIR}/state")" upgrading
    rm "${WORKDIR}/no-space-for-another-dump"
  done

  run post_upgrade 8.4.11-2 8.4.13-1
  assert_success
  assert_equal "$(cat "${MYSQL_VOLUME}/imported")" 'new rows for fail-selection'
}

@test "restore removes the 5.7 upgrade-owned option link" {
  stage_dump 'from 5.7' 8.4.13-1 5.7.37-4
  local guard="${MYSQL_VOLUME}/.mysql-upgrade/source-read-only.cnf"
  printf '[mysqld]\nsuper_read_only=ON\n' > "${guard}"
  ln "${guard}" "${MYSQL_VOLUME}/.my.cnf"
  run post_upgrade 5.7.37-4 8.4.13-1
  assert_success
  assert_file_not_exist "${MYSQL_VOLUME}/.my.cnf"
  assert_dir_not_exist "${MYSQL_VOLUME}/.mysql-upgrade"
}

@test "failed cleanup sync leaves the restore identifiable after a crash" {
  sync() {
    local config_volume="${WORKDIR}/var/ces/config"
    if [[ "$*" == "-f ${config_volume}" && ! -d "${config_volume}/mysql-upgrade" ]]; then
      return 74
    fi
    command sync "$@"
  }
  export -f sync
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_equal "${status}" 74
  assert_file_exist "${WORKDIR}/dump-id"
  unset -f sync

  # Model the last synced directory entries reappearing on the config volume.
  mkdir -p "${status_dir}/restoring"
  touch "${status_dir}/imported" "${MYSQL_VOLUME}/new-data"
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_success
  assert_file_exist "${MYSQL_VOLUME}/new-data"
  assert_file_not_exist "${WORKDIR}/dump-id"
  assert_dir_not_exist "${WORKDIR}/var/ces/config/mysql-upgrade"
}

@test "a dump for a different version pair cannot replace the original data" {
  run post_upgrade 8.4.11-2 8.4.13-2
  assert_failure
  assert_file_exist "${MYSQL_VOLUME}/original-data"
  assert_file_exist "${staged}"
  assert_file_not_exist "${WORKDIR}/done"

  run post_upgrade 8.4.11-2 8.4.13-1
  assert_success
  assert_equal "$(cat "${MYSQL_VOLUME}/imported")" 'CREATE TABLE test (id INT);'
}

@test "an unsaved restore marker leaves the original database and dump intact for retry" {
  sync() { return 74; }
  export -f sync
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_failure
  assert_equal "$(cat "${staged}")" 'CREATE TABLE test (id INT);'
  assert_file_exist "${MYSQL_VOLUME}/original-data"
  assert_dir_not_exist "${status_dir}/restoring"

  unset -f sync
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_success
  assert_equal "$(cat "${MYSQL_VOLUME}/imported")" 'CREATE TABLE test (id INT);'
}

# Probe one startup iteration without a wall-clock timeout. A waiting startup exits at sleep.
probe_startup() {
  bash -c '
    source "$STARTUP_DIR/startup.sh"
    removeSocketIfExists() { :; }
    renderConfigFile() { :; }
    jq() { printf "%s\n" "${IMAGE_VERSION:-8.4.11-2}"; }
    initializeMySql() { touch "$WORKDIR/startup-initialized"; }
    startMysql() { touch "$WORKDIR/started"; }
    sleep() { exit 75; }
    runMain
  '
}

@test "normal startup explains pending exports, unfinished restores and unreadable state" {
  # Startup sees an empty registry state even though the export is pending.
  PROBE_STATE=empty run probe_startup
  assert_equal "${status}" 75
  assert_output --partial 'pending upgrade file'
  assert_file_not_exist "${WORKDIR}/startup-initialized"

  # Run startup again while post-upgrade is importing.
  export -f probe_startup
  mysql() {
    local status=0
    probe_startup >&2 || status=$?
    [[ "${status}" == 75 ]] || return 1
    cat > "${MYSQL_VOLUME}/imported"
  }
  export -f mysql
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_success
  assert_file_not_exist "${WORKDIR}/startup-initialized"
  assert_file_not_exist "${WORKDIR}/started"

  touch "${WORKDIR}/read-error"
  run probe_startup
  assert_equal "${status}" 75
  assert_output --partial 'cannot read local_state'
  assert_file_not_exist "${WORKDIR}/startup-initialized"
  rm "${WORKDIR}/read-error"
  mkdir -p "${status_dir}/restoring"
  run probe_startup
  assert_equal "${status}" 75
  assert_output --partial 'unfinished restore'
  rmdir "${status_dir}/restoring" "${status_dir}" "${status_dir%/*}"

  PROBE_STATE=upgrading run probe_startup
  assert_equal "${status}" 75
  assert_output --partial 'upgrade state=upgrading'
}

@test "only the identified source may start with unfinished export artifacts" {
  echo empty > "${WORKDIR}/state"
  rm "${WORKDIR}/dump-id"
  local staging="${MYSQL_VOLUME}/.mysql-upgrade"
  local pending="${staging}/pending.abc123DEF456"
  mv "${staged%/*}" "${pending}"
  rm "${pending}/versions" "${pending}/source"
  printf 'partial SQL' > "${pending}/alldb.sql"
  touch "${MYSQL_VOLUME}/.mysql-upgrade.lock"
  printf '[mysqld]\nsuper_read_only=ON\n' > "${staging}/source-read-only.cnf"
  ln "${staging}/source-read-only.cnf" "${MYSQL_VOLUME}/.my.cnf"

  run post_upgrade 8.4.11-2 8.4.13-1
  assert_failure
  assert_file_exist "${MYSQL_VOLUME}/original-data"

  ln -s "${pending}/alldb.sql" "${pending}/source-read-only.cnf"
  PROBE_STATE=exporting:8.4.11-2 run probe_startup
  assert_equal "${status}" 75
  assert_output --partial 'pending upgrade file'
  assert_file_not_exist "${WORKDIR}/startup-initialized"
  rm "${pending}/source-read-only.cnf"

  # Released 8.4.11-2 clears local_state on restart but leaves the pending reservation on disk.
  echo "${pending##*/}" > "${WORKDIR}/dump-id"
  IMAGE_VERSION=8.4.13-1 run probe_startup
  assert_equal "${status}" 75
  assert_file_not_exist "${WORKDIR}/startup-initialized"

  touch "${WORKDIR}/selection-read-error"
  run probe_startup
  assert_equal "${status}" 75
  assert_file_not_exist "${WORKDIR}/startup-initialized"
  rm "${WORKDIR}/selection-read-error" "${WORKDIR}/dump-id"

  # Config was rolled back, but the partial export is still on the data volume.
  IMAGE_VERSION=8.4.13-1 run probe_startup
  assert_equal "${status}" 75
  assert_file_not_exist "${WORKDIR}/startup-initialized"

  mv "${staging}/source" "${WORKDIR}/saved-link"
  PROBE_STATE=exporting:8.4.11-2 run probe_startup
  assert_equal "${status}" 75
  assert_file_not_exist "${WORKDIR}/started"
  mv "${WORKDIR}/saved-link" "${staging}/source"

  PROBE_STATE=exporting:8.4.11-2 run probe_startup
  assert_success
  assert_file_exist "${WORKDIR}/started"
}

@test "an export is not eligible for restore before publication is synced" {
  echo empty > "${WORKDIR}/state"
  rm "${WORKDIR}/dump-id"
  local id="${staged%/*}"
  rm -- "${staged}" "${id}/versions" "${id}/source"
  rmdir -- "${id}"
  sync() {
    # Fail dump or publication sync, not the earlier sync of the source identity.
    if [[ "$1" == "${FAIL_SYNC_MODE}" && "$2" != "${MYSQL_VOLUME}/.mysql-upgrade" ]]; then return 74; fi
    command sync "$@"
  }
  export -f sync
  export FAIL_SYNC_MODE

  for FAIL_SYNC_MODE in -d -f; do
    run stage_dump 'new export'
    assert_equal "${status}" 74
    run post_upgrade 8.4.11-2 8.4.13-1
    assert_failure
    assert_file_exist "${MYSQL_VOLUME}/original-data"
    run probe_startup
    assert_success
  done

  IMAGE_VERSION=8.4.13-1 run probe_startup
  assert_equal "${status}" 75
}

@test "missing dump blocks upgrade but an intentional empty dump does not" {
  rm "${staged}"
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_failure
  assert_file_exist "${MYSQL_VOLUME}/original-data"
  assert_file_not_exist "${WORKDIR}/done"

  stage_dump ''
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_success
  assert_file_exist "${WORKDIR}/done"
  assert_file_not_exist "${MYSQL_VOLUME}/imported"
}

@test "interrupted restore retains the dump and does not wipe the data again" {
  mkdir -p "${status_dir}/restoring"

  SOURCE_READ_ONLY=0 run stage_dump 'replacement'
  assert_failure
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_failure
  assert_file_exist "${staged}"
  assert_file_exist "${MYSQL_VOLUME}/original-data"
  assert_equal "$(cat "${WORKDIR}/state")" 'upgrading'
  assert_file_not_exist "${WORKDIR}/done"
}

@test "an export cannot reopen cutover on a reinitialized or unidentified data directory" {
  mv "${MYSQL_VOLUME}/auto.cnf" "${WORKDIR}/original-identity"
  cp "${WORKDIR}/original-identity" "${MYSQL_VOLUME}/auto.cnf"
  SOURCE_READ_ONLY=0 run stage_dump 'replacement'
  assert_failure
  assert_equal "$(cat "${WORKDIR}/state")" upgrading
  PROBE_STATE='exporting:8.4.11-2' run probe_startup
  assert_equal "${status}" 75
  assert_file_not_exist "${WORKDIR}/started"

  rm "${WORKDIR}/dump-id"
  run stage_dump 'legacy upgrade'
  assert_failure
  assert_equal "$(cat "${WORKDIR}/state")" upgrading
}

@test "a previous attempt's restore status cannot supersede a new export for the same versions" {
  local previous_dir="${status_dir}"
  SOURCE_READ_ONLY=0 stage_dump 'INSERT INTO test VALUES (42);'
  mkdir -p "${previous_dir}/restoring"
  local marker
  for marker in restoring imported; do
    if [[ "${marker}" == imported ]]; then touch "${previous_dir}/imported"; fi
    run post_upgrade 8.4.11-2 8.4.13-1
    assert_failure
    assert_file_exist "${MYSQL_VOLUME}/original-data"
    assert_equal "$(cat "${staged}")" 'INSERT INTO test VALUES (42);'
    assert_equal "$(cat "${WORKDIR}/state")" upgrading
    assert_file_not_exist "${WORKDIR}/done"
  done
  mv "${previous_dir}" "${WORKDIR}/previous-archive"
  run post_upgrade 8.4.11-2 8.4.13-1
  assert_success
  assert_equal "$(cat "${MYSQL_VOLUME}/imported")" 'INSERT INTO test VALUES (42);'
}
