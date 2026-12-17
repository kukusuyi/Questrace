import 'dart:ffi';

/// Edge rasterization is host-specific in Flutter 3.44.0. Retain exact PNG
/// comparisons with separate baselines from supported CI/development hosts.
String hostGoldenPng(String basename) {
  final suffix = switch (Abi.current()) {
    Abi.macosArm64 => '_macos',
    Abi.linuxX64 => '_linux_x64',
    _ => '',
  };
  return 'goldens/$basename$suffix.png';
}
