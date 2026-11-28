# SPDX-FileCopyrightText: 2026 Aaron Bockelie <aaronsb@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# kwin-canvas — an infinite canvas for KWin as a QML effect plus a ground wallpaper,
# a panel applet and a terminal CLI.
# `make` alone prints this help. Targets are documented with a trailing `## text`.

EFFECT_ID   := kwin-canvas
WALL_ID     := kwin-canvas-ground
APPLET_ID   := org.kde.kwin.canvas.toggle
APPLET_DECOR_ID := org.kde.kwin.canvas.decor
APPLET_MAP_ID := org.kde.kwin.canvas.map
APPLET_DIR   = $(DATA_HOME)/plasma/plasmoids
DECOR_ID    := kwin-canvas-decoration
DECOR_DIR    = $(DATA_HOME)/kwin/decorations
CLI         := tools/kwin-canvas
BIN_DIR     := $(HOME)/.local/bin
# The login check that warns when the plugin was built for another KWin.
AUTOSTART_DIR ?= $(or $(XDG_CONFIG_HOME),$(HOME)/.config)/autostart
PLUGIN_ID   := kwin_canvas_passthrough
BUILD       := build
PLUGIN_BUILD := $(BUILD)/plugin
AUR_PT_DIR  := $(BUILD)/aur-passthrough
DIST        := dist
VERSION     := $(shell cat VERSION)
KPT         := kpackagetool6
# Where the packages land. The live session reads ~/.local/share; the nests
# get their own copy (nest-install), so a test run never changes the code
# the desktop will load at its next login.
DATA_HOME   ?= $(HOME)/.local/share
QDBUS       := qdbus6
NEST        := ./dev/nest.sh
PYTHON      := python3
QMLLINT     := /usr/lib/qt6/bin/qmllint

.DEFAULT_GOAL := help
.PHONY: shaders help deps deps-install install uninstall install-system uninstall-system reload enable disable status hot \
        lint lint-reuse lint-qml lint-shell lint-shader lint-deadcode lint-python \
        tools fixtures fixtures-check play nest nest-down nest-clients nest-fixtures nest-reload nest-shot nest-log nest-clean nest-cmd \
        tutorial test test-panel test-decor test-two-outputs test-shim golden unit demo video clean stage dist pkgbuild aur aur-passthrough release-prepare release-publish tour \
        plugin plugin-try plugin-install-system plugin-status

help: ## Show this help
	@echo "kwin-canvas"
	@echo
	@awk 'BEGIN{FS=":.*## "} /^[a-zA-Z_-]+:.*## /{printf "  \033[1m%-16s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@echo
	@echo "Short form: ./configure.sh install | uninstall | enable | disable | status | try"
	@echo "Nest commands take NEST_NAME=<name> to run a second nest; tests use NEST_NAME=test."
	@echo "Debug commands for the nest: make nest-cmd CMD=\"zoom 0.4 960 540\"  (see docs/testing.md)"

# ---- dependencies -----------------------------------------------------------
deps: ## Check required tools; print what is missing and how to install it
	@dev/deps.sh

deps-install: ## Install missing dependencies with pacman (asks for sudo)
	@dev/deps.sh --install

# ---- checks -----------------------------------------------------------------
# `make lint` is what the CI jobs run, so a pipeline failure can be reproduced
# here. Both tools are in dev/deps.sh; the Qt6 qmllint is asked for by path
# because the Qt5 build in /usr/bin answers to the same name.
lint: lint-reuse lint-qml lint-shell lint-shader lint-deadcode lint-python ## Run the checks the CI jobs run

lint-reuse: ## Check the copyright and licence metadata (REUSE 3.3)
	@command -v reuse >/dev/null 2>&1 || { echo "reuse is not installed: sudo pacman -S reuse"; exit 1; }
	@reuse lint

lint-qml: ## Parse every QML file and fail on a syntax error (qmllint itself exits 0)
	@[ -x $(QMLLINT) ] || { echo "$(QMLLINT) is not installed: sudo pacman -S qt6-declarative"; exit 1; }
	@status=0; for f in $$(git ls-files "*.qml"); do \
	    out=$$($(QMLLINT) "$$f" 2>&1); \
	    if printf '%s' "$$out" | grep -q '\[syntax\]'; then printf '%s\n' "$$f" "$$out"; status=1; fi; \
	done; exit $$status

