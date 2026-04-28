.PHONY: build run clean app install

build:
	swift build -c release
	cp .build/release/Soraji ./Soraji

run: build
	./Soraji

app: build
	rm -rf Soraji.app
	mkdir -p Soraji.app/Contents/MacOS
	mkdir -p Soraji.app/Contents/Resources
	cp .build/release/Soraji Soraji.app/Contents/MacOS/
	cp Info.plist Soraji.app/Contents/
	cp AppIcon.icns Soraji.app/Contents/Resources/
	@echo -n "APPL????" > Soraji.app/Contents/PkgInfo
	@echo "Built Soraji.app"

install: app
	cp -R Soraji.app /Applications/
	@echo "Installed to /Applications/Soraji.app"

clean:
	swift package clean
	rm -f Soraji
	rm -rf Soraji.app
