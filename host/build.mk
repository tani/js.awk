# Host helper: ICU 79.1 (static, project-local) + build/jsawk-host.
ICU_VERSION := 79.1
ICU_SHA256  := 06fa63ecb521048f8082f12ad988f6b678d90cbd88aafce24cbc94902b191d99
ICU_URL     := https://github.com/unicode-org/icu/releases/download/release-79.1/icu4c-79.1-sources.tgz
ICU_DIR     := .deps/icu
ICU_PREFIX  := $(abspath $(ICU_DIR)/prefix)
ICU_STAMP   := $(ICU_DIR)/.installed-$(ICU_VERSION)
ICU_PC      := PKG_CONFIG_PATH=$(ICU_PREFIX)/lib/pkgconfig pkg-config --static
CXX         ?= c++
HOST_JOBS   ?= $(shell nproc 2>/dev/null || echo 4)

.PHONY: host
host: build/jsawk-host

$(ICU_DIR)/icu4c.tgz:
	mkdir -p $(ICU_DIR)
	curl -fLsS -o $@.part $(ICU_URL)
	echo "$(ICU_SHA256)  $@.part" | sha256sum -c - >/dev/null
	mv $@.part $@

$(ICU_STAMP): $(ICU_DIR)/icu4c.tgz
	rm -rf $(ICU_DIR)/src $(ICU_PREFIX)
	mkdir -p $(ICU_DIR)/src $(ICU_DIR)/build
	tar -xzf $< -C $(ICU_DIR)/src
	rm -rf $(ICU_DIR)/build && mkdir -p $(ICU_DIR)/build
	cd $(ICU_DIR)/build && \
	  CXXFLAGS="-O2" CFLAGS="-O2" ../src/icu/source/runConfigureICU Linux \
	    --prefix=$(ICU_PREFIX) --enable-static --disable-shared \
	    --with-data-packaging=static --disable-tests --disable-samples \
	    --disable-extras --disable-icuio --disable-layoutex
	$(MAKE) -C $(ICU_DIR)/build -j$(HOST_JOBS)
	$(MAKE) -C $(ICU_DIR)/build install
	touch $@

build/ucd17.inc: host/gen_ucd.py
	/usr/bin/python3 -B host/gen_ucd.py
build/jsawk-host: host/services.cpp build/ucd17.inc $(ICU_STAMP)
	mkdir -p build
	$(CXX) -std=c++17 -O2 -Wall -Wextra -Ibuild -o $@ $< \
	  $$($(ICU_PC) --cflags icu-i18n icu-uc) $$($(ICU_PC) --libs icu-i18n icu-uc)
