# Configuration of the MySQL Dogu

## Prerequisite

* MySQL is successfully [installed](Install_Dogu_en.md)

## Writes during upgrades

Before exporting, the Dogu enables `super_read_only` on the source. Clients can still read, but writes can fail with MySQL error 1290, including at commit. Retry rejected transactions on the target after the upgrade. The setting survives a source restart but is not imported into the new database.

The pre-upgrade hook marks the upgrade ready for cutover only after saving the complete dump. If the source container stops during export, it can restart with the original data so you can retry the upgrade. Starting the source does not remove the write protection.

The completed dump stays at `/var/lib/mysql/.mysql-upgrade/<id>/alldb.sql` until restore succeeds. Restore requires both the bare `upgrade_dump_id` and `local_state=upgrading`. If either registry write fails, retry **pre-upgrade on the source**. The hook can publish the same prepared dump after a restart without exporting again if the versions match and the original database is still read-only. Do not set the cutover flag by hand.

If the target changes or the source is writable, pre-upgrade revokes the previous cutover before exporting again. Before the first dump, the hook saves a hard link to the original `auto.cnf` at `.mysql-upgrade/source`. If that identity does not match on retry, or restore status exists under `/var/ces/config/mysql-upgrade/`, the hook refuses to export. A copy of `auto.cnf` is not the original file.

During `local_state=exporting:<source-version>`, only the original source should start; no dump is eligible for restore. Older sources may clear this state on restart. The target still waits if `upgrade_dump_id` contains `exporting:<source-version>` or `pending.<id>`. Even if both keys are lost, the target waits while `.mysql-upgrade/` remains. Retry pre-upgrade on the original source rather than clearing the reservation or selecting an older dump.

- **Export failed, restore never started:** Leave the source read-only and retry the upgrade. To abandon it instead, first stop automatic retries and verify the original database is intact and no restore has started. Keep a backup. On 5.7, unlink `/var/lib/mysql/.my.cnf` only if it is the upgrade's hard link to `.mysql-upgrade/source-read-only.cnf`. Archive `.mysql-upgrade/` outside the data directory, then clear `upgrade_dump_id` and `local_state` with `doguctl config --rm`. Restore the source's previous read-only settings before resuming writes. On MySQL 8 restore both the runtime and persisted settings; use `RESET PERSIST super_read_only` only if there was no previous persisted value. Do not edit `mysqld-auto.cnf`.
- **SQL import reported failure and shut down cleanly:** Fix the reported cause and retry **post-upgrade** with the same versions. It discards the partial target database and imports the same dump from scratch. Do not re-export from the target.
- **Restore interrupted:** If `restoring/` remains without an `imported` marker, the target may be incomplete. Stop retries, keep clients and the restore server stopped, and snapshot the data, status and dump before investigation. Verify the attempt ID, versions and dump (preferably by restoring it separately). Only if rebuilding the target is safe, remove the empty `restoring/` marker for that attempt and retry post-upgrade. If unclear, escalate without deleting anything. If `imported` exists, retry post-upgrade normally: it finishes cleanup without importing again.

## Configuration options

The MySQL-Dogu is configured via the registry.
There are several ways to configure values in the registry.
In short you can:
1. configure a dogu with `kubectl edit configmap mysql-config` (recommended)
2. update the configuration values using a blueprint

## Configuration

All configuration keys for MySQL settings have the key prefix `/config/mysql/`.
MySQL provides the following settings:

#### logging behavior
* Configuration key path: `logging/root`
* Content: Modifies the logging behavior of the MySQL Docker container. This value becomes active only after container restart.
* Data type: String
* Valid values: ERROR, WARN, INFO, DEBUG
* Default value: ERROR
* See [logging_en.md](logging_en.md)

#### Physical memory limit
* Configuration key path: `container_config/memory_limit`
* Content: Limits the memory (RAM) of the MySQL Docker container. `0b` disables the memory limit. The MySQL system variable `innodb_buffer_pool_size` is calculated from the actual memory limit of the container (see [Behavior of RAM configurations](#behavior-of-ram-configurations)). Without a memory limit, `innodb_buffer_pool_size` receives 512 MiB of RAM. To successfully apply this value, the MySQL container must be re-created using `cesapp recreate`. 
* Data type: Binary memory specification.
* Valid values: Integer followed by [b,k,m,g] (byte, kibibyte, mebibyte, gibibyte)
* Example: `1750m` = 1750 MebiByte

#### Physical swap limit
* Configuration key path: `container_config/swap_limit`
* Content: Limits the swap of the MySQL Docker container. `0b` will disable swapping.
* Data type: Binary storage specification.
* Valid values: Integer followed by [b,k,m,g] (byte, kibibyte, mebibyte, gibibyte)
* Example: `1750m` = 1750 MebiByte


## About RAM and swap memory behavior

### Behavior of RAM configurations

On startup, the dogu reads the memory limit of the container from the cgroup (`/sys/fs/cgroup/memory.max`, or `/sys/fs/cgroup/memory/memory.limit_in_bytes` with cgroup v1). If the container has no memory limit, MySQL takes 512 MiB for the `innodb_buffer_pool_size` system variable.

If a memory limit is set (see `container_config/memory_limit`), `innodb_buffer_pool_size` gets the largest power of two that is at most half of the limit, but at least 128 MiB. The other half stays free for connections, sort buffers, temporary tables and dump imports. Examples: 600 MiB → 256 MiB, 800 MiB → 256 MiB, 1 GiB → 512 MiB, 2 GiB → 1 GiB, 4 GiB → 2 GiB, 8 GiB → 4 GiB. See the [MySQL documentation](https://MySQL.com/kb/en/innodb-buffer-pool/) for more information.

### Behavior of Swap memory configurations

If no swap limit (see `container_config/swap_limit`) or a zero value has been set, then swapping behavior is disabled for this container. If a different value was set, then several things affect the swapping behavior.

Basically, the specified limit is applied to the container at container creation time. See the [Docker documentation](https://docs.docker.com/config/containers/resource_constraints/#--memory-swap-details) for more information. In addition, MySQL recommends a certain [`swappiness` behavior](https://MySQL.com/kb/en/configuring-swappiness/). However, this behavior depends predominantly on the swappiness configuration of the Cloudogu EcoSystem. The respective configuration can be identified both in the Cloudogu EcoSystem with `sysctl vm.swappiness` or in the MySQL container with `docker exec -it MySQL sysctl vm.swappiness`. However, due to technical constraints, it is currently not possible to automatically configure the swappiness of MySQL at container startup time.
