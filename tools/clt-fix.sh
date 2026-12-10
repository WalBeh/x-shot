# Sourced by build.sh and tools/make-icon.sh (from the repo root). Sets CLT_FLAGS for swiftc.
# Some Command Line Tools installs ship a stale duplicate of the SwiftBridging modulemap
# ("redefinition of module 'SwiftBridging'"); a VFS overlay masks it.
CLT_FLAGS=()
_stale=/Library/Developer/CommandLineTools/usr/include/swift/module.modulemap
if [[ -f "$_stale" && -f "${_stale%/*}/bridging.modulemap" ]]; then
    mkdir -p build
    sed "s|@EMPTY@|$PWD/tools/empty.modulemap|" tools/clt-fix.yaml.in > build/clt-fix.yaml
    CLT_FLAGS=(-vfsoverlay "$PWD/build/clt-fix.yaml")
fi
