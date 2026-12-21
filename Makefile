PREFIX     ?= /usr
SBINDIR    ?= $(PREFIX)/sbin
MANDIR     ?= $(PREFIX)/share/man
SYSCONFDIR ?= /etc
UNITDIR    ?= /etc/systemd/system

.PHONY: all check install install-systemd uninstall deb clean

all:
	@:

check:
	bash -n src/dell-fan-service
	bash tests/run-tests.sh

# Files shared by the Debian package and a manual install.
# The systemd unit is installed by dh_installsystemd in the package build,
# and by "make install-systemd" for a manual install.
install:
	install -D -m 0755 src/dell-fan-service $(DESTDIR)$(SBINDIR)/dell-fan-service
	install -D -m 0644 man/dell-fan-service.8 $(DESTDIR)$(MANDIR)/man8/dell-fan-service.8
	install -D -m 0644 conf/dell-fan-service.conf $(DESTDIR)$(SYSCONFDIR)/dell-fan-service.conf
	install -D -m 0644 conf/modprobe-dell-smm.conf $(DESTDIR)$(SYSCONFDIR)/modprobe.d/dell-fan-service.conf

install-systemd:
	install -D -m 0644 systemd/dell-fan-service.service $(DESTDIR)$(UNITDIR)/dell-fan-service.service

uninstall:
	rm -f $(DESTDIR)$(SBINDIR)/dell-fan-service
	rm -f $(DESTDIR)$(MANDIR)/man8/dell-fan-service.8
	rm -f $(DESTDIR)$(SYSCONFDIR)/modprobe.d/dell-fan-service.conf
	rm -f $(DESTDIR)$(UNITDIR)/dell-fan-service.service
	@echo "kept $(SYSCONFDIR)/dell-fan-service.conf"

deb:
	dpkg-buildpackage -us -uc -b

clean:
	@:
