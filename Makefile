# Personal build settings, such as SIGN_IDENTITY. Not tracked by git.
-include local.mk
export SIGN_IDENTITY

.PHONY: setup build package install run test icon clean

setup:      ## Create the Python environment and download the model
	./scripts/setup.sh

build:      ## Build "build/Yomiko.app"
	./scripts/build_app.sh

package:    ## Build the zip for a public release, always signed ad hoc
	./scripts/package.sh

install: build  ## Copy the app to /Applications
	rm -rf "/Applications/Yomiko.app"
	ditto "build/Yomiko.app" "/Applications/Yomiko.app"

run: install  ## Install, then restart the app
	pkill -x Yomiko || true
	sleep 2
	open "/Applications/Yomiko.app"

test:       ## Run all tests; needs no model, network or API key
	swift test
	PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s backend/tests -v

icon:       ## Regenerate the app icon
	swift scripts/make_icon.swift

clean:
	rm -rf .build build
