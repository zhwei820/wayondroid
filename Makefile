# Builds run in the docker build container (repo at /src); phone targets use the Mac's adb.
# CONTAINER defaults to the running eclipse-temurin:17-jdk-jammy container; inside a container
# (/.dockerenv) commands run directly.

CONTAINER ?= $(shell docker ps --filter ancestor=eclipse-temurin:17-jdk-jammy --format '{{.Names}}' 2>/dev/null | head -1)
ANDROID_HOME_IN := /root/Android/Sdk
ADB ?= $(shell command -v adb || echo $(HOME)/Library/Android/sdk/platform-tools/adb)
PKG := com.hexadecinull.vineos.debug
APK := app/build/outputs/apk/debug/app-debug.apk
JNI := app/src/main/jniLibs/arm64-v8a
GPU_LIBS := $(JNI)/libvine_kumquat.so $(JNI)/libgfxstream_backend.so $(JNI)/libvine_vk_gfxstream.so
HAL_LIBS := $(JNI)/libvine_sensors_multihal.so $(JNI)/libvine_rild.so
INSTANCE ?=

ifneq ($(wildcard /.dockerenv),)
IN = bash -c 'export ANDROID_HOME=$${ANDROID_HOME:-$(ANDROID_HOME_IN)}; [ -f ~/.cargo/env ] && . ~/.cargo/env; $(1)'
else
IN = $(if $(CONTAINER),,$(error no build container running: colima start, then start it or pass CONTAINER=name)) \
	docker exec $(2) $(CONTAINER) bash -c 'cd /src && export ANDROID_HOME=$(ANDROID_HOME_IN) && . ~/.cargo/env && $(1)'
endif

.DEFAULT_GOAL := help
.PHONY: help all apk gpu hal install deploy launch test tawcroot-test lint wetype reset \
	shell gradle-stop clean distclean

help: ## List targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-14s %s\n", $$1, $$2}'
	@echo "  vars: CONTAINER=$(CONTAINER) INSTANCE=<id> (guest targets; default the single running one)"

all: apk ## GPU libs + sensor/RIL HAL (when missing) + debug APK

# Built only when missing: build-gpu.sh takes long; `make gpu` forces it
$(GPU_LIBS):
	$(call IN,scripts/gpu/build-gpu.sh)
$(HAL_LIBS):
	$(call IN,python3 scripts/sensors/fetch-hal.py --abi arm64-v8a)

gpu: ## Rebuild GPU libs (gfxstream, mesa, kumquat)
	$(call IN,scripts/gpu/build-gpu.sh)

hal: ## Refetch the emulator sensors HAL and RIL
	$(call IN,python3 scripts/sensors/fetch-hal.py --abi arm64-v8a)

apk: $(GPU_LIBS) $(HAL_LIBS) ## Build the debug APK
	$(call IN,./gradlew :app:assembleDebug --no-watch-fs)

install: ## Install the built APK on the phone (never uninstalls: that wipes instances)
	$(ADB) install -r $(APK)

deploy: apk install launch ## Build, install, open the app

launch: ## Open the app on the phone
	$(ADB) shell am start -n $(PKG)/com.hexadecinull.vineos.MainActivity

test: ## App unit tests
	$(call IN,./gradlew :app:testDebugUnitTest --no-watch-fs)

tawcroot-test: ## tawcroot host tests
	$(call IN,tawcroot/test.sh --host)

lint: ## ktlint
	$(call IN,./gradlew ktlintCheck --no-watch-fs)

wetype: ## Install WeChat Input Method into the guest as default keyboard
	scripts/install-wetype.sh $(INSTANCE)

reset: ## Factory-reset the guest and wait for boot
	scripts/reset-instance.sh $(INSTANCE)

shell: ## Shell in the build container
	$(call IN,exec bash,-it)

gradle-stop: ## Stop the Gradle daemon (frees ~4 GB in the container)
	$(call IN,./gradlew --stop)

# Build outputs only. Kept: deps/ checkouts, Gradle/cargo caches, local.properties, keystores.
# app/src/main/jniLibs is all generated; the next `make apk` rebuilds GPU libs and refetches the HAL.
clean: ## Remove build outputs
	rm -rf build app/build app/.cxx app/src/main/jniLibs

distclean: clean ## Also remove deps/ checkouts and .gradle (next build reclones)
	rm -rf deps/cleat deps/mesa deps/gfxstream deps/rutabaga_gfx .gradle
