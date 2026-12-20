.PHONY: build test app run preview screenshots gifs stage demo check-live clean

build:
	swift build

# The Command Line Tools' swift-testing macro plugin isn't always found automatically.
TESTING_PLUGINS := $(shell dirname $$(xcrun -f swift))/../lib/swift/host/plugins/testing

test:
	swift test -Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGINS)

app:
	./scripts/bundle.sh

run: app
	pkill -x thumbspan || true
	open build/Thumbspan.app

preview:
	swift run thumbspan --render-preview build/preview

# Regenerates the README's images (docs/images/*.png) with the app's own drawing code.
screenshots:
	swift run thumbspan --render-docs docs/images

# Regenerates the README's animations (docs/images/*.gif) the same way, from scripted scenes.
gifs:
	./scripts/make-gifs.sh

# These take over the screen; see scripts/stage.sh.
stage:
	./scripts/stage.sh

demo:
	./scripts/stage.sh --record films

check-live:
	./scripts/stage.sh all

clean:
	rm -rf .build build
