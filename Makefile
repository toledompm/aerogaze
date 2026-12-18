APP := $(HOME)/Applications/Aerogaze.app
AGENT := $(HOME)/Library/LaunchAgents/local.aerogaze.plist
DOMAIN := gui/$(shell id -u)

.PHONY: build install agent unagent restart clean

build:
	swift build -c release

install: build
	mkdir -p "$(APP)/Contents/MacOS"
	cp Resources/Info.plist "$(APP)/Contents/Info.plist"
	cp .build/release/aerogaze "$(APP)/Contents/MacOS/aerogaze"
	codesign --force --sign - --identifier local.aerogaze "$(APP)"
	mkdir -p "$(HOME)/.local/bin"
	ln -sf "$(CURDIR)/bin/aerogaze" "$(HOME)/.local/bin/aerogaze"

agent: install
	sed -e 's|@APP@|$(APP)|g' -e 's|@HOME@|$(HOME)|g' Resources/local.aerogaze.plist > "$(AGENT)"
	launchctl bootout $(DOMAIN)/local.aerogaze 2>/dev/null; for i in $$(seq 50); do launchctl print $(DOMAIN)/local.aerogaze >/dev/null 2>&1 || break; sleep 0.2; done
	launchctl bootstrap $(DOMAIN) "$(AGENT)"

restart:
	launchctl kickstart -k $(DOMAIN)/local.aerogaze

unagent:
	launchctl bootout $(DOMAIN)/local.aerogaze 2>/dev/null || true
	rm -f "$(AGENT)"

clean:
	rm -rf .build
