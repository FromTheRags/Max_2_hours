#!/usr/bin/env bash
# Builds the portable Linux folder: executable, assets, licenses and the shared
# libraries a stock desktop distribution may lack.
#   usage: tools/package_linux.sh BUILD_DIR PACKAGE_DIR
set -euo pipefail

build_dir="${1:?usage: package_linux.sh BUILD_DIR PACKAGE_DIR}"
package_dir="${2:?usage: package_linux.sh BUILD_DIR PACKAGE_DIR}"
lib_dir="$package_dir/lib"

rm -rf "$package_dir"
mkdir -p "$lib_dir"
cp "$build_dir/max_2_hours" "$package_dir/"
cp -r assets "$package_dir/"
cp assets/*.bmp assets/*.ttf "$package_dir/"
cp LICENSE LICENSES.md OFL.txt README.md "$package_dir/"

# Left to the host system: the C/C++ runtime and the libraries that talk to its
# graphics, sound and session services (a bundled copy could mismatch the drivers).
exclude='^(ld-linux.*|libc|libm|libdl|libpthread|librt|libresolv|libutil|libstdc\+\+|libgcc_s|libGL.*|libEGL|libOpenGL|libgbm|libdrm.*|libxcb.*|libX11.*|libwayland-.*|libasound|libpulse.*|libdbus-1|libsystemd|libudev|libfontconfig|libfreetype|libz|libexpat|libuuid)\.so'

resolve() {
    ldconfig -p | awk -v name="$1" '$1 == name && /x86-64/ { print $NF; exit }'
}

declare -A seen
queue=("$package_dir/max_2_hours")

# Copies one library (by soname) into lib/ and queues it to bundle its own dependencies.
bundle() {
    local soname="$1" path
    [[ -n "${seen[$soname]:-}" ]] && return 0
    seen[$soname]=1
    [[ "$soname" =~ $exclude ]] && return 0
    path="$(resolve "$soname")"
    if [[ -z "$path" ]]; then
        echo "error: $soname not found" >&2
        exit 1
    fi
    cp -L "$path" "$lib_dir/$soname"
    queue+=("$lib_dir/$soname")
    echo "bundled $soname"
}

while ((${#queue[@]})); do
    file="${queue[0]}"
    queue=("${queue[@]:1}")
    for soname in $(readelf -d "$file" | awk '/\(NEEDED\)/ { gsub(/[][]/, "", $NF); print $NF }'); do
        bundle "$soname"
    done
    # Recent distributions provide SDL 1.2 through sdl12-compat, which loads SDL 2
    # at run time instead of linking it, and some provide SDL 2 through sdl2-compat,
    # which loads SDL 3: bundle that chain (and its dependencies) too.
    if [[ "$(basename "$file")" == libSDL-1.2.so* ]] && grep -aq 'libSDL2-2.0.so.0' "$file"; then
        bundle libSDL2-2.0.so.0
    fi
    if [[ "$(basename "$file")" == libSDL2-2.0.so* ]] && grep -aq 'libSDL3.so.0' "$file"; then
        bundle libSDL3.so.0
    fi
done

# The executable carries DT_RPATH=$ORIGIN:$ORIGIN/lib (see CMakeLists.txt): it also
# applies to the dependencies of the bundled libraries and to SDL's dlopen calls.
printf '#!/bin/sh\nDIR="$(cd "$(dirname "$0")" && pwd)"\nexport LD_LIBRARY_PATH="$DIR/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"\nexec "$DIR/max_2_hours" "$@"\n' > "$package_dir/max_2_hours.sh"
chmod +x "$package_dir/max_2_hours.sh" "$package_dir/max_2_hours"
