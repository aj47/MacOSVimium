CONFIG ?= debug
APP    ?= build/MacOSVimium.app
BIN    := .build/$(CONFIG)/macosvimium

.PHONY: all build app run install test dump tree clean

all: app

build:
	swift build -c $(CONFIG)

## Build the .app bundle (set SIGN_ID for a signature that keeps its TCC grant)
app: build
	CONFIG=$(CONFIG) ./scripts/bundle.sh

install: app
	rm -rf /Applications/MacOSVimium.app
	cp -R $(APP) /Applications/MacOSVimium.app
	@echo "installed /Applications/MacOSVimium.app"

run: app
	open $(APP)

test:
	swift test

## What a sweep would label for an app, e.g. `make dump APPID=com.apple.finder`
dump: build
	$(BIN) --dump $(APPID)

## Raw accessibility tree with actions, for debugging empty sweeps
tree: build
	$(BIN) --tree $(APPID)

clean:
	swift package clean
	rm -rf build .build
