PYTHON ?= python

APP_TARGETS := koreader weather clock sleep system-status wifi

.PHONY: all apps firmware $(APP_TARGETS) verify-releases
all: firmware apps

apps: $(APP_TARGETS)

firmware: weather clock sleep system-status wifi

firmware $(APP_TARGETS) verify-releases:
	$(PYTHON) -B tools/build.py $@
