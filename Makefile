ID := io.github.toledompm.aerogaze
PREFIX ?= $(HOME)/.local
APP := $(HOME)/Applications/Aerogaze.app
AGENT := $(HOME)/Library/LaunchAgents/$(ID).plist
DOMAIN := gui/$(shell id -u)

.PHONY: build install agent unagent restart clean

build:
	swift build -c release

install: build
	mkdir -p "$(APP)/Contents/MacOS"
	cp Resources/Info.plist "$(APP)/Contents/Info.plist"
	cp .build/release/aerogaze "$(APP)/Contents/MacOS/aerogaze"
	codesign --force --sign - --identifier $(ID) "$(APP)"
	mkdir -p "$(PREFIX)/bin"
	ln -sf "$(CURDIR)/bin/aerogaze" "$(PREFIX)/bin/aerogaze"

agent: install
	sed -e 's|@ID@|$(ID)|g' -e 's|@APP@|$(APP)|g' -e 's|@HOME@|$(HOME)|g' Resources/launchagent.plist > "$(AGENT)"
	launchctl bootout $(DOMAIN)/$(ID) 2>/dev/null; for i in $$(seq 50); do launchctl print $(DOMAIN)/$(ID) >/dev/null 2>&1 || break; sleep 0.2; done
	launchctl bootstrap $(DOMAIN) "$(AGENT)"

restart:
	launchctl kickstart -k $(DOMAIN)/$(ID)

unagent:
	launchctl bootout $(DOMAIN)/$(ID) 2>/dev/null || true
	rm -f "$(AGENT)"

clean:
	rm -rf .build
