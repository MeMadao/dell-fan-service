# dell-fan-service

Stepped CPU fan control for Dell computers, using the `dell-smm-hwmon` kernel driver.

Written for the **Dell OptiPlex 3080 / 3090 Micro**. The BIOS on these machines keeps the fan at ~1800 rpm even when idle (apparently because of a bogus sensor that reads +126°C). The service switches the fan to the `low` state (~1000 rpm) while the CPU is cool and hands control back to the BIOS when it heats up.

It should also work on other Dell machines where `dell_smm` exposes a `pwm1_enable` file in `/sys/class/hwmon`.

## How it works

Dell SMM does not accept an arbitrary RPM or PWM percentage, only discrete states: `low` (pwm 128) and `high` (pwm 255). The fan curve is therefore defined as temperature zones:

```
ZONES="0:low 70:bios 80:high"
```

| CPU temperature | Mode |
|---|---|
| below 70°C | `low`, ~1000 rpm |
| from 70°C | automatic BIOS control |
| from 80°C | `high`, maximum speed |

Switching to a higher zone is immediate. Switching to a lower one happens only after the CPU has cooled `HYST` degrees below the threshold of the current zone.

Control is returned to the BIOS:
- in a `bios` zone;
- if the temperature sensor cannot be read;
- when the service stops or crashes, or the package is removed.

The configuration does not allow stopping the fan (`0` / `off`).

## Installing the .deb

```bash
apt install ./dell-fan-service_1.0.0_all.deb
```

The service is enabled and started automatically. To check it:

```bash
dell-fan-service status
journalctl -u dell-fan-service -f
```

## Building the package

On Debian 12/13 or Proxmox VE 8/9:

```bash
apt install build-essential debhelper
git clone <your-repo-url> dell-fan-service
cd dell-fan-service
dpkg-buildpackage -us -uc -b      # or: make deb
```

The package is written one level up: `../dell-fan-service_1.0.0_all.deb`. The tests (`make check`) run as part of the build.

## Configuration

Settings are in `/etc/dell-fan-service.conf`:

| Option | Default | Description |
|---|---|---|
| `ZONES` | `"0:low 70:bios 80:high"` | `THRESHOLD:MODE` zones; modes are `low`, `high`, `bios` or a pwm value `64..255` (rounded by the driver: up to 191 is `low`, above is `high`) |
| `HYST` | `8` | degrees C to cool below the threshold before switching to a lower zone |
| `INTERVAL` | `10` | polling interval, seconds |
| `LOW_MAX_RPM` | `1600` | if the fan is faster than this in `low`, the state is applied again (`0` disables the check) |
| `TEMP_SENSOR` | empty | sensor file in millidegrees C; empty means coretemp `Package id 0` |

Apply changes without a restart:

```bash
dell-fan-service check               # validate the config
systemctl reload dell-fan-service
```

If the new config is invalid, the service keeps the previous one and logs a warning.

Examples:

```bash
ZONES="0:low 65:high"                # quiet below 65C, then straight to maximum
ZONES="0:low 75:bios 85:high"        # quieter under load (75C threshold)
```

Keeping the `low` zone above 80°C is not recommended: that is the `high` limit reported by `coretemp` on the i3-10105T. The die limit of that CPU is 100°C (TJunction). The 72°C in its specification is TCase, the temperature of the heat spreader, and is not comparable with `sensors` readings.

## Commands

```
dell-fan-service status    show temperature, fan speed and the active zone
dell-fan-service check     validate the config and detect sensors
dell-fan-service probe     measure RPM of the low and high states (stop the service first)
dell-fan-service restore   give fan control back to the BIOS
dell-fan-service version   print the version
```

Temporarily give control back to the BIOS:

```bash
systemctl stop dell-fan-service      # resume: systemctl start dell-fan-service
```

Turn it off permanently:

```bash
systemctl disable --now dell-fan-service
# or remove the package:
apt remove dell-fan-service          # apt purge also removes the config
```

## Compatibility

To check whether a machine supports manual control:

```bash
modprobe dell-smm-hwmon ignore_dmi=1 restricted=0
ls /sys/class/hwmon/hwmon*/pwm1_enable
```

Other drivers can also provide `pwm1_enable`; the one that matters is in the directory whose `name` file contains `dell_smm`. If it is missing, the service exits with code 3 and is not restarted.

After a BIOS update, stop the service and run `dell-fan-service probe`: Dell may change the SMM behaviour.

## Files

| Path | Purpose |
|---|---|
| `/usr/sbin/dell-fan-service` | daemon and command-line tool |
| `/etc/dell-fan-service.conf` | settings |
| `/etc/modprobe.d/dell-fan-service.conf` | `dell-smm-hwmon` module options |
| `/usr/lib/systemd/system/dell-fan-service.service` | systemd unit (`/lib/...` on Debian 12) |
| `/run/dell-fan-service/state` | active zone |

## Repository layout

```
src/dell-fan-service        the script
conf/                       config file and module options
systemd/                    unit file
man/dell-fan-service.8      man page
tests/run-tests.sh          tests against a fake /sys/class/hwmon
debian/                     packaging
Makefile                    install / check / deb
```

Manual install without a package:

```bash
make install install-systemd
systemctl daemon-reload
systemctl enable --now dell-fan-service
```

## License

MIT, see [LICENSE](LICENSE).
