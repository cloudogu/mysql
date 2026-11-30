# Konfiguration des MySQL-Dogu

## Voraussetzung

* MySQL ist erfolgreich [installiert](Install_Dogu_de.md)

## Schreibzugriffe während eines Upgrades

Vor dem Export aktiviert das Dogu `super_read_only` auf der Quelldatenbank. Clients können weiterhin lesen, aber Schreibzugriffe können mit MySQL-Fehler 1290 scheitern, auch beim Commit. Abgewiesene Transaktionen nach dem Upgrade auf dem Ziel wiederholen. Der Schreibschutz bleibt bei einem Neustart der Quelle erhalten, wird aber nicht in die neue Datenbank importiert.

Der Dump bleibt bis zum erfolgreichen Import unter `/var/lib/mysql/.mysql-upgrade/<id>/alldb.sql`. `<id>` ist der Wert von `upgrade_dump_id`. Unter `/var/ces/config/mysql-upgrade/<id>/` liegt nur der Status des Imports, kein zweiter Dump.

- **Export fehlgeschlagen, Import noch nicht gestartet:** Die Quelle schreibgeschützt lassen und das Upgrade wiederholen. Bei einem endgültigen Abbruch zuerst automatische Wiederholungen stoppen und prüfen, dass die Originaldatenbank intakt ist und noch kein Import begonnen hat. Eine Sicherung aufbewahren. Unter 5.7 `/var/lib/mysql/.my.cnf` nur entfernen, wenn es der vom Upgrade angelegte Hardlink auf `.mysql-upgrade/source-read-only.cnf` ist. `.mysql-upgrade/` außerhalb des Datenverzeichnisses archivieren, dann `upgrade_dump_id` und `local_state` mit `doguctl config --rm` entfernen. Vor neuen Schreibzugriffen die ursprünglichen Schreibschutzeinstellungen wiederherstellen. Unter MySQL 8 sowohl den laufenden als auch den gespeicherten Wert berücksichtigen; `RESET PERSIST super_read_only` nur verwenden, wenn vorher kein Wert gespeichert war. `mysqld-auto.cnf` nicht editieren.
- **SQL-Import mit Fehler beendet, Restore-Server sauber heruntergefahren:** Die gemeldete Ursache beheben und **Post-Upgrade** mit denselben Versionen wiederholen. Es verwirft die teilweise importierte Zieldatenbank und liest denselben Dump von Anfang an ein. Nicht erneut vom Ziel exportieren.
- **Import unterbrochen:** Bleibt `restoring/` ohne den Marker `imported` zurück, kann die Zieldatenbank unvollständig sein. Wiederholungen stoppen, Clients und Restore-Server angehalten lassen und vor der Untersuchung Daten, Status und Dump sichern. ID, Versionen und Dump prüfen, möglichst durch einen separaten Testimport. Nur wenn das Ziel gefahrlos neu aufgebaut werden kann, den leeren Marker `restoring/` dieses Versuchs entfernen und Post-Upgrade wiederholen. Im Zweifel nichts löschen und Unterstützung holen. Existiert `imported`, genügt ein regulärer Post-Upgrade-Versuch: Er räumt auf, ohne erneut zu importieren.

## Konfigurationsmöglichkeiten

Das MySQL-Dogu wird über die Registry konfiguriert.
Es gibt mehrere Möglichkeiten, um Werte in der Registry zu konfigurieren.
Kurzgefasst kann man:
1. Ein Dogu mit `kubectl edit configmap mysql-config` konfigurieren (empfohlen)
2. Die Konfigurationswerte mithilfe eines Blueprint aktualisieren

## Konfiguration

MySQL bietet die folgenden Einstellungen:

#### Logging-Verhalten
* Konfigurationsschlüssel-Pfad: `logging/root`
* Inhalt: Verändert das Logging-Verhalten des MySQL-Docker-Containers. Dieser Wert wird erst nach dem Container-Neustart aktiv.
* Datentyp: String
* Valide Werte: ERROR, WARN, INFO, DEBUG
* Standardwert: ERROR
* Siehe [logging_de.md](logging_de.md)

#### Physisches Speicherlimit
* Konfigurationsschlüssel-Pfad: `container_config/memory_limit`
* Inhalt: Beschränkt den Speicher (RAM) des MySQL-Docker-Containers. `0b` deaktiviert das Speicherlimit. Wenn dieser Wert mit einem Nicht-Null-Wert gesetzt wurde, werden 80 % des Speichers auf MySQLs wichtigster Systemvariable `innodb_buffer_pool_size` abgebildet. Ansonsten erhält `innodb_buffer_pool_size` standardmäßig 512 MB RAM. Um diesen Wert erfolgreich anzuwenden, muss der MySQL-Container mit `cesapp recreate` neu erzeugt werden.
* Datentyp: Binäre Speicherangabe
* Valide Werte: Ganzzahl gefolgt von [b,k,m,g] (byte, kibibyte, mebibyte, gibibyte)
* Beispiel: `1750m` = 1750 MebiByte

#### Physisches Swaplimit
* Konfigurationsschlüssel-Pfad: `container_config/swap_limit`
* Inhalt: Beschränkt den Swap des MySQL-Docker-Containers. `0b` deaktiviert das Swaplimit.
* Datentyp: Binäre Speicherangabe
* Valide Werte: Ganzzahl gefolgt von [b,k,m,g] (byte, kibibyte, mebibyte, gibibyte)
* Beispiel: `1750m` = 1750 MebiByte


## Über das Verhalten von RAM- und Auslagerungsspeicher

### Verhalten von RAM-Konfigurationen

Wenn kein Speicherlimit gesetzt (siehe `container_config/memory_limit`) wurde, dann nimmt MySQL 512 MB für die Systemvariable `innodb_buffer_pool_size`. Wenn andererseits ein Speicherlimit gesetzt wurde, dann werden 80 % des konfigurierten Speichers für diese Systemvariable verwendet. Weitere Informationen hierzu bietet die [MySQL-Dokumentation](https://MySQL.com/kb/en/innodb-buffer-pool/).

### Verhalten von Auslagerungsspeicher

Wenn kein Swap-Limit (siehe `container_config/swap_limit`) oder ein Null-Wert gesetzt wurde, dann wird das Swapping-Verhalten für diesen Container abgeschaltet. Wenn ein anderer Wert gesetzt wurde, dann beeinflussen mehrere Dinge das Swapping-Verhalten.

Grundsätzlich wird das angegebene Limit auf den Container zum Zeitpunkt der Container-Erzeugung angewendet. Siehe hierzu die [Docker-Dokumentation](https://docs.docker.com/config/containers/resource_constraints/#--memory-swap-details). Zudem empfiehlt die MySQL ein bestimmtes [`Swappiness`-Verhalten](https://MySQL.com/kb/en/configuring-swappiness/). Dieses Verhalten hängt jedoch überwiegend von der Swappiness-Konfiguration des Cloudogu EcoSystems ab. Die jeweilige Konfiguration lässt sich sowohl im Cloudogu EcoSystem mit `sysctl vm.swappiness` bzw. im MySQL-Container mit `docker exec -it MySQL sysctl vm.swappiness` identifizieren. Aufgrund technischer Rahmenbedingungen lässt sich derzeit jedoch nicht die Swappiness von MySQL zum Container-Startzeitpunkt automatisiert konfigurieren.
