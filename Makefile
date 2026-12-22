APP     = build/Switcher.app
BIN     = build/switcher
SIGN_ID = $(shell security find-identity -p codesigning | grep -q tapd-dev && echo tapd-dev || echo -)
APPDIR  = $(HOME)/Applications
AGENT   = $(HOME)/Library/LaunchAgents/com.jhickner.switcher.plist
SRC     = $(wildcard src/*.swift)

all: $(APP)

$(BIN): $(SRC)
	@mkdir -p build
	swiftc -O -swift-version 5 -F/System/Library/PrivateFrameworks -framework SkyLight -framework ScriptingBridge $(SRC) -o $(BIN)

$(APP): $(BIN) Info.plist $(wildcard fonts/*)
	@rm -rf $(APP)
	@mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources/fonts
	@cp Info.plist $(APP)/Contents/Info.plist
	@cp $(BIN) $(APP)/Contents/MacOS/switcher
	@cp fonts/* $(APP)/Contents/Resources/fonts/
	@codesign --force --sign $(SIGN_ID) --identifier com.jhickner.switcher --timestamp=none $(APP)

pilot: $(APP)
	python3 pilot/pilot.py $(GROUPS)

install: $(APP)
	-launchctl bootout gui/$$(id -u)/com.jhickner.switcher 2>/dev/null
	@mkdir -p $(APPDIR) $(HOME)/.local/bin
	@rm -rf $(APPDIR)/Switcher.app
	@cp -R $(APP) $(APPDIR)/Switcher.app
	@ln -sf $(APPDIR)/Switcher.app/Contents/MacOS/switcher $(HOME)/.local/bin/switcher
	@sed "s|HOME|$(HOME)|g" com.jhickner.switcher.plist > $(AGENT)
	launchctl bootstrap gui/$$(id -u) $(AGENT)

install-bcg: $(APP)
	ssh bcg 'launchctl bootout gui/$$(id -u)/com.jhickner.switcher 2>/dev/null; mkdir -p Applications .local/bin .config/switcher Library/LaunchAgents'
	rsync -a --delete $(APP)/ bcg:Applications/Switcher.app/
	sed "s|HOME|__HOME__|g" com.jhickner.switcher.plist | ssh bcg 'sed "s|__HOME__|$$HOME|g" > Library/LaunchAgents/com.jhickner.switcher.plist; \
		ln -sf $$HOME/Applications/Switcher.app/Contents/MacOS/switcher .local/bin/switcher; \
		[ -f .config/switcher/config.json ] || echo "{\"activation\": \"command\"}" > .config/switcher/config.json; \
		launchctl bootstrap gui/$$(id -u) Library/LaunchAgents/com.jhickner.switcher.plist'

uninstall:
	-launchctl bootout gui/$$(id -u)/com.jhickner.switcher 2>/dev/null
	rm -f $(AGENT) $(HOME)/.local/bin/switcher
	rm -rf $(APPDIR)/Switcher.app

clean:
	rm -rf build

.PHONY: all pilot install install-bcg uninstall clean