lint-shell: ## Parse every script with bash -n, then shellcheck at error severity
	@status=0; for f in $$(git ls-files "*.sh"); do bash -n "$$f" || status=1; done; \
	command -v shellcheck >/dev/null 2>&1 || { echo "shellcheck is not installed: sudo pacman -S shellcheck"; exit 1; }; \
	shellcheck --severity=error -x $$(git ls-files "*.sh") || status=1; exit $$status

lint-deadcode: ## The dead-code census: nothing declared may be referenced only at its declaration
	@bash tools/deadcode.sh

lint-shader: ## Compile every shaders/*.frag in the shader wallpaper engine's context (header + shader + wrapper), and check the effect's compiled shaders match their source
	@command -v glslangValidator >/dev/null 2>&1 || { echo "glslangValidator is not installed: sudo pacman -S shaderc"; exit 1; }
	@bash tools/lint-shader.sh
	@if [ -x $(QSB) ]; then for f in effect/contents/shaders/*.frag; do \
		$(QSB) $(QSB_TARGETS) -o $(BUILD)/qsb-check $$f >/dev/null && cmp -s $(BUILD)/qsb-check $$f.qsb \
			|| { echo "$$f.qsb is not $$f compiled: make shaders"; rm -f $(BUILD)/qsb-check; exit 1; }; \
	done; rm -f $(BUILD)/qsb-check; echo "lint-shader: the effect's compiled shaders match their source"; \
	else echo "lint-shader: qsb is not installed (qt6-shadertools), the compiled shaders were not checked"; fi

# The effect's shaders are compiled into .qsb and committed, so installing needs no shader tools.
QSB ?= /usr/lib/qt6/bin/qsb
QSB_TARGETS := --glsl "100 es,120,150" --hlsl 50 --msl 12
shaders: ## Compile the effect's shaders (effect/contents/shaders/*.frag) into the .qsb files the scene loads
	@for f in effect/contents/shaders/*.frag; do $(QSB) $(QSB_TARGETS) -o $$f.qsb $$f && echo "compiled $$f.qsb"; done

lint-python: ## vulture over the Python: no dead functions, imports or variables
	@command -v vulture >/dev/null 2>&1 || { echo "vulture is not installed: sudo pacman -S vulture"; exit 1; }
	@vulture $$(git ls-files "*.py")

# ---- packages ---------------------------------------------------------------
stage:
	rm -rf $(BUILD)/effect $(BUILD)/wallpaper $(BUILD)/applet $(BUILD)/applet-decor $(BUILD)/applet-map $(BUILD)/decoration
	mkdir -p $(BUILD)
	cp -r effect $(BUILD)/effect
	cp -r wallpaper $(BUILD)/wallpaper
	cp -r applet $(BUILD)/applet
	cp -r applet-decor $(BUILD)/applet-decor
	cp -r applet-map $(BUILD)/applet-map
	cp -r decoration $(BUILD)/decoration
	cp shared/Ground.qml $(BUILD)/effect/contents/ui/Ground.qml
	cp shared/Ground.qml $(BUILD)/wallpaper/contents/ui/Ground.qml

install: stage ## Install the effect, the ground wallpaper, the three applets and the decoration as user packages, the CLI into ~/.local/bin, and the login check
	@$(KPT) --type KWin/Effect --upgrade $(BUILD)/effect >/dev/null 2>&1 || $(KPT) --type KWin/Effect --install $(BUILD)/effect >/dev/null
	@$(KPT) --type Plasma/Wallpaper --upgrade $(BUILD)/wallpaper >/dev/null 2>&1 || $(KPT) --type Plasma/Wallpaper --install $(BUILD)/wallpaper >/dev/null
	@$(MAKE) -s copy-packages DATA_HOME=$(DATA_HOME)
	@mkdir -p $(BIN_DIR) && sed 's|^INSTALLED_FROM=""$$|INSTALLED_FROM="$(CURDIR)"|' $(CLI) > $(BIN_DIR)/kwin-canvas && chmod 755 $(BIN_DIR)/kwin-canvas
	@mkdir -p $(AUTOSTART_DIR) && sed 's|@BIN@|$(BIN_DIR)|' packaging/kwin-canvas-plugincheck.desktop > $(AUTOSTART_DIR)/kwin-canvas-plugincheck.desktop
	@echo "installed for $$USER: $(EFFECT_ID), $(WALL_ID), $(APPLET_ID), $(APPLET_DECOR_ID), $(APPLET_MAP_ID), $(DECOR_ID), $(BIN_DIR)/kwin-canvas"

# The applets and the decoration, copied into DATA_HOME.
copy-packages:
	@mkdir -p $(APPLET_DIR) && rm -rf $(APPLET_DIR)/$(APPLET_ID) && cp -r $(BUILD)/applet $(APPLET_DIR)/$(APPLET_ID)
	@mkdir -p $(APPLET_DIR) && rm -rf $(APPLET_DIR)/$(APPLET_DECOR_ID) && cp -r $(BUILD)/applet-decor $(APPLET_DIR)/$(APPLET_DECOR_ID)
	@mkdir -p $(APPLET_DIR) && rm -rf $(APPLET_DIR)/$(APPLET_MAP_ID) && cp -r $(BUILD)/applet-map $(APPLET_DIR)/$(APPLET_MAP_ID)
	@mkdir -p $(DECOR_DIR) && rm -rf $(DECOR_DIR)/$(DECOR_ID) && cp -r $(BUILD)/decoration $(DECOR_DIR)/$(DECOR_ID)

# The nests' own copy of every package, under build/nest-data: what a test sees
# is this tree, and the live session's ~/.local/share is never written.
NEST_DATA := $(CURDIR)/$(BUILD)/nest-data
nest-install: stage ## Install the packages into build/nest-data for the nests only (the live session is untouched)
	@mkdir -p $(NEST_DATA)/kwin/effects $(NEST_DATA)/plasma/wallpapers
	@rm -rf $(NEST_DATA)/kwin/effects/$(EFFECT_ID) && cp -r $(BUILD)/effect $(NEST_DATA)/kwin/effects/$(EFFECT_ID)
	@rm -rf $(NEST_DATA)/plasma/wallpapers/$(WALL_ID) && cp -r $(BUILD)/wallpaper $(NEST_DATA)/plasma/wallpapers/$(WALL_ID)
	@$(MAKE) -s copy-packages DATA_HOME=$(NEST_DATA)

uninstall: disable ## Turn the effect off and remove every user package (effect, wallpaper, three applets, decoration), the CLI and the login check
	@$(KPT) --type KWin/Effect --remove $(EFFECT_ID) >/dev/null 2>&1 && echo "removed: $(EFFECT_ID)" || echo "not installed: $(EFFECT_ID)"
	@$(KPT) --type Plasma/Wallpaper --remove $(WALL_ID) >/dev/null 2>&1 && echo "removed: $(WALL_ID)" || echo "not installed: $(WALL_ID)"
	@for id in $(APPLET_ID) $(APPLET_DECOR_ID) $(APPLET_MAP_ID); do \
		if [ -d $(APPLET_DIR)/$$id ]; then rm -rf $(APPLET_DIR)/$$id && echo "removed: $$id"; else echo "not installed: $$id"; fi; done
	@if [ -d $(DECOR_DIR)/$(DECOR_ID) ]; then rm -rf $(DECOR_DIR)/$(DECOR_ID) && echo "removed: $(DECOR_ID)"; else echo "not installed: $(DECOR_ID)"; fi
	@if [ "$$(kreadconfig6 --file kwinrc --group org.kde.kdecoration2 --key theme)" = "$(DECOR_ID)" ]; then \
		kwriteconfig6 --notify --file kwinrc --group org.kde.kdecoration2 --key theme --delete; \
		kwriteconfig6 --notify --file kwinrc --group org.kde.kdecoration2 --key library org.kde.breeze; \
		echo "window decoration: back to Breeze (it was $(DECOR_ID))"; fi
	@if [ -f /etc/pacman.d/hooks/kwin-canvas-plugin.hook ]; then echo "left: the pacman hook (run: kwin-canvas plugin-hook remove, before this CLI is gone)"; fi
	@ls /usr/lib/qt6/plugins/kwin/plugins/*canvas*.so >/dev/null 2>&1 && echo "left: the pass-through plugin in /usr/lib/qt6/plugins/kwin/plugins is root's (sudo rm it)" || true
	@rm -f $(BIN_DIR)/kwin-canvas $(AUTOSTART_DIR)/kwin-canvas-plugincheck.desktop && echo "removed: $(BIN_DIR)/kwin-canvas, the login check"

# System-wide layout, the same paths kpackagetool6 --global uses; KPackage
# finds them through XDG_DATA_DIRS. DESTDIR is for distro packaging.
SYS_EFFECT  := $(DESTDIR)/usr/share/kwin/effects/$(EFFECT_ID)
SYS_WALL    := $(DESTDIR)/usr/share/plasma/wallpapers/$(WALL_ID)
SYS_APPLET  := $(DESTDIR)/usr/share/plasma/plasmoids/$(APPLET_ID)
SYS_APPLET_DECOR := $(DESTDIR)/usr/share/plasma/plasmoids/$(APPLET_DECOR_ID)
SYS_APPLET_MAP := $(DESTDIR)/usr/share/plasma/plasmoids/$(APPLET_MAP_ID)
SYS_DECOR   := $(DESTDIR)/usr/share/kwin/decorations/$(DECOR_ID)
SYS_BIN     := $(DESTDIR)/usr/bin/kwin-canvas

install-system: stage ## Copy the packages into DESTDIR/usr/share and the CLI into DESTDIR/usr/bin (for a PKGBUILD or a .deb rule)
	rm -rf $(SYS_EFFECT) $(SYS_WALL) $(SYS_APPLET) $(SYS_APPLET_DECOR) $(SYS_APPLET_MAP) $(SYS_DECOR)
	mkdir -p $(dir $(SYS_EFFECT)) $(dir $(SYS_WALL)) $(dir $(SYS_APPLET)) $(dir $(SYS_APPLET_DECOR)) $(dir $(SYS_APPLET_MAP)) $(dir $(SYS_DECOR)) $(dir $(SYS_BIN))
	cp -r $(BUILD)/effect $(SYS_EFFECT)
	cp -r $(BUILD)/wallpaper $(SYS_WALL)
	cp -r $(BUILD)/applet $(SYS_APPLET)
	cp -r $(BUILD)/applet-decor $(SYS_APPLET_DECOR)
	cp -r $(BUILD)/applet-map $(SYS_APPLET_MAP)
	cp -r $(BUILD)/decoration $(SYS_DECOR)
	find $(SYS_EFFECT) $(SYS_WALL) $(SYS_APPLET) $(SYS_APPLET_DECOR) $(SYS_APPLET_MAP) $(SYS_DECOR) -type d -exec chmod 755 {} +
	find $(SYS_EFFECT) $(SYS_WALL) $(SYS_APPLET) $(SYS_APPLET_DECOR) $(SYS_APPLET_MAP) $(SYS_DECOR) -type f -exec chmod 644 {} +
	install -m 755 $(CLI) $(SYS_BIN)
	@echo "installed: $(SYS_EFFECT) $(SYS_WALL) $(SYS_APPLET) $(SYS_APPLET_DECOR) $(SYS_APPLET_MAP) $(SYS_DECOR) $(SYS_BIN)"

uninstall-system: ## Remove the system-wide copies
	rm -rf $(SYS_EFFECT) $(SYS_WALL) $(SYS_APPLET) $(SYS_APPLET_DECOR) $(SYS_APPLET_MAP) $(SYS_DECOR) $(SYS_BIN)

reload: install ## Reinstall and reload the effect in the live session (QML changes need a KWin restart)
	-$(QDBUS) org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect $(EFFECT_ID)
	$(QDBUS) org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect $(EFFECT_ID)

hot: install ## Reinstall and hot-reload the scene tree: bump the HotRev knob so ui.qml recompiles live
	@rev=$$(kreadconfig6 --file $(HOME)/.config/kwinrc --group Effect-kwin-canvas --key HotRev --default 0); \
	kwriteconfig6 --file $(HOME)/.config/kwinrc --group Effect-kwin-canvas --key HotRev $$((rev + 1)); \
	$(QDBUS) org.kde.KWin /Effects org.kde.kwin.Effects.reconfigureEffect $(EFFECT_ID)

# A plain /KWin reconfigure never loads a newly enabled effect; ask by name.
enable: ## Turn the effect on in the live session (disable the stock Zoom effect if it owns Meta+wheel)
	@kwriteconfig6 --file kwinrc --group Plugins --key $(EFFECT_ID)Enabled true
	@if $(QDBUS) org.kde.KWin /KWin org.kde.KWin.supportInformation >/dev/null 2>&1; then \
	    $(QDBUS) org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect $(EFFECT_ID) >/dev/null; \
	    if [ "$$($(QDBUS) org.kde.KWin /Effects org.kde.kwin.Effects.isEffectLoaded $(EFFECT_ID))" = true ]; then \
	        echo "enabled and loaded. Meta+Ctrl+Alt+Space steps out to the overworld and back in; Esc cancels."; \
	    else \
	        echo "enabled in kwinrc but KWin did not load it; see: journalctl --user -b _COMM=kwin_wayland | grep -i canvas"; exit 1; \
	    fi; \
	else echo "enabled in kwinrc; it loads with the next Plasma session"; fi

disable: ## Turn the effect off in the live session
	@kwriteconfig6 --file kwinrc --group Plugins --key $(EFFECT_ID)Enabled false
	@$(QDBUS) org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect $(EFFECT_ID) >/dev/null 2>&1 || true
	@echo "disabled. Windows left off-screen come back through the task manager."

status: ## Show whether the packages are installed, enabled and loaded
	@echo "effect package:    $$($(KPT) --type KWin/Effect --list 2>/dev/null | grep -x $(EFFECT_ID) || echo not installed)"
	@echo "wallpaper package: $$($(KPT) --type Plasma/Wallpaper --list 2>/dev/null | grep -x $(WALL_ID) || echo not installed)"
	@echo "applet package:    $$($(KPT) --type Plasma/Applet --list 2>/dev/null | grep -x $(APPLET_ID) || echo not installed)"
	@echo "decor applet:      $$($(KPT) --type Plasma/Applet --list 2>/dev/null | grep -x $(APPLET_DECOR_ID) || echo not installed)"
	@echo "map applet:        $$($(KPT) --type Plasma/Applet --list 2>/dev/null | grep -x $(APPLET_MAP_ID) || echo not installed)"
	@echo "decoration:        $$([ -d $(DECOR_DIR)/$(DECOR_ID) ] && echo $(DECOR_ID) || echo not installed)"
	@echo "cli:               $$(command -v kwin-canvas 2>/dev/null || echo not on PATH)"
	@echo "login check:       $$([ -f $(AUTOSTART_DIR)/kwin-canvas-plugincheck.desktop ] && echo $(AUTOSTART_DIR)/kwin-canvas-plugincheck.desktop || echo not installed)"
	@echo "enabled in kwinrc: $$(kreadconfig6 --file kwinrc --group Plugins --key $(EFFECT_ID)Enabled --default false)"
	@echo "loaded in KWin:    $$($(QDBUS) org.kde.KWin /Effects org.kde.kwin.Effects.isEffectLoaded $(EFFECT_ID) 2>/dev/null || echo no session)"
	@$(MAKE) -s plugin-status

# ---- pass-through plugin (optional) -----------------------------------------
# A binary KWin plugin that hands pointer and key input to the real windows
# while the canvas is open. Built against the installed KWin; KWin loads it
# only when the versions match, and the effect only uses it when it answers
# the probe, so a stale build means an overworld without pass-through, never
# a broken canvas.
plugin: ## Build the optional pass-through plugin against the installed KWin (build/plugin/bin/kwin/plugins)
	cmake -S plugin -B $(PLUGIN_BUILD) -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr >/dev/null
	@out=$$(cmake --build $(PLUGIN_BUILD) -j 2>&1); st=$$?; \
	printf '%s\n' "$$out" | grep -E "error|warning:|Built target $(PLUGIN_ID)$$" || true; \
	[ $$st -eq 0 ] || { echo "plugin build failed"; exit 1; }

plugin-try: ## Build the plugin when KWin's headers, cmake and ECM are here; otherwise say so and carry on
	@if [ -f /usr/include/kwin/plugin.h ] && command -v cmake >/dev/null 2>&1 \
	    && { [ -f /usr/share/ECM/cmake/ECMConfig.cmake ] || [ -f /usr/lib/cmake/ECM/ECMConfig.cmake ]; }; then $(MAKE) -s plugin; \
	else echo "pass-through plugin: KWin headers, cmake or extra-cmake-modules missing, skipped"; fi

plugin-install-system: plugin ## Install the plugin into DESTDIR/usr/lib/qt6/plugins/kwin/plugins (for a PKGBUILD)
	DESTDIR=$(DESTDIR) cmake --install $(PLUGIN_BUILD) >/dev/null
	@echo "installed: $(DESTDIR)/usr/lib/qt6/plugins/kwin/plugins/$(PLUGIN_ID).so"

# One printf, one write: four separate echoes each risk SIGPIPE from a
# downstream `head`, and make reports that as "Broken pipe".
plugin-status: ## Whether the pass-through plugin is built, installed, and answering in the running KWin
	@printf '%s\n' \
	    "plugin built:      $$([ -f $(PLUGIN_BUILD)/bin/kwin/plugins/$(PLUGIN_ID).so ] && echo yes || echo no)" \
	    "plugin installed:  $$(ls /usr/lib/qt6/plugins/kwin/plugins/$(PLUGIN_ID).so 2>/dev/null || echo no)" \
	    "running KWin:      $$(kwin_wayland --version 2>/dev/null | head -1 || echo unknown)" \
	    "plugin answers:    $$($(QDBUS) org.kde.KWin /KWinCanvas org.kde.kwin.canvas.Passthrough.probe 2>/dev/null || echo 'no: not loaded (built for another KWin?), or no session')"

# ---- tools and fixtures -----------------------------------------------------
tools: ## Build the fake-input client used by tests and demos (build/tools/fakeinput)
	$(MAKE) -C tools

fixtures: ## Generate the test fixtures (wallpaper, tile, text files)
	$(PYTHON) tests/fixtures/gen.py

fixtures-check: ## Fail if the committed fixtures differ, pixel for pixel, from what the generator draws
	$(PYTHON) tests/fixtures/gen.py --check

# ---- nested compositor ------------------------------------------------------
nest: ## Start the nested KWin with the effect and plasmashell inside (own D-Bus bus and config)
	$(NEST) up
	@echo
	@echo "Next:  make nest-fixtures          windows to play with"
	@echo "       make nest-cmd CMD=open      open the canvas (or Ctrl+Alt+Space inside the window)"
	@echo "       make nest-down              stop it"

play: nest-install fixtures ## Nest with the fixture apps arranged and the canvas open (make play ARGS=--closed for 1:1)
	dev/play.sh $(ARGS)

nest-down: ## Stop the nested KWin
	$(NEST) down

nest-clients: ## Launch kcalc, konsole, kwrite into the nest
	$(NEST) clients

nest-fixtures: fixtures ## Launch the fixture set of KDE apps into the nest
	$(NEST) fixtures

nest-reload: ## Reinstall, restart the nest, relaunch clients
	$(NEST) reload

nest-shot: ## Screenshot the nest (prints the file)
	$(NEST) shot

nest-log: ## Tail the nest's KWin log
	$(NEST) log

nest-clean: ## Kill leftovers of nests whose state is gone (portals, activity daemons, orphaned compositors)
	$(NEST) clean

nest-cmd: ## Send a debug command: make nest-cmd CMD="zoom 0.4 960 540"
	$(NEST) cmd "$(CMD)"

# ---- tests and demos --------------------------------------------------------
unit: ## Run the unit tests (the pure logic in node, the CLI's doctor and perf in bash) - the fast iteration loop
	node tests/unit/logic.test.js
	node tests/unit/maplayout.test.js
	bash tests/unit/cli.test.sh

test: nest-install fixtures tools plugin-try ## Run the scenarios against a dedicated test nest (NEST_NAME=test)
	tests/run.sh $(ARGS)

test-panel: nest-install fixtures tools plugin-try ## Run the dock/panel scenarios against a nest that seeds the default Plasma panel (NEST_PANEL=1). ARGS= runs just that
	NEST_PANEL=1 tests/run.sh $(if $(ARGS),$(ARGS),86)
	@[ -n "$(ARGS)" ] || NEST_PANEL=1 tests/run.sh 117

test-decor: nest-install fixtures tools plugin-try ## Run the decoration scenario against a nest that wears the canvas decoration (NEST_DECOR=canvas)
	NEST_DECOR=canvas tests/run.sh $(if $(ARGS),$(ARGS),135)

test-two-outputs: nest-install fixtures tools plugin-try ## Run the two-output scenarios against a two-output nest (NEST_OUTPUTS=2). ARGS= re-records 91's golden
	NEST_OUTPUTS=2 tests/run.sh $(if $(ARGS),$(ARGS),91)

test-shim: nest-install fixtures tools ## Run the plane-input scenarios (tests/shim) under the preload shim; skips when the shim cannot build for this KWin
	tests/run-shim.sh $(ARGS)

golden: nest-install fixtures ## Re-record the golden screenshots from the current build
	UPDATE_GOLDEN=1 tests/run.sh $(ARGS)

demo: nest-install fixtures tools ## Drive a scripted session with real input; demo.gif and demo.mp4 in build/demo
	dev/demo.sh

tutorial: nest-install fixtures tools ## Captioned single-activity tutorial in a hidden nest; copies tutorial.gif into docs/images
	dev/tutorial.sh && cp build/tutorial/tutorial.gif docs/images/tutorial.gif

tour: nest-install fixtures ## Regenerate the screenshot tour images in docs/images
	docs/tour.sh

video: ## Assemble build/demo frames into demo.mp4 and demo.gif (run `make demo` first)
	demo/demo.sh --video-only

# ---- distribution -----------------------------------------------------------
dist: stage ## Tarballs of the six packages (effect, wallpaper, three applets, decoration) for kpackagetool6 or the KDE Store (dist/)
	rm -rf $(DIST); mkdir -p $(DIST)
	tar -C $(BUILD)/effect -czf $(DIST)/kwin-canvas-$(VERSION).kwineffect.tar.gz .
	tar -C $(BUILD)/wallpaper -czf $(DIST)/kwin-canvas-ground-$(VERSION).tar.gz .
	tar -C $(BUILD)/applet -czf $(DIST)/kwin-canvas-toggle-$(VERSION).tar.gz .
	tar -C $(BUILD)/applet-decor -czf $(DIST)/kwin-canvas-decor-$(VERSION).tar.gz .
	tar -C $(BUILD)/applet-map -czf $(DIST)/kwin-canvas-map-$(VERSION).tar.gz .
	tar -C $(BUILD)/decoration -czf $(DIST)/kwin-canvas-decoration-$(VERSION).tar.gz .
	@cd $(DIST) && sha256sum *.tar.gz > SHA256SUMS && cat SHA256SUMS
	@echo
	@echo "install:  kpackagetool6 --type KWin/Effect --install $(DIST)/kwin-canvas-$(VERSION).kwineffect.tar.gz"
	@echo "          kpackagetool6 --type Plasma/Wallpaper --install $(DIST)/kwin-canvas-ground-$(VERSION).tar.gz"
	@echo "          kpackagetool6 --type Plasma/Applet --install $(DIST)/kwin-canvas-toggle-$(VERSION).tar.gz"
	@echo "          kpackagetool6 --type Plasma/Applet --install $(DIST)/kwin-canvas-decor-$(VERSION).tar.gz"
	@echo "          kpackagetool6 --type Plasma/Applet --install $(DIST)/kwin-canvas-map-$(VERSION).tar.gz"
	@echo "          kpackagetool6 --type KWin/Decoration --install $(DIST)/kwin-canvas-decoration-$(VERSION).tar.gz"
	@echo "the CLI:  install -m 755 tools/kwin-canvas ~/.local/bin/ (or make install from a checkout, which does all of this)"

pkgbuild: ## Write dist/PKGBUILD (effect) and dist/passthrough/PKGBUILD (plugin) for the AUR at this VERSION
	mkdir -p $(DIST)/passthrough
	sed 's/@VERSION@/$(VERSION)/g' packaging/PKGBUILD.in > $(DIST)/PKGBUILD
	cp packaging/kwin-canvas.install $(DIST)/kwin-canvas.install
	sed 's/@VERSION@/$(VERSION)/g' packaging/PKGBUILD-passthrough.in > $(DIST)/passthrough/PKGBUILD
	cp packaging/kwin-canvas-passthrough.install $(DIST)/passthrough/kwin-canvas-passthrough.install
	@echo "dist/PKGBUILD and dist/passthrough/PKGBUILD written; after the v$(VERSION) tag is on GitHub: updpkgsums && makepkg -si in each"

# The AUR repository is a git remote of its own; the package there is the
# generated PKGBUILD, its install file and .SRCINFO, with checksums taken
# from the GitHub tag tarball, so `make release-publish` comes first.
AUR_DIR := $(BUILD)/aur
aur: pkgbuild ## Publish or update the AUR package from the v$(VERSION) tag (run after make release-publish)
	@[ -d $(AUR_DIR)/.git ] || git clone -q ssh://aur@aur.archlinux.org/kwin-canvas.git $(AUR_DIR)
	@cd $(AUR_DIR) && git pull -q --rebase 2>/dev/null || true
	cp $(DIST)/PKGBUILD $(DIST)/kwin-canvas.install $(AUR_DIR)/
	cd $(AUR_DIR) && updpkgsums && makepkg --printsrcinfo > .SRCINFO
	cd $(AUR_DIR) && git add PKGBUILD kwin-canvas.install .SRCINFO && git commit -q -m "kwin-canvas $(VERSION)" && git push -q origin HEAD:master
	@echo "published: https://aur.archlinux.org/packages/kwin-canvas"

aur-passthrough: pkgbuild ## Publish or update the AUR package for the pass-through plugin (run after make release-publish)
	@[ -d $(AUR_PT_DIR)/.git ] || git clone -q ssh://aur@aur.archlinux.org/kwin-canvas-passthrough.git $(AUR_PT_DIR)
	@cd $(AUR_PT_DIR) && git pull -q --rebase 2>/dev/null || true
	cp $(DIST)/passthrough/PKGBUILD $(DIST)/passthrough/kwin-canvas-passthrough.install $(AUR_PT_DIR)/
	cd $(AUR_PT_DIR) && updpkgsums && makepkg --printsrcinfo > .SRCINFO
	cd $(AUR_PT_DIR) && git add PKGBUILD kwin-canvas-passthrough.install .SRCINFO && git commit -q -m "kwin-canvas-passthrough $(VERSION)" && git push -q origin HEAD:master
	@echo "published: https://aur.archlinux.org/packages/kwin-canvas-passthrough"

# main takes merge requests only, so a release is two steps; dev/release.sh has the checks.
release-prepare: ## Push release/X.Y.Z (VERSION bumped, cut from origin/main) and open its MR: make release-prepare VERSION=X.Y.Z
	dev/release.sh prepare $(VERSION)

release-publish: ## After the release MR is merged, on main at origin/main: tag v$(VERSION), push the tag, publish a GitHub release with the tarballs
	dev/release.sh check $(VERSION)
	$(MAKE) dist
	git tag -a v$(VERSION) -m "kwin-canvas $(VERSION)"
	git push origin v$(VERSION)
	gh release create v$(VERSION) $(DIST)/*.tar.gz $(DIST)/SHA256SUMS --title "kwin-canvas $(VERSION)" --notes-file docs/release-notes.md

clean: ## Remove build output
	rm -rf $(BUILD) $(DIST)
	@echo "the AUR checkouts under build/ went with it; make aur clones them again" 
