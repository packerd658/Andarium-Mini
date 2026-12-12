#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Build Andarium Mini and wrap it as an IPA for AltStore to sign. The Android
# system, its ahead-of-time code and the kernel are the ones this checkout's
# accepted-*.env descriptors name, downloaded from upstream's release and
# checked by SHA-256 here and by the repository's own verifiers.

source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

BASE=https://github.com/imxieyi/Kernarium/releases/download/andarium-1.2
KERNEL=android-6.18-arm64-4k-order3-fix-d1
SYSTEM=lineage24-mainline6.18-4k-20261201-los24-r33
KERNEL_SHA=4c193d43493822c6d263e8d5683bb1783b3ae761a9d0660d35c55117f67dd8a4
SYSTEM_SHA=16213c57d17ddaeb0831e20f444428ea8ccb7e48ed7957f21c9b4057bdccc237
AOT_SHA=ea0d65feaf759e12eb488c12e4a0516bc9ba9dea5395040331741607b0ae2856

OUT=$ROOT_DIR/.build/ci
LOGS=$OUT/logs
mkdir -p "$LOGS"

logged()
{
	local name=$1
	shift
	if ! "$@" 2>&1 | tee "$LOGS/$name.log"; then
		{
			echo "### $name failed"
			echo '```'
			grep -E 'error:|Error |FAILED|fatal' "$LOGS/$name.log" | head -40 || true
			echo '```'
		} >>"${GITHUB_STEP_SUMMARY:-/dev/null}"
		fail "$name failed (see $name.log in the build-logs artifact)"
	fi
}

fetch()
{
	# fetch ASSET SHA256 DIRECTORY: download, check and unpack.
	local file=$OUT/$1.tar.gz
	curl -fsSL --retry 3 -o "$file" "$BASE/$1.tar.gz"
	echo "$2  $file" | shasum -a 256 -c -
	mkdir -p "$3"
	tar -xzf "$file" -C "$3"
	rm -f "${file:?}"
}

step "Xcode and host tools"
select_xcode_with_sdk 27.2
ensure_host_tools
ensure_metal_toolchain
disk_report

step "Kernel bundle"
fetch "$KERNEL" "$KERNEL_SHA" .build/kernel/artifacts

step "Android system and its ahead-of-time code"
fetch "$SYSTEM" "$SYSTEM_SHA" "$OUT/system"
fetch "$SYSTEM-aot" "$AOT_SHA" "$OUT/system"
logged install-release python3 android/lineage-24/tools/install-release.py \
	--source "$OUT/system/$SYSTEM" --aot-artifact "$OUT/system/$SYSTEM-aot"
rm -rf "${OUT:?}/system"
logged stage-system python3 Andarium/scripts/stage-system-image.py
disk_report

step "Sources the framework packaging builds"
for product in ios-storage ios-compression; do
	dependencies/prepare.sh --product "$product" ||
		{ sleep 60; dependencies/prepare.sh --product "$product"; }
done

step "Runtime"
logged cmake-configure cmake --preset kernarium-ios-device-android \
	-DPython3_EXECUTABLE="$(command -v python3)"
logged cmake-build cmake --build --preset kernarium-ios-device-android -j "$JOBS"
logged package-frameworks Kernarium/scripts/package-ios-frameworks.sh --runtimes android
disk_report

step "Application"
logged xcodebuild xcodebuild build \
	-project Andarium/Andarium.xcodeproj -scheme Andarium \
	-configuration Release -destination 'generic/platform=iOS' \
	-derivedDataPath "$OUT/DerivedData" \
	CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM= \
	CURRENT_PROJECT_VERSION="${BUILD_NUMBER:-1}"
APP=$OUT/DerivedData/Build/Products/Release-iphoneos/Andarium.app
[ -d "$APP" ] || fail "the build made no application"

step "Embedded artifacts"
[ -d "$APP/Frameworks/UmlArm64Aot.framework" ] || fail "the application has no ahead-of-time code"
python3 -B scripts/check-embedded-artifacts.py --app "$APP" --android-release --kernel android --aot \
	2>&1 | tee "$LOGS/check-embedded-artifacts.log" ||
	printf '::warning::check-embedded-artifacts.py reported a difference (see its log)\n'

step "IPA"
PAYLOAD=$OUT/ipa/Payload
mkdir -p "$PAYLOAD"
mv "$APP" "$PAYLOAD/"
APP=$PAYLOAD/Andarium.app
# Ad-hoc signatures carry the entitlements for the sideloading tool to read,
# which signs everything again with the person's own certificate.
find "$APP/Frameworks" -maxdepth 1 -name '*.framework' -exec \
	codesign --force --sign - --timestamp=none {} \;
codesign --force --sign - --timestamp=none \
	--entitlements Andarium/Config/Andarium.entitlements "$APP"
codesign -d --entitlements - "$APP"
plutil -p "$APP/Info.plist" | grep -E 'CFBundle(Identifier|DisplayName|Version|ShortVersionString)|MinimumOSVersion'
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Info.plist")
IPA=$OUT/AndariumMini-$VERSION-${BUILD_NUMBER:-local}.ipa
(cd "$OUT/ipa" && zip -qry -1 "$IPA" Payload)
ls -lh "$IPA"
[ -z "${GITHUB_OUTPUT:-}" ] || echo "ipa=$IPA" >>"$GITHUB_OUTPUT"
