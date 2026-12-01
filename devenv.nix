{
  pkgs,
  lib,
  config,
  inputs,
  ...
}:
{
  packages = [ pkgs.sqlite ];
  env.LD_LIBRARY_PATH = "${pkgs.sqlite.out}/lib";

  android = {
    enable = true;
    platforms.version = [ "34" "35" "36" ];
    buildTools.version = [ "36.0.0" "35.0.0" "33.0.2" "30.0.3" ];
    systemImageTypes = [ ];
    abis = [ "arm64-v8a" ];

    emulator = {
      enable = false;
    };
    sources.enable = false;
    systemImages.enable = true;
    ndk.enable = true;
    googleAPIs.enable = true;
    googleTVAddOns.enable = false;
    android-studio.enable = false;
    flutter.enable = true;
  };
}
