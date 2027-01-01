#!/bin/bash
# End-to-end tests of the game helper (Tests/HelperTests/): its virtual gamepads against a fake SDL3 and SDL2,
# and its Switch-game mode against a fake nxnative engine.
# No game, controller or running NS2 Bridge needed. Exit status 0 = all pass.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
clang -dynamiclib -O1 -Wall -Werror -framework CoreFoundation -install_name @loader_path/ns2rumble.dylib \
    -o "$WORK/ns2rumble.dylib" Hooks/ns2rumble.c

# The settings NS2 Bridge writes for a game, for the test program (its bundle ID comes from the plug-in's Info.plist).
mkdir -p "$WORK/Library/Application Support/NS2Bridge/games"
echo "NS2_STICKCAL_2069=500,10000,20000,-100,20000,10000,0,1,1,0,1,1" > "$WORK/Library/Application Support/NS2Bridge/games/local.ns2bridge.forcefeedback.env"

status=0
for flavor in 3 2; do
    if [ "$flavor" = 3 ]; then lib=libSDL3.0.dylib; else lib=libSDL2-2.0.0.dylib; fi
    mkdir -p "$WORK/sdl$flavor"
    clang -dynamiclib -Wall -Werror -DFAKE_SDL$flavor -install_name "@rpath/$lib" \
        -o "$WORK/sdl$flavor/$lib" Tests/HelperTests/fake_sdl.c
    clang -Wall -Werror -DFAKE_SDL$flavor Tests/HelperTests/helper_test.c "$WORK/sdl$flavor/$lib" \
        -rpath "$WORK/sdl$flavor" -sectcreate __TEXT __info_plist Hooks/NS2FF/Info.plist -o "$WORK/helper_test$flavor"
    HOME="$WORK" "$WORK/helper_test$flavor" "$WORK/ns2rumble.dylib" || status=1
done
clang -Wall -Werror Tests/HelperTests/nx_test.c -o "$WORK/nx_test"
"$WORK/nx_test" "$WORK/ns2rumble.dylib" || status=1
clang -Wall -Werror -framework ForceFeedback -framework IOKit -framework CoreFoundation Tests/HelperTests/ff_test.c -o "$WORK/ff_test"
"$WORK/ff_test" || status=1
exit $status
