# MySQL Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [v8.4.13-2] - 2026-12-03
### Fixed
- [#70] Allow the source Dogu to restart and retry an interrupted upgrade export without allowing startup during restore.
- [#66] Keep the upgrade dump on persistent storage until MySQL restores it successfully.
- [#66] Make the source database read-only before exporting so acknowledged writes are not lost at cutover.
- [#68] Fix the image build by pinning MySQL 8.4.13.1 from the 8.4 LTS APT repository.
- [#68] Detect the container memory limit from the cgroup (v2 and v1); the detection always failed before, so `innodb_buffer_pool_size` was fixed to 512 MiB

### Changed
- [#68] `innodb_buffer_pool_size` is the largest power of two that is at most half of the memory limit (at least 128 MiB); `innodb_buffer_pool_instances` is set to 8

## [v8.4.13-1] - 2026-11-04
### Changed
- [#62] Update MySQL to v8.4.13
- [#62] Update base image to v13.7-4
- [#62] Bump mysql-apt-config to v0.8.36-1

## [v8.4.11-2] - 2026-09-18
### Changed
- [#63] Update base image to v13.6-5

### Security
- [#63] Fix [CVE-2026-57433](https://nvd.nist.gov/vuln/detail/CVE-2026-57433)

## [v8.4.11-1] - 2026-09-02
### Changed
- [#57] Update mysql to v8.4.11
### Added
- [#60] Update docs for multinode

## [v8.4.10-1] - 2026-07-06
### Changed
- [#57] Update mysql to v8.4.10
- [#57] Update base-debian image to v13.5-3

## [v8.4.9-1] - 2026-04-29
### Changed
- [#55] Update mysql to v8.4.9
- [#55] Update base-debian image to v13.4-1

### Security
- [#55] Fix [CVE-2026-31789](https://nvd.nist.gov/vuln/detail/CVE-2026-31789)

## [v8.4.8-3] - 2026-04-02
### Changed
- [#52] Update debian base-image to 13.3-6

### Security
- [#52] Fix [cve-2026-0861](https://avd.aquasec.com/nvd/2026/cve-2026-0861/)

## [v8.4.8-2] - 2026-02-17
### Changed
- [#50] Update BaseImage to base-debian:12.9-6
- [#48] Upgrade MySQL to 8.4.8
- [#48] Update Makefiles to 10.6.0

## [v8.4.6-1] - 2025-08-12
### Changed
- [#42] Upgrade MySQL to 8.4.6
- [#42] Added pipe-build-lib

## [v8.4.5-4] - 2025-06-16
### Fixed
- [#40] Use uid 100 and gid 101 for the local config volume because 1000 does not exist in the container.

## [v8.4.5-3] - 2025-06-06
### Changed
- [#38] Integrated Shared Pipeline (Jenkinsfile)

### Security
- [#38] Fix [CVE-2023-6879](https://nvd.nist.gov/vuln/detail/CVE-2023-6879) 
- [#38] Fix [CVE-2025-48174](https://nvd.nist.gov/vuln/detail/CVE-2025-48174)

## [v8.4.5-2] - 2025-05-14
### Changed
- This version contains only technical changes:
  - Disable NUMA interleave policies.
  - Replace deprecated options with their superseding successors.

## [v8.4.5-1] - 2025-05-12
### Changed
- [#35] Upgrade MySQL to 8.4.5
- [#35] Upgrade Debian base image to 12.9-1
- [#35] Upgrade mysql-apt-config utility to 0.8.34

## [v8.4.4-2] - 2025-04-24

### Changed
- [#33] Set sensible resource requests and limits

## [v8.4.4-1] - 2025-02-27
### Changed
- Upgrade mysql to 8.4.4
- Upgrade ces-build-lib to 4.0.1, dogu-build-lib to 3.0.0
- Upgrade makefiles
### Security
- add Trivy scan to Jenkins pipeline

## [v8.4.3-1] - 2024-11-19
- Upgrade mysql to 8.4.3 (LTS)
- Save SQL-Dumpfile for maintenance purposes
- Enable deprecated "mysql_native_password" encryption plugin for legacy support
- Warning if database contains deprecated user password encryption

## [v8.4.2-1] - 2024-11-14
> **WARNING!** This release contains an error so that this version was retracted. The next release will remove this error.

### Changed
- Upgrade mysql to 8.4.2 (LTS)

## [v8.0.38-3] - 2024-09-18
### Changed
- Relicense to AGPL-3.0-only

## [v8.0.38-2] - 2024-08-07
### Changed
- Upgrade debian base image to 12.6-1

### Security
- fix CVE-2024-41110 (#22)

## [v8.0.38-1] - 2024-07-02
### Changed
- Upgrade mysql to 8.0.38
- Upgrade debian base image to 12.5-4
- Upgrade makefiles to 9.1.0

### Fixed
- Fixed a bug, where it was not possible to do a dogu upgrade, when no service accounts existed
- Fixed the upgrade-scripts which previously produced an error

## [v8.0.33-4] - 2024-06-10
### Changed
- [#19] Move state that should be persistent between restarts to local config.

## [v8.0.33-3] - 2024-04-09
### Fixed
- Fixed CVE-2023-25775 CVE-2023-5178

### Changed
- Upgrade Makefiles to 9.0.3

## [v8.0.33-2] - 2023-06-27
### Added
- Config options for [resource requirements](https://github.com/cloudogu/dogu-development-docs/blob/main/docs/important/relevant_functionalities_en.md#resource-requirements) (#14)

## [v8.0.33-1] - 2023-04-24
### Changed
- Update Base-image to 11.6-1 (#12)
- Update Mysql to Version 8.0.33 (#12)
  
## [v8.0.32-1] - 2023-02-13
### Changed
- Upgrade mysql to Version 8.0.32 (#10)
- Do not use flag `--log-warnings` anymore as it has been removed in mysql8
  - Use `log_error_verbosity` instead and set default log level to WARN.

## [v5.7.37-4] - 2022-06-16
### Changed
- Remove mysql lockfile (/var/run/mysqld/mysqld.sock) at dogu startup (#8)

## [v5.7.37-3] - 2022-05-18
### Changed
- docker container user is now root (#6)
- mysqld process runs under 'mysql' user (#6)

## [v5.7.37-2] - 2022-04-11
### Changed
- Upgrade packages to fix CVE-2018-25032; #4

## [v5.7.37-1] - 2022-03-15
### Added
- Add MySQL v5.7.37 (#1)
