#!/bin/zsh
# Runs the tests with Xcode, or with only the Command Line Tools
cd "${0:h}/.."
plugins=$(xcode-select -p)/usr/lib/swift/host/plugins/testing
if [[ -d $plugins ]]; then swift test -Xswiftc -plugin-path -Xswiftc $plugins; else swift test; fi
