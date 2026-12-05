SHARED := shared/Policy.swift shared/DaemonClient.swift

BUILD := build
CC := clang
SWIFTC := swiftc
SWIFT_SOURCES := src/main.swift src/Config.swift src/Support.swift src/SMCDevice.swift \
                 src/Models.swift src/Control.swift src/SharedState.swift src/Engine.swift \
                 src/IPC.swift src/Commands.swift src/ConfigurationService.swift src/ControlCLI.swift $(SHARED)
SWIFT_FLAGS := -swift-version 5 -O -target arm64-apple-macos13.0

all: $(BUILD)/macfanctl $(BUILD)/MacFanCtlMenuBar

mcp: $(BUILD)/macfanctl-mcp

$(BUILD)/macfanctl-mcp: Package.swift $(wildcard Package.resolved) mcp/main.swift $(SHARED)
	@mkdir -p $(BUILD)
	swift build -c release --product macfanctl-mcp
	cp "$$(swift build -c release --show-bin-path)/macfanctl-mcp" $@

$(BUILD)/smc.o: src/smc.c src/smc.h
	@mkdir -p $(BUILD)
	$(CC) -O2 -Wall -mmacosx-version-min=13.0 -c src/smc.c -o $@

$(BUILD)/macfanctl: $(SWIFT_SOURCES) $(BUILD)/smc.o src/smc.h Makefile
	$(SWIFTC) $(SWIFT_FLAGS) $(SWIFT_SOURCES) $(BUILD)/smc.o \
		-import-objc-header src/smc.h \
		-framework IOKit -framework Foundation -o $@

MENUBAR_SOURCES := src/Models.swift menubar/Localization.swift menubar/StatusImage.swift menubar/DashboardStyle.swift menubar/ThermalComponents.swift \
                   menubar/Dashboard.swift menubar/SystemMetricsSampler.swift menubar/PopoverView.swift \
                   menubar/OverviewView.swift menubar/SensorHeatmapView.swift menubar/ProfilesView.swift \
                   menubar/CurveCanvasView.swift menubar/ScheduleTimelineView.swift menubar/SettingsWindow.swift \
                   src/Control.swift $(SHARED)
MENUBAR_FRAMEWORKS := -framework AppKit -framework Foundation -framework ServiceManagement -framework IOKit

$(BUILD)/MacFanCtlMenuBar: $(MENUBAR_SOURCES) menubar/main.swift Makefile
	@mkdir -p $(BUILD)
	$(SWIFTC) $(SWIFT_FLAGS) $(MENUBAR_SOURCES) menubar/main.swift $(MENUBAR_FRAMEWORKS) -o $@

$(BUILD)/status-preview: menubar/preview.swift menubar/Localization.swift menubar/StatusImage.swift src/Models.swift Makefile
	@mkdir -p $(BUILD)
	$(SWIFTC) -swift-version 5 -O -target arm64-apple-macos13.0 \
		src/Models.swift menubar/Localization.swift menubar/StatusImage.swift menubar/preview.swift \
		-framework AppKit -framework Foundation -o $@

preview: $(BUILD)/status-preview
	$(BUILD)/status-preview $(BUILD)/status-preview.png
	@echo "$(BUILD)/status-preview.png"

ENGINE_TEST_SOURCES := tests/ControlTests.swift src/Engine.swift src/SMCDevice.swift src/SharedState.swift \
                       src/Models.swift src/Support.swift src/Control.swift src/Config.swift shared/Policy.swift

$(BUILD)/control-tests: $(ENGINE_TEST_SOURCES) $(BUILD)/smc.o src/smc.h Makefile
	@mkdir -p $(BUILD)
	$(SWIFTC) $(SWIFT_FLAGS) $(ENGINE_TEST_SOURCES) $(BUILD)/smc.o \
		-import-objc-header src/smc.h -framework IOKit -o $@

$(BUILD)/config-tests: tests/ConfigTests.swift shared/Policy.swift src/Config.swift src/Models.swift src/Support.swift src/Control.swift Makefile
	@mkdir -p $(BUILD)
	$(SWIFTC) -swift-version 5 -O -target arm64-apple-macos13.0 \
		src/Models.swift src/Support.swift src/Control.swift src/Config.swift shared/Policy.swift \
		tests/ConfigTests.swift -o $@

CONTROL_TEST_SOURCES := tests/ControlInterfaceTests.swift src/ConfigurationService.swift src/IPC.swift \
                        src/SharedState.swift src/Models.swift src/Support.swift src/Control.swift src/Config.swift $(SHARED)

$(BUILD)/interface-tests: $(CONTROL_TEST_SOURCES) Makefile
	@mkdir -p $(BUILD)
	$(SWIFTC) $(SWIFT_FLAGS) $(CONTROL_TEST_SOURCES) -o $@

$(BUILD)/menubar-tests: tests/MenuBarTests.swift src/Models.swift menubar/Localization.swift menubar/StatusImage.swift menubar/SystemMetricsSampler.swift Makefile
	@mkdir -p $(BUILD)
	$(SWIFTC) $(SWIFT_FLAGS) $(filter %.swift,$^) $(MENUBAR_FRAMEWORKS) -o $@

$(BUILD)/dashboard-tests: tests/DashboardTests.swift $(MENUBAR_SOURCES) src/IPC.swift src/Config.swift \
                           src/ConfigurationService.swift src/SharedState.swift src/Support.swift Makefile
	@mkdir -p $(BUILD)
	$(SWIFTC) $(SWIFT_FLAGS) $(filter %.swift,$^) $(MENUBAR_FRAMEWORKS) -o $@

test: $(BUILD)/control-tests $(BUILD)/config-tests $(BUILD)/interface-tests $(BUILD)/menubar-tests $(BUILD)/dashboard-tests
	$(BUILD)/control-tests
	$(BUILD)/config-tests
	$(BUILD)/interface-tests
	$(BUILD)/menubar-tests
	$(BUILD)/dashboard-tests

dmg: all mcp
	./scripts/build-dmg.sh

clean:
	rm -rf $(BUILD) dist

.PHONY: all mcp dmg clean test preview
