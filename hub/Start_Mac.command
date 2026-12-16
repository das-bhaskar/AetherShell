#!/bin/bash
# Double-click to start AetherShell on macOS. The work is done by launcher/launch.sh.
exec /bin/bash "$(dirname "${BASH_SOURCE[0]}")/launcher/launch.sh" "$@"
