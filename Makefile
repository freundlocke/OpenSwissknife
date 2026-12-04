SCRATCH ?= $(HOME)/Library/Caches/OpenSwissknife/build

.PHONY: run build app install cert clean

# Debug build, started straight from the terminal (logs visible).
run:
	swift build --scratch-path "$(SCRATCH)"
	"$$(swift build --scratch-path "$(SCRATCH)" --show-bin-path)/OpenSwissknife"

build:
	swift build --scratch-path "$(SCRATCH)"

# Signed release bundle in dist/.
app:
	./scripts/build-app.sh

# Build and replace /Applications/OpenSwissknife.app.
install: app
	./scripts/install.sh dist/OpenSwissknife.zip

# One-time: stable self-signed identity so permissions survive updates.
cert:
	./scripts/create-signing-cert.sh

clean:
	rm -rf dist "$(SCRATCH)"
