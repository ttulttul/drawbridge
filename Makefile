.PHONY: build package install uninstall version bump-major bump-minor test test-version \
	test-swift test-extension test-browser test-ui test-package verify preview snapshots

build:
	swift build --product Drawbridge

package:
	./Scripts/package.sh

install: package
	"./dist/Drawbridge/Install.command"

uninstall:
	./Packaging/Uninstall.command

version:
	node Scripts/version.mjs check

bump-major bump-minor:
	node Scripts/version.mjs $@

test: test-version test-swift test-extension test-ui

test-version: version
	node --test Tests/Version/*.test.mjs

test-swift:
	./Scripts/test-swift.sh

test-extension:
	node --test Tests/Extension/*.test.mjs

test-browser:
	node Tests/Browser/chrome.mjs

test-ui:
	swift run PickerPreview --check .build/ui

test-package: package
	./Scripts/test-package.sh

verify: test test-browser test-package

preview:
	swift run PickerPreview

snapshots:
	swift run PickerPreview --check Docs
