#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Build the two dependency prefixes the iOS device runtime links: the network
# libraries and the Apple GPU stack (dependencies/README.md). After
# AndariumMax's script of the same name.

source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

step "Xcode and host tools"
select_xcode_with_sdk 27.2
ensure_host_tools
ensure_metal_toolchain
disk_report

prepare()
{
	local attempt
	for attempt in 1 2 3; do
		dependencies/prepare.sh "$@" && return 0
		note "prepare.sh $* failed (attempt $attempt)"
		sleep 60
	done
	fail "prepare.sh $* failed three times"
}

step "Network libraries (GLib, libslirp)"
prepare --product ios-network
dependencies/build-ios-network.sh --platform ios \
	--prefix .build/dependencies/ios-device-arm64/network \
	--work-root .build/dependency-build/ios-network-device --jobs "$JOBS"

step "GPU stack (Mesa Zink and KosmicKrisp, virglrenderer)"
prepare --product apple-gpu-vulkan-experiment
dependencies/build-apple-gpu.sh --platform ios \
	--prefix .build/dependencies/apple-gpu-vulkan-experiment/ios-device-arm64 \
	--work-root .build/dependency-build/apple-gpu-ios --jobs "$JOBS"
disk_report
