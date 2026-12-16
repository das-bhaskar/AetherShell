#!/bin/bash
# Starts AetherShell on Linux. The work is done by launcher/launch.sh.
/bin/bash "$(dirname "${BASH_SOURCE[0]}")/launcher/launch.sh" "$@"
rc=$?
# Keep the window open when started from a file manager, so any error stays readable.
if [ -t 0 ]; then
    read -r -p "Press Enter to close..." _
fi
exit "$rc"
