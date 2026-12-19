PREFIX ?= /usr
DESTDIR ?= $(CURDIR)/build/stage

.PHONY: all build stage install core plugins apps pkg-arch clean

all: build

build:
	./scripts/build-all.sh --prefix="$(PREFIX)" --destdir="$(DESTDIR)"

stage: build

install:
	./scripts/build-all.sh --prefix="$(PREFIX)" --destdir="$(DESTDIR)" --install

core:
	./scripts/build-all.sh --prefix="$(PREFIX)" --destdir="$(DESTDIR)" --only=core

plugins:
	./scripts/build-all.sh --prefix="$(PREFIX)" --destdir="$(DESTDIR)" --only=plugins

apps:
	./scripts/build-all.sh --prefix="$(PREFIX)" --destdir="$(DESTDIR)" --only=apps

pkg-arch:
	cd packaging/arch && makepkg -sf

clean:
	rm -rf build
