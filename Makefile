PLUGIN_DIR   := lrc-photos-export.lrdevplugin
APP_NAME     := Lightroom Photos Export Helper.app
APP_DIR      := $(PLUGIN_DIR)/$(APP_NAME)
BINARY       := $(APP_DIR)/Contents/MacOS/import_to_photos

.PHONY: build clean

build: $(BINARY)

$(BINARY): src/import_to_photos.swift src/Info.plist
	mkdir -p "$(APP_DIR)/Contents/MacOS"
	cp src/Info.plist "$(APP_DIR)/Contents/Info.plist"
	swiftc src/import_to_photos.swift \
		-o "$(BINARY)" \
		-framework Photos
	codesign -f -s - "$(APP_DIR)"

clean:
	rm -rf "$(APP_DIR)"
