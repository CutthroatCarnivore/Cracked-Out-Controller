SRC = Sources/main.swift Sources/Cracked.swift
.PHONY: all test release clean
all: cracked
cracked: $(SRC)
	xcrun swiftc -O -target arm64-apple-macos14 $(SRC) -o .cracked-arm64
	xcrun swiftc -O -target x86_64-apple-macos14 $(SRC) -o .cracked-x86_64
	lipo -create .cracked-arm64 .cracked-x86_64 -output $@
	rm -f .cracked-arm64 .cracked-x86_64
	codesign --force --sign - --identifier com.cutthroatcarnivore.cracked $@
test: cracked
	bash test.sh
release: test
	mkdir -p dist
	COPYFILE_DISABLE=1 tar -czf dist/cracked-out-controller-macos.tar.gz cracked install.sh skill README.md LICENSE LICENSE-skydive-cli
	cd dist && shasum -a 256 cracked-out-controller-macos.tar.gz > SHA256SUMS
clean:
	rm -rf cracked dist
