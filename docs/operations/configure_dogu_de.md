# Konfiguration des MySQL-Dogu

## Voraussetzung

* MySQL ist erfolgreich [installiert](Install_Dogu_de.md)

## Schreibzugriffe während eines Upgrades

Vor dem Export aktiviert das Dogu `super_read_only` auf der Quelldatenbank. Clients können weiterhin lesen, aber Schreibzugriffe können mit MySQL-Fehler 1290 scheitern, auch beim Commit. Abgewiesene Transaktionen nach dem Upgrade auf dem Ziel wiederholen. Der Schreibschutz bleibt bei einem Neustart der Quelle erhalten, wird aber nicht in die neue Datenbank importiert.

Erst nach dem Speichern des vollständigen Dumps markiert das Pre-Upgrade-Skript das Upgrade als bereit für den Wechsel auf die Zielversion. Stoppt der Quellcontainer während des Exports, kann er mit den Originaldaten neu starten, sodass sich das Upgrade wiederholen lässt. Der Neustart hebt den Schreibschutz nicht auf.

Der vollständige Dump bleibt bis zum erfolgreichen Import unter `/var/lib/mysql/.mysql-upgrade/<id>/alldb.sql`. Der Import setzt sowohl die reine ID in `upgrade_dump_id` als auch `local_state=upgrading` voraus. Scheitert einer dieser Schreibvorgänge, das **Pre-Upgrade auf der Quelle** wiederholen. Stimmen die Versionen überein und ist die Originaldatenbank weiterhin schreibgeschützt, kann das Skript denselben vorbereiteten Dump nach einem Neustart freigeben, ohne erneut zu exportieren. Das Upgrade-Flag nicht von Hand setzen.

Ändert sich die Zielversion oder ist die Quelle beschreibbar, zieht das Pre-Upgrade die vorherige Freigabe vor dem neuen Export zurück. Vor dem ersten Dump legt das Skript unter `.mysql-upgrade/source` einen Hardlink auf die ursprüngliche `auto.cnf` an. Verweist dieser Link beim nächsten Versuch nicht auf die Originaldatei oder liegt unter `/var/ces/config/mysql-upgrade/` ein Importstatus vor, verweigert das Skript den Export. Eine Kopie der `auto.cnf` genügt nicht.

Bei `local_state=exporting:<Quellversion>` darf nur die ursprüngliche Quelle starten; kein Dump ist für den Import freigegeben. Ältere Quellversionen können diesen Status beim Neustart löschen. Das Ziel wartet weiterhin, wenn `upgrade_dump_id` den Wert `exporting:<Quellversion>` oder `pending.<id>` enthält. Auch wenn beide Schlüssel verloren gehen, wartet das Ziel, solange `.mysql-upgrade/` existiert. Das Pre-Upgrade auf der ursprünglichen Quelle wiederholen, statt die Reservierung zu löschen oder einen älteren Dump auszuwählen.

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
* Inhalt: Beschränkt den Speicher (RAM) des MySQL-Docker-Containers. `0b` deaktiviert das Speicherlimit. Aus dem tatsächlichen Speicherlimit des Containers wird die MySQL-Systemvariable `innodb_buffer_pool_size` berechnet (siehe [Verhalten von RAM-Konfigurationen](#verhalten-von-ram-konfigurationen)). Ohne Speicherlimit erhält `innodb_buffer_pool_size` 512 MiB RAM. Um diesen Wert erfolgreich anzuwenden, muss der MySQL-Container mit `cesapp recreate` neu erzeugt werden.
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

Beim Start liest das Dogu das Speicherlimit des Containers aus der cgroup (`/sys/fs/cgroup/memory.max`, bei cgroup v1 `/sys/fs/cgroup/memory/memory.limit_in_bytes`). Hat der Container kein Speicherlimit, nimmt MySQL 512 MiB für die Systemvariable `innodb_buffer_pool_size`.

Ist ein Speicherlimit gesetzt (siehe `container_config/memory_limit`), erhält `innodb_buffer_pool_size` die größte Zweierpotenz, die höchstens die Hälfte des Limits beträgt, mindestens aber 128 MiB. Die andere Hälfte bleibt frei für Verbindungen, Sortierpuffer, temporäre Tabellen und Dump-Importe. Beispiele: 600 MiB → 256 MiB, 800 MiB → 256 MiB, 1 GiB → 512 MiB, 2 GiB → 1 GiB, 4 GiB → 2 GiB, 8 GiB → 4 GiB. Weitere Informationen hierzu bietet die [MySQL-Dokumentation](https://MySQL.com/kb/en/innodb-buffer-pool/).

### Verhalten von Auslagerungsspeicher

Wenn kein Swap-Limit (siehe `container_config/swap_limit`) oder ein Null-Wert gesetzt wurde, dann wird das Swapping-Verhalten für diesen Container abgeschaltet. Wenn ein anderer Wert gesetzt wurde, dann beeinflussen mehrere Dinge das Swapping-Verhalten.

Grundsätzlich wird das angegebene Limit auf den Container zum Zeitpunkt der Container-Erzeugung angewendet. Siehe hierzu die [Docker-Dokumentation](https://docs.docker.com/config/containers/resource_constraints/#--memory-swap-details). Zudem empfiehlt die MySQL ein bestimmtes [`Swappiness`-Verhalten](https://MySQL.com/kb/en/configuring-swappiness/). Dieses Verhalten hängt jedoch überwiegend von der Swappiness-Konfiguration des Cloudogu EcoSystems ab. Die jeweilige Konfiguration lässt sich sowohl im Cloudogu EcoSystem mit `sysctl vm.swappiness` bzw. im MySQL-Container mit `docker exec -it MySQL sysctl vm.swappiness` identifizieren. Aufgrund technischer Rahmenbedingungen lässt sich derzeit jedoch nicht die Swappiness von MySQL zum Container-Startzeitpunkt automatisiert konfigurieren.
