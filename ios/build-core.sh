#!/bin/sh
# Собирает ядро на Rust для iPhone и симулятора в Frameworks/ShtilCore.xcframework.
set -eu
cd "$(dirname "$0")/../core"
export IPHONEOS_DEPLOYMENT_TARGET=18.0
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
for target in aarch64-apple-ios aarch64-apple-ios-sim; do
  cargo rustc --locked --lib --release --crate-type staticlib --target "$target"
done
out=../ios/Frameworks/ShtilCore.xcframework
rm -rf "$out"
xcodebuild -create-xcframework \
  -library target/aarch64-apple-ios/release/libshtil.a -headers include \
  -library target/aarch64-apple-ios-sim/release/libshtil.a -headers include \
  -output "$out"
