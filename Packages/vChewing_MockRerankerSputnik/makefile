# Pin LC_ALL so CJK collation stays identical regardless of the machine's locale settings.
.PHONY: build510 clean510

LEGACY_TOOLCHAIN ?= $(firstword $(wildcard \
	/Library/Developer/Toolchains/swift-5.10.1-RELEASE.xctoolchain \
	$(HOME)/Library/Developer/Toolchains/swift-5.10.1-RELEASE.xctoolchain \
	))
LEGACY_SDK ?= /Library/Developer/CommandLineTools/SDKs/MacOSX13.3.sdk
LEGACY_TRIPLE ?= x86_64-apple-macosx10.9
LEGACY_SCRATCH ?= .build/.legacy

build510:
	@export LC_ALL=C; \
	echo "Building $(notdir $(CURDIR)) with Swift 5.10 for $(LEGACY_TRIPLE)…"; \
	"$(LEGACY_TOOLCHAIN)/usr/bin/swift" build \
		--package-path . \
		--scratch-path "$(LEGACY_SCRATCH)" \
		--triple "$(LEGACY_TRIPLE)" \
		--sdk "$(LEGACY_SDK)" \
		-Xswiftc -target -Xswiftc "$(LEGACY_TRIPLE)"

clean510:
	@rm -rf "$(LEGACY_SCRATCH)"
