SRC = $(wildcard Sources/*.swift)
PLIST = -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Info.plist
.PHONY: all test release clean
all: cracked
cracked: $(SRC) Info.plist
	xcrun swiftc -O -target arm64-apple-macos14 $(SRC) $(PLIST) -o .cracked-arm64
	xcrun swiftc -O -target x86_64-apple-macos14 $(SRC) $(PLIST) -o .cracked-x86_64
	lipo -create .cracked-arm64 .cracked-x86_64 -output $@
	rm -f .cracked-arm64 .cracked-x86_64
	codesign --force --sign - --identifier com.cutthroatcarnivore.cracked $@
test: cracked
	bash test.sh
release: test
	mkdir -p dist
	COPYFILE_DISABLE=1 tar -czf dist/cracked-out-controller-macos.tar.gz cracked install.sh skill README.md LICENSE
	cd dist && shasum -a 256 cracked-out-controller-macos.tar.gz > SHA256SUMS
clean:
	rm -rf cracked dist
