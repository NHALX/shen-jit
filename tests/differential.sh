#!/bin/sh
# Usage: differential.sh SHEN DIR [PRIMITIVE...]
exec python3 "$(dirname "$0")/differential.py" "$@"
